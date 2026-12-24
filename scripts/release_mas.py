#!/usr/bin/env python3
import argparse
import base64
import contextlib
import datetime as dt
import fcntl
import hashlib
import json
import os
import pathlib
import plistlib
import re
import stat
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[1]
BUNDLE_ID = "io.github.kaylaoneal.SuperCapture"
TEAM_ID = "76F7XS4UG9"
PROFILE_NAME = "SuperCapture Mac App Store"
VERSION = "1.0.0"
BUILD_NUMBER = "1"
MANAGED = pathlib.Path.home() / ".config/apple-release"
RELEASE_LOCK = pathlib.Path.home() / ".config/yxh-release/release.lock"
SIGNING_STATE = pathlib.Path.home() / ".config/supercapture-release/signing.json"


class ReleaseError(RuntimeError):
    pass


def require(ok: bool, msg: str):
    if not ok:
        raise ReleaseError(msg)


def run(args, cwd=ROOT, capture=False, input_bytes=None, timeout=180):
    res = subprocess.run(
        args,
        cwd=str(cwd),
        umask=0o022,
        input=input_bytes,
        capture_output=capture,
        timeout=timeout,
    )
    if res.returncode != 0:
        err = res.stderr.decode("utf-8", errors="replace") if res.stderr else ""
        out = res.stdout.decode("utf-8", errors="replace") if res.stdout else ""
        raise ReleaseError(f"{pathlib.Path(args[0]).name} failed ({res.returncode}): {(err or out)[-1200:]}")
    return res.stdout if capture else b""


def asc(args, timeout=120):
    launcher = MANAGED / "bin/asc-infra.py"
    require(launcher.is_file() and not launcher.is_symlink(), "Managed ASC launcher unavailable on Air")
    raw = run([sys.executable, "-I", str(launcher), *args], capture=True, timeout=timeout)
    return json.loads(raw.decode("utf-8"))


@contextlib.contextmanager
def exclusive_release_lock():
    flags = os.O_RDWR | getattr(os, "O_CLOEXEC", 0) | getattr(os, "O_NOFOLLOW", 0)
    fd = os.open(str(RELEASE_LOCK), flags)
    acquired = False
    try:
        st = os.fstat(fd)
        require(stat.S_ISREG(st.st_mode) and st.st_uid == os.getuid() and (st.st_mode & 0o022) == 0,
                "Managed release lock permissions invalid")
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        acquired = True
        yield
    finally:
        if acquired:
            fcntl.flock(fd, fcntl.LOCK_UN)
        os.close(fd)


def utc(value):
    if isinstance(value, str):
        value = dt.datetime.fromisoformat(value.replace("Z", "+00:00"))
    return value.replace(tzinfo=dt.timezone.utc) if value.tzinfo is None else value.astimezone(dt.timezone.utc)


def decode_profile(raw: bytes) -> dict:
    return plistlib.loads(run(["security", "cms", "-D"], capture=True, input_bytes=raw))


def write_private_file(path: pathlib.Path, data: bytes):
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    fd, tmp = tempfile.mkstemp(prefix=".sc-", dir=str(path.parent))
    try:
        with os.fdopen(fd, "wb") as f:
            f.write(data)
            f.flush()
            os.fsync(f.fileno())
        os.chmod(tmp, 0o600)
        os.replace(tmp, path)
    finally:
        if os.path.exists(tmp):
            os.unlink(tmp)


def verify_certificates(dist_id: str, inst_id: str) -> dict:
    records = asc([
        "certificates", "list",
        "--id", f"{dist_id},{inst_id}",
        "--fields", "certificateType,expirationDate,certificateContent",
        "--limit", "10",
    ])["data"]
    found = {r["id"]: r for r in records}
    require(set(found) == {dist_id, inst_id}, "Selected certificates missing from ASC account")
    all_ids = run(["security", "find-identity", "-v"], capture=True).decode("utf-8")
    code_ids = run(["security", "find-identity", "-v", "-p", "codesigning"], capture=True).decode("utf-8")
    out = {}
    for kind, cid in [("distribution", dist_id), ("installer", inst_id)]:
        attrs = found[cid]["attributes"]
        require(utc(attrs["expirationDate"]) > dt.datetime.now(dt.timezone.utc) + dt.timedelta(days=7),
                f"{kind} certificate expires within 7 days")
        sha1 = hashlib.sha1(base64.b64decode(attrs["certificateContent"], validate=True)).hexdigest().upper()
        haystack = code_ids if kind == "distribution" else all_ids
        require(re.search(r"\b" + re.escape(sha1) + r"\b", haystack) is not None,
                f"{kind} certificate {sha1} not visible in Air keychain")
        out[kind] = {"id": cid, "sha1": sha1, "expires": attrs["expirationDate"]}
    return out


