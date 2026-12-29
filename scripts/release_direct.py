#!/usr/bin/env python3
import contextlib
import datetime
import fcntl
import hashlib
import json
import os
import pathlib
import plistlib
import shutil
import stat
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[1]
TEAM_ID = "76F7XS4UG9"
BUNDLE_ID = "io.github.kaylaoneal.SuperCapture.direct"
DEV_ID_IDENTITY = "Developer ID Application: hunan bage intelligent technology Co., LTD (76F7XS4UG9)"
RELEASE_LOCK = pathlib.Path.home() / ".config/yxh-release/release.lock"
ASC_LAUNCHER = pathlib.Path.home() / ".config/apple-release/bin/asc-infra.py"


@contextlib.contextmanager
def exclusive_release_lock():
    flags = os.O_RDWR | getattr(os, "O_CLOEXEC", 0) | getattr(os, "O_NOFOLLOW", 0)
    fd = os.open(str(RELEASE_LOCK), flags)
    acquired = False
    try:
        st = os.fstat(fd)
        if not (stat.S_ISREG(st.st_mode) and st.st_uid == os.getuid() and (st.st_mode & 0o022) == 0):
            raise RuntimeError("Managed release lock permissions invalid")
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        acquired = True
        yield
    finally:
        if acquired:
            fcntl.flock(fd, fcntl.LOCK_UN)
        os.close(fd)


def run(args, cwd=ROOT, capture=False):
    result = subprocess.run(
        args,
        cwd=str(cwd),
        check=True,
        umask=0o022,
        text=True,
        capture_output=capture,
    )
    return result.stdout if capture else ""


def normalize_permissions(app_path: pathlib.Path):
    macos_dir = app_path / "Contents/MacOS"
    for dirpath, dirnames, filenames in os.walk(app_path, followlinks=False):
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


def verify_universal_binary(binary_path: pathlib.Path):
    archs = set(run(["lipo", "-archs", str(binary_path)], capture=True).split())
    if archs != {"arm64", "x86_64"}:
        raise RuntimeError(f"Expected universal arm64+x86_64 for {binary_path}, got {archs}")