def ensure_bundle_id() -> str:
    listing = asc(["bundle-ids", "list", "--identifier", BUNDLE_ID, "--limit", "10"]).get("data", [])
    for row in listing:
        if row["attributes"].get("identifier") == BUNDLE_ID:
            return row["id"]
    created = asc([
        "bundle-ids", "create",
        "--identifier", BUNDLE_ID,
        "--name", "SuperCapture",
        "--platform", "UNIVERSAL",
    ])
    return created["data"]["id"]


def validate_profile(record: dict, decoded: dict, dist_sha1: str):
    attrs = record["attributes"]
    require(attrs.get("profileType") == "MAC_APP_STORE" and attrs.get("profileState") == "ACTIVE",
            "Profile is not an active MAC_APP_STORE profile")
    require(utc(decoded["ExpirationDate"]) > dt.datetime.now(dt.timezone.utc) + dt.timedelta(days=7),
            "Profile expires in less than 7 days")
    require(decoded.get("TeamIdentifier") == [TEAM_ID], "Profile team mismatch")
    ent = decoded.get("Entitlements", {})
    app_id = ent.get("com.apple.application-identifier", ent.get("application-identifier"))
    require(app_id == f"{TEAM_ID}.{BUNDLE_ID}", f"Profile app ID mismatch: {app_id}")
    require(not ent.get("get-task-allow") and not ent.get("com.apple.security.get-task-allow"),
            "Profile has get-task-allow")
    digests = {hashlib.sha1(c).hexdigest().upper() for c in decoded.get("DeveloperCertificates", [])}
    require(dist_sha1 in digests, "Profile does not include selected distribution cert")


def prepare_signing(dist_id: str, inst_id: str, create_profile: bool):
    with exclusive_release_lock():
        certs = verify_certificates(dist_id, inst_id)
        bundle_record_id = ensure_bundle_id()
        profiles = asc([
            "profiles", "list",
            "--profile-type", "MAC_APP_STORE",
            "--name", PROFILE_NAME,
            "--limit", "20",
        ]).get("data", [])

        chosen = None
        chosen_raw = None
        chosen_decoded = None
        for row in profiles:
            content = row.get("attributes", {}).get("profileContent")
            if not content:
                continue
            raw = base64.b64decode(content, validate=True)
            decoded = decode_profile(raw)
            try:
                validate_profile(row, decoded, certs["distribution"]["sha1"])
                chosen = row
                chosen_raw = raw
                chosen_decoded = decoded
                break
            except ReleaseError:
                continue

        if chosen is None:
            require(create_profile, "No matching active SuperCapture profile; pass --create-profile")
            created = asc([
                "profiles", "create",
                "--name", PROFILE_NAME,
                "--profile-type", "MAC_APP_STORE",
                "--bundle", bundle_record_id,
                "--certificate", dist_id,
            ])["data"]
            chosen = created
            chosen_raw = base64.b64decode(created["attributes"]["profileContent"], validate=True)
            chosen_decoded = decode_profile(chosen_raw)
            validate_profile(chosen, chosen_decoded, certs["distribution"]["sha1"])

        uuid = chosen_decoded["UUID"]
        private_profile = SIGNING_STATE.parent / f"{uuid}.provisionprofile"
        write_private_file(private_profile, chosen_raw)
        for pdir in [
            pathlib.Path.home() / "Library/Developer/Xcode/UserData/Provisioning Profiles",
            pathlib.Path.home() / "Library/MobileDevice/Provisioning Profiles",
        ]:
            pdir.mkdir(parents=True, exist_ok=True)
            write_private_file(pdir / f"{uuid}.provisionprofile", chosen_raw)

        state = {
            "host": "air",
            "team_id": TEAM_ID,
            "bundle_id": BUNDLE_ID,
            "bundle_record_id": bundle_record_id,
            "profile_id": chosen["id"],
            "profile_uuid": uuid,
            "profile_name": chosen_decoded["Name"],
            "distribution_certificate_id": dist_id,
            "distribution_identity": certs["distribution"]["sha1"],
            "installer_certificate_id": inst_id,
            "installer_identity_sha1": certs["installer"]["sha1"],
            "profile_sha256": hashlib.sha256(chosen_raw).hexdigest(),
        }
        write_private_file(SIGNING_STATE, (json.dumps(state, indent=2) + "\n").encode("utf-8"))
        print(json.dumps({"state": "signing-ready", **{k: v for k, v in state.items()}}, indent=2))