def sha256_file(path: pathlib.Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        while True:
            chunk = f.read(1024 * 1024)
            if not chunk:
                break
            h.update(chunk)
    return h.hexdigest()


def notarize_file(artifact_path: pathlib.Path) -> dict:
    if not (ASC_LAUNCHER.is_file() and not ASC_LAUNCHER.is_symlink()):
        raise RuntimeError("Managed ASC launcher unavailable on Air")
    cmd = [
        sys.executable,
        "-I",
        str(ASC_LAUNCHER),
        "notarization",
        "submit",
        "--file",
        str(artifact_path),
        "--wait",
        "--poll-interval",
        "10s",
        "--timeout",
        "30m",
        "--output",
        "json",
    ]
    raw = run(cmd, capture=True)
    data = json.loads(raw)
    node = data.get("data", data)
    attrs = node.get("attributes", node)
    status = attrs.get("status")
    sub_id = node.get("id") or data.get("id")
    if status != "Accepted":
        raise RuntimeError(f"Notarization failed: {json.dumps(data)}")
    return {"id": sub_id, "status": status}


def main():
    skip_notarize = "--skip-notarize" in sys.argv
    out_dir = ROOT / "build/release-direct"
    derived = ROOT / "build/DerivedDataReleaseDirect"

    with exclusive_release_lock():
        if out_dir.exists():
            shutil.rmtree(out_dir)
        out_dir.mkdir(parents=True, exist_ok=True)
        if derived.exists():
            shutil.rmtree(derived)

        git_commit = run(["git", "rev-parse", "HEAD"], capture=True).strip()
        git_short = run(["git", "rev-parse", "--short", "HEAD"], capture=True).strip()
        git_branch = run(["git", "rev-parse", "--abbrev-ref", "HEAD"], capture=True).strip()
        git_dirty = bool(run(["git", "status", "--porcelain"], capture=True).strip())
        built_at = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")

        print("=== 1. Running SuperCaptureCore tests (-warnings-as-errors) ===")
        run(["swift", "test", "-Xswiftc", "-warnings-as-errors"], cwd=ROOT / "Packages/SuperCaptureCore")

        print("=== 2. Generating Xcode project & building Universal Release SuperCaptureDirect ===")
        run(["xcodegen", "generate", "--spec", "project.yml"])
        run([
            "xcodebuild",
            "-project",
            "SuperCapture.xcodeproj",
            "-scheme",
            "SuperCaptureDirect",
            "-configuration",
            "Release",
            "-derivedDataPath",
            str(derived),
            "ARCHS=arm64 x86_64",
            "ONLY_ACTIVE_ARCH=NO",
            f"DEVELOPMENT_TEAM={TEAM_ID}",
            f"CODE_SIGN_IDENTITY={DEV_ID_IDENTITY}",
            "OTHER_CODE_SIGN_FLAGS=--timestamp",
            "build",
        ])

        built_app = derived / "Build/Products/Release/SuperCapture Direct.app"
        staged_app = out_dir / "SuperCapture Direct.app"
        shutil.copytree(built_app, staged_app, symlinks=True)

        app_bin = staged_app / "Contents/MacOS/SuperCapture Direct"
        cli_bin = staged_app / "Contents/MacOS/supercapture"
        verify_universal_binary(app_bin)
        verify_universal_binary(cli_bin)

        print("=== 3. Normalizing permissions & inside-out Developer ID signing with timestamp ===")
        normalize_permissions(staged_app)
        run([
            "codesign",
            "--force",
            "--options",
            "runtime",
            "--timestamp",
            "--sign",
            DEV_ID_IDENTITY,
            str(cli_bin),
        ])
        run([
            "codesign",
            "--force",
            "--options",
            "runtime",
            "--timestamp",
            "--entitlements",
            str(ROOT / "Apps/Direct/SuperCaptureDirect.entitlements"),
            "--sign",
            DEV_ID_IDENTITY,
            str(staged_app),
        ])
        run(["codesign", "--verify", "--deep", "--strict", "--verbose=2", str(staged_app)])

        ent = plistlib.loads(subprocess.check_output(
            ["codesign", "-d", "--entitlements", "-", "--xml", str(staged_app)],
            stderr=subprocess.DEVNULL,
        ))
        if ent.get("com.apple.security.get-task-allow"):
            raise RuntimeError("Release Direct app unexpectedly has get-task-allow")
        if ent.get("com.apple.security.app-sandbox"):
            raise RuntimeError("Release Direct app unexpectedly has app-sandbox enabled")
        if ent.get("com.apple.security.automation.apple-events") is not True:
            raise RuntimeError("Release Direct app missing com.apple.security.automation.apple-events")

        if not (staged_app / "Contents/Resources/PrivacyInfo.xcprivacy").is_file():
            raise RuntimeError("Release Direct app missing Contents/Resources/PrivacyInfo.xcprivacy")
        if (staged_app / "Contents/Resources/SuperCapture.storekit").exists():
            raise RuntimeError("Release Direct app unexpectedly contains SuperCapture.storekit")

        info_plist = plistlib.loads((staged_app / "Contents/Info.plist").read_bytes())
        version = str(info_plist["CFBundleShortVersionString"])
        build_number = str(info_plist["CFBundleVersion"])
        artifact_stem = f"SuperCapture-Direct-{version}-b{build_number}-{git_short}-universal"

        print("=== 3b. Verifying signed Release Direct bundle (--self-test & CLI --version) ===")
        run([str(app_bin), "--self-test"])
        run([str(cli_bin), "--version"])

        print("=== 4. Creating signed DMG ===")
        dmg_path = out_dir / f"{artifact_stem}.dmg"
        with tempfile.TemporaryDirectory(prefix="sc-dmg-", dir=str(out_dir)) as tmp:
            stage = pathlib.Path(tmp)
            shutil.copytree(staged_app, stage / "SuperCapture Direct.app", symlinks=True)
            os.symlink("/Applications", stage / "Applications")
            run([
                "hdiutil",
                "create",
                "-volname",
                "SuperCapture Direct",
                "-srcfolder",
                str(stage),
                "-ov",
                "-format",
                "UDZO",
                str(dmg_path),
            ])

        run([
            "codesign",
            "--force",
            "--timestamp",
            "--sign",
            DEV_ID_IDENTITY,
            str(dmg_path),
        ])

        notary_receipt = {"status": "skipped"}
        if not skip_notarize:
            print("=== 5. Submitting DMG to Apple Notary Service (--wait) ===")
            notary_receipt = notarize_file(dmg_path)
            print("Notary receipt:", json.dumps(notary_receipt))

            print("=== 6. Stapling ticket onto DMG and .app bundle ===")
            run(["xcrun", "stapler", "staple", str(dmg_path)])
            run(["xcrun", "stapler", "validate", str(dmg_path)])
            run(["xcrun", "stapler", "staple", str(staged_app)])
            run(["xcrun", "stapler", "validate", str(staged_app)])

            print("=== 7. Verifying Gatekeeper (spctl) on .app and .dmg ===")
            run(["spctl", "-a", "-vv", "--type", "execute", str(staged_app)])
            run(["spctl", "-a", "-vv", "--type", "open", "--context", "context:primary-signature", str(dmg_path)])

        print("=== 8. Creating ZIP of stapled .app and SHA256SUMS.txt ===")
        zip_path = out_dir / f"{artifact_stem}.zip"
        run(["ditto", "-c", "-k", "--keepParent", str(staged_app), str(zip_path)])

        checksums = [
            f"{sha256_file(dmg_path)}  {dmg_path.name}",
            f"{sha256_file(zip_path)}  {zip_path.name}",
        ]
        sums_path = out_dir / "SHA256SUMS.txt"
        sums_path.write_text("\n".join(checksums) + "\n", encoding="utf-8")

        receipt = {
            "edition": "direct",
            "version": version,
            "buildNumber": build_number,
            "bundleId": BUNDLE_ID,
            "teamId": TEAM_ID,
            "gitCommit": git_commit,
            "gitBranch": git_branch,
            "gitDirty": git_dirty,
            "builtAt": built_at,
            "architectures": ["arm64", "x86_64"],
            "notary": notary_receipt,
            "artifacts": {
                dmg_path.name: sha256_file(dmg_path),
                zip_path.name: sha256_file(zip_path),
            },
        }
        (out_dir / "release-receipt.json").write_text(json.dumps(receipt, indent=2) + "\n", encoding="utf-8")
        print(json.dumps(receipt, indent=2))


if __name__ == "__main__":
    main()