def normalize_permissions(app_path: pathlib.Path):
    macos_dir = app_path / "Contents/MacOS"
    for dirpath, _, filenames in os.walk(app_path, followlinks=False):
        dp = pathlib.Path(dirpath)
        if not dp.is_symlink():
            dp.chmod(0o755)
        for name in filenames:
            fp = dp / name
            if fp.is_symlink():
                continue
            st = fp.lstat()
            is_exec = bool(st.st_mode & 0o111) or dp == macos_dir
            fp.chmod(0o755 if is_exec else 0o644)


def verify_permissions(app_path: pathlib.Path, label: str):
    macos_dir = app_path / "Contents/MacOS"
    for dirpath, _, filenames in os.walk(app_path, followlinks=False):
        dp = pathlib.Path(dirpath)
        if not dp.is_symlink():
            mode = stat.S_IMODE(dp.lstat().st_mode)
            require((mode & 0o022) == 0 and mode == 0o755, f"{label}: bad dir mode {mode:04o} on {dp}")
        for name in filenames:
            fp = dp / name
            if fp.is_symlink():
                continue
            mode = stat.S_IMODE(fp.lstat().st_mode)
            expected = 0o755 if (bool(mode & 0o111) or dp == macos_dir) else 0o644
            require((mode & 0o022) == 0 and mode == expected, f"{label}: bad file mode {mode:04o} on {fp}")


def archive_mas():
    require(SIGNING_STATE.is_file(), "Run prepare-signing first")
    cfg = json.loads(SIGNING_STATE.read_text(encoding="utf-8"))
    with exclusive_release_lock():
        print("=== 1. Running SuperCaptureCore tests (-warnings-as-errors) ===")
        run(["swift", "test", "-Xswiftc", "-warnings-as-errors"], cwd=ROOT / "Packages/SuperCaptureCore")

        print("=== 2. Generating project & archiving Universal SuperCaptureMAS ===")
        run(["xcodegen", "generate", "--spec", "project.yml"])
        out_dir = ROOT / "build/store-export"
        out_dir.mkdir(parents=True, exist_ok=True)
        for old_pkg in out_dir.glob("*.pkg"):
            old_pkg.unlink()
        archive_path = ROOT / "build/SuperCaptureMAS.xcarchive"
        if archive_path.exists():
            import shutil
            shutil.rmtree(archive_path)

        run([
            "xcodebuild",
            "-project", "SuperCapture.xcodeproj",
            "-scheme", "SuperCaptureMAS",
            "-configuration", "Release",
            "-archivePath", str(archive_path),
            "ARCHS=arm64 x86_64",
            "ONLY_ACTIVE_ARCH=NO",
            f"DEVELOPMENT_TEAM={cfg['team_id']}",
            f"CODE_SIGN_IDENTITY={cfg['distribution_identity']}",
            f"PROVISIONING_PROFILE_SPECIFIER={cfg['profile_uuid']}",
            f"PRODUCT_BUNDLE_IDENTIFIER={BUNDLE_ID}",
            f"MARKETING_VERSION={VERSION}",
            f"CURRENT_PROJECT_VERSION={BUILD_NUMBER}",
            "archive",
        ], timeout=300)

        archived_app = archive_path / "Products/Applications/SuperCapture.app"
        normalize_permissions(archived_app)

        export_opts = ROOT / "build/MASExportOptions.plist"
        export_opts.write_bytes(plistlib.dumps({
            "method": "app-store-connect",
            "destination": "export",
            "signingStyle": "manual",
            "teamID": cfg["team_id"],
            "signingCertificate": cfg["distribution_identity"],
            "installerSigningCertificate": cfg["installer_identity_sha1"],
            "provisioningProfiles": {BUNDLE_ID: cfg["profile_uuid"]},
            "uploadSymbols": True,
            "manageAppVersionAndBuildNumber": False,
        }))
        export_opts.chmod(0o600)

        print("=== 3. Exporting signed Mac App Store .pkg ===")
        run([
            "xcodebuild",
            "-exportArchive",
            "-archivePath", str(archive_path),
            "-exportPath", str(out_dir),
            "-exportOptionsPlist", str(export_opts),
        ], timeout=180)

        print("=== 4. Auditing archived app, entitlements, symbols, universal archs & .pkg payload ===")
        verify_permissions(archived_app, "Archived MAS app")
        run(["codesign", "--verify", "--deep", "--strict", str(archived_app)])
        ent = plistlib.loads(run(["codesign", "-d", "--entitlements", "-", "--xml", str(archived_app)], capture=True))
        require(ent.get("com.apple.security.app-sandbox") is True, "MAS archive missing app-sandbox=true")
        require(not ent.get("com.apple.security.get-task-allow"), "MAS archive must not include get-task-allow")
        require((archived_app / "Contents/Resources/PrivacyInfo.xcprivacy").is_file(), "Missing PrivacyInfo.xcprivacy")
        require(not (archived_app / "Contents/Resources/SuperCapture.storekit").exists(),
                "Local .storekit test file must not ship inside production MAS app")
        info_plist = plistlib.loads((archived_app / "Contents/Info.plist").read_bytes())
        require(info_plist.get("ITSAppUsesNonExemptEncryption") is False,
                "MAS Info.plist must set ITSAppUsesNonExemptEncryption = false")

        bin_path = archived_app / "Contents/MacOS/SuperCapture"
        archs = set(run(["lipo", "-archs", str(bin_path)], capture=True).decode().split())
        require(archs == {"arm64", "x86_64"}, f"Expected arm64+x86_64, got {archs}")
        nm_out = run(["nm", "-u", str(bin_path)], capture=True).decode("utf-8", errors="replace")
        require(not re.search(r"AXUIElement|CGEventTapCreate", nm_out), "Forbidden AX/CGEventTap symbol in MAS binary")

        pkgs = list(out_dir.glob("*.pkg"))
        require(len(pkgs) == 1, f"Expected 1 exported .pkg, found {len(pkgs)}")
        pkg = pkgs[0]
        run(["pkgutil", "--check-signature", str(pkg)])

        with tempfile.TemporaryDirectory(prefix="mas-payload-", dir=str(ROOT / "build")) as tmp:
            expanded = pathlib.Path(tmp) / "expanded"
            run(["pkgutil", "--expand-full", str(pkg), str(expanded)])
            apps = list(expanded.rglob("SuperCapture.app"))
            require(len(apps) == 1, "Expected 1 SuperCapture.app inside .pkg payload")
            verify_permissions(apps[0], "Expanded .pkg payload")
            run(["codesign", "--verify", "--deep", "--strict", str(apps[0])])

        pkg_sha256 = hashlib.sha256(pkg.read_bytes()).hexdigest()
        manifest = {
            "package": str(pkg),
            "packageSHA256": pkg_sha256,
            "bundleId": BUNDLE_ID,
            "version": VERSION,
            "buildNumber": BUILD_NUMBER,
            "teamId": cfg["team_id"],
            "profileUUID": cfg["profile_uuid"],
            "architectures": ["arm64", "x86_64"],
        }
        (out_dir / "verified.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
        print(json.dumps({"state": "mas-pkg-verified", **manifest}, indent=2))


def upload_mas(app_id: str):
    manifest_path = ROOT / "build/store-export/verified.json"
    require(manifest_path.is_file(), "Run archive first to generate verified SuperCapture.pkg")
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    pkg = pathlib.Path(manifest["package"])
    require(pkg.is_file(), f"Missing package {pkg}")
    require(hashlib.sha256(pkg.read_bytes()).hexdigest() == manifest["packageSHA256"], "Package hash drift")

    with exclusive_release_lock():
        app_info = asc(["apps", "view", "--id", app_id, "--fields", "name,bundleId"])
        actual_bundle = app_info.get("data", {}).get("attributes", {}).get("bundleId")
        require(actual_bundle == BUNDLE_ID,
                f"ASC app {app_id} belongs to {actual_bundle!r}, expected {BUNDLE_ID!r}")
        res = asc([
            "builds", "upload",
            "--app", app_id,
            "--pkg", str(pkg),
            "--version", manifest["version"],
            "--build-number", manifest["buildNumber"],
            "--wait",
        ], timeout=600)
        print(json.dumps({"state": "mas-build-uploaded", "appId": app_id, "asc": res}, indent=2))


def main():
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest="cmd", required=True)
    p_prep = sub.add_parser("prepare-signing")
    p_prep.add_argument("--distribution-certificate-id", default="R7FWSSTAN4")
    p_prep.add_argument("--installer-certificate-id", default="632XKHXXHJ")
    p_prep.add_argument("--create-profile", action="store_true")
    sub.add_parser("archive")
    p_up = sub.add_parser("upload")
    p_up.add_argument("--app-id", required=True)
    args = parser.parse_args()

    if args.cmd == "prepare-signing":
        prepare_signing(args.distribution_certificate_id, args.installer_certificate_id, args.create_profile)
    elif args.cmd == "archive":
        archive_mas()
    elif args.cmd == "upload":
        upload_mas(args.app_id)


if __name__ == "__main__":
    try:
        main()
    except ReleaseError as e:
        raise SystemExit(f"ERROR: {e}")
