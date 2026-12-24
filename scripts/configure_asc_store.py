#!/usr/bin/env python3
import csv
import json
import pathlib
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[1]
ASC = pathlib.Path.home() / ".config/apple-release/bin/asc-infra.py"
APP_ID = "6851541943"
VERSION_ID = "aec4cee3-2ae8-4345-a649-cc61e803a6bc"
REF_CONTACT_VERSION_ID = "8e9fc230-b477-4f58-bab6-f2db4a1060f1"
PAYWALL_SHOT = ROOT / "AppStore/Screenshots/iap-review-paywall.png"
PRIVACY_URL = "https://kaylaoneal.github.io/SuperCapture/privacy.html"
SUPPORT_URL = "https://kaylaoneal.github.io/SuperCapture/support.html"
MARKETING_URL = "https://kaylaoneal.github.io/SuperCapture/"


def asc(args, timeout=300, allow_fail=False):
    proc = subprocess.run(
        [sys.executable, "-I", str(ASC), *args, "--output", "json"],
        cwd=str(ROOT),
        capture_output=True,
        text=True,
        timeout=timeout,
    )
    if proc.returncode != 0:
        if allow_fail:
            return None
        msg = (proc.stderr or proc.stdout or "").strip()
        raise RuntimeError(f"asc {' '.join(args[:4])} failed ({proc.returncode}): {msg[-1000:]}")
    out = proc.stdout.strip()
    return json.loads(out) if out else {}


def parse_md_sections(path: pathlib.Path) -> dict:
    sections = {}
    current = None
    buf = []
    for line in path.read_text(encoding="utf-8").splitlines():
        if line.startswith("## "):
            if current is not None:
                sections[current] = "\n".join(buf).strip()
            current = line[3:].strip()
            buf = []
        elif current is not None:
            buf.append(line)
    if current is not None:
        sections[current] = "\n".join(buf).strip()
    return sections


def get_section(sections: dict, prefix: str) -> str:
    for k, v in sections.items():
        if k.startswith(prefix):
            return v
    raise KeyError(f"Missing section starting with {prefix!r}")


def escape_strings(value: str) -> str:
    return value.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")


def configure_lifetime_iap(all_territories: list[str]) -> dict:
    product_id = "io.github.kaylaoneal.SuperCapture.lifetime"
    existing = asc(["iap", "list", "--app", APP_ID]).get("data", [])
    iap = next((x for x in existing if x["attributes"].get("productId") == product_id), None)
    if iap is None:
        iap = asc([
            "iap", "create",
            "--app", APP_ID,
            "--type", "NON_CONSUMABLE",
            "--ref-name", "SuperCapture Pro Lifetime",
            "--product-id", product_id,
            "--family-sharable",
        ])["data"]
    iap_id = iap["id"]

    versions = asc(["iap", "versions", "list", "--iap-id", iap_id]).get("data", [])
    if versions:
        ver_id = versions[0]["id"]
    else:
        ver_id = asc(["iap", "versions", "create", "--iap-id", iap_id])["data"]["id"]

    existing_locs = {
        x["attributes"]["locale"]
        for x in asc(["iap", "versions", "localizations", "list", "--version-id", ver_id]).get("data", [])
    }
    desired_locs = [
        ("en-US", "SuperCapture Pro Lifetime", "Unlock all SuperCapture Pro features permanently."),
        ("zh-Hans", "SuperCapture Pro 永久买断", "一次性解锁全部悬浮贴图、无损标注与离线 OCR 专业功能。"),
    ]
    for loc, name, desc in desired_locs:
        if loc not in existing_locs:
            asc([
                "iap", "versions", "localizations", "create",
                "--version-id", ver_id,
                "--locale", loc,
                "--name", name,
                "--description", desc,
            ])

    asc([
        "iap", "pricing", "availability", "set",
        "--iap-id", iap_id,
        "--territories", ",".join(all_territories),
        "--available-in-new-territories",
    ])
    asc([
        "iap", "pricing", "schedules", "create",
        "--iap-id", iap_id,
        "--base-territory", "USA",
        "--price", "9.99",
    ])

    view = asc(["iap", "view", "--id", iap_id])["data"]
    has_shot = asc(["iap", "review-screenshots", "view", "--iap-id", iap_id], allow_fail=True)
    if not (isinstance(has_shot, dict) and has_shot.get("data")):
        asc([
            "iap", "review-screenshots", "create",
            "--iap-id", iap_id,
            "--file", str(PAYWALL_SHOT),
        ])
        view = asc(["iap", "view", "--id", iap_id])["data"]

    attrs = view["attributes"]
    return {
        "iapId": iap_id,
        "iapVersionId": ver_id,
        "productId": attrs.get("productId"),
        "state": attrs.get("state"),
        "familySharable": attrs.get("familySharable"),
    }


def configure_yearly_subscription(all_territories: list[str]) -> dict:
    groups = asc(["subscriptions", "groups", "list", "--app", APP_ID]).get("data", [])
    grp = next((x for x in groups if x["attributes"].get("referenceName") == "SuperCapture Pro"), None)
    if grp is None:
        grp = asc([
            "subscriptions", "groups", "create",
            "--app", APP_ID,
            "--reference-name", "SuperCapture Pro",
        ])["data"]
    grp_id = grp["id"]

    grp_versions = asc(["subscriptions", "groups", "versions", "list", "--group-id", grp_id]).get("data", [])
    if grp_versions:
        grp_ver_id = grp_versions[0]["id"]
    else:
        grp_ver_id = asc(["subscriptions", "groups", "versions", "create", "--group-id", grp_id])["data"]["id"]

    existing_grp_locs = {
        x["attributes"]["locale"]
        for x in asc(["subscriptions", "groups", "versions", "localizations", "list", "--version-id", grp_ver_id]).get("data", [])
    }
    for loc in ("en-US", "zh-Hans"):
        if loc not in existing_grp_locs:
            asc([
                "subscriptions", "groups", "versions", "localizations", "create",
                "--version-id", grp_ver_id,
                "--locale", loc,
                "--name", "SuperCapture Pro",
                "--custom-app-name", "SuperCapture",
            ])

    product_id = "io.github.kaylaoneal.SuperCapture.yearly"
    subs = asc(["subscriptions", "list", "--group-id", grp_id]).get("data", [])
    sub = next((x for x in subs if x["attributes"].get("productId") == product_id), None)
    if sub is None:
        sub = asc([
            "subscriptions", "create",
            "--group-id", grp_id,
            "--reference-name", "SuperCapture Pro Yearly",
            "--product-id", product_id,
            "--subscription-period", "ONE_YEAR",
            "--family-sharable",
        ])["data"]
    sub_id = sub["id"]

    sub_versions = asc(["subscriptions", "versions", "list", "--subscription-id", sub_id]).get("data", [])
    if sub_versions:
        sub_ver_id = sub_versions[0]["id"]
    else:
        sub_ver_id = asc(["subscriptions", "versions", "create", "--subscription-id", sub_id])["data"]["id"]

    existing_sub_locs = {
        x["attributes"]["locale"]
        for x in asc(["subscriptions", "versions", "localizations", "list", "--version-id", sub_ver_id]).get("data", [])
    }
    desired_sub_locs = [
        ("en-US", "SuperCapture Pro Yearly", "Unlimited pins, groups, history re-edit, and OCR."),
        ("zh-Hans", "SuperCapture Pro 年付订阅", "解锁无限悬浮贴图、分组独奏、历史复编辑与离线 OCR。"),
    ]
    for loc, name, desc in desired_sub_locs:
        if loc not in existing_sub_locs:
            asc([
                "subscriptions", "versions", "localizations", "create",
                "--version-id", sub_ver_id,
                "--locale", loc,
                "--name", name,
                "--description", desc,
            ])

    asc([
        "subscriptions", "pricing", "availability", "edit",
        "--subscription-id", sub_id,
        "--territories", ",".join(all_territories),
        "--available-in-new-territories",
    ])
    asc([
        "subscriptions", "pricing", "equalize",
        "--subscription-id", sub_id,
        "--base-territory", "USA",
        "--base-price", "3.99",
        "--workers", "8",
        "--confirm",
    ], timeout=300)

    existing_intro = asc(["subscriptions", "offers", "introductory", "list", "--subscription-id", sub_id, "--paginate"]).get("data", [])
    if len(existing_intro) < len(all_territories):
        with tempfile.NamedTemporaryFile("w", suffix=".csv", delete=False, encoding="utf-8", newline="") as tf:
            writer = csv.writer(tf)
            writer.writerow(["territory"])
            for t in all_territories:
                writer.writerow([t])
            csv_path = pathlib.Path(tf.name)
        try:
            asc([
                "subscriptions", "offers", "introductory", "import",
                "--subscription-id", sub_id,
                "--input", str(csv_path),
                "--offer-duration", "TWO_WEEKS",
                "--offer-mode", "FREE_TRIAL",
                "--number-of-periods", "1",
                "--confirm",
            ], timeout=300)
        finally:
            csv_path.unlink(missing_ok=True)

    has_shot = asc(["subscriptions", "review", "app-store-screenshot", "view", "--subscription-id", sub_id], allow_fail=True)
    if not (isinstance(has_shot, dict) and has_shot.get("data")):
        asc([
            "subscriptions", "review", "screenshots", "create",
            "--subscription-id", sub_id,
            "--file", str(PAYWALL_SHOT),
        ])

    view = asc(["subscriptions", "view", "--id", sub_id])["data"]
    attrs = view["attributes"]
    intro_count = len(asc(["subscriptions", "offers", "introductory", "list", "--subscription-id", sub_id, "--paginate"]).get("data", []))
    return {
        "groupId": grp_id,
        "groupVersionId": grp_ver_id,
        "subscriptionId": sub_id,
        "subscriptionVersionId": sub_ver_id,
        "productId": attrs.get("productId"),
        "state": attrs.get("state"),
        "subscriptionPeriod": attrs.get("subscriptionPeriod"),
        "familySharable": attrs.get("familySharable"),
        "introOffersCount": intro_count,
    }


def configure_metadata_and_screenshots() -> dict:
    en = parse_md_sections(ROOT / "AppStore/Copy/metadata_en.md")
    zh = parse_md_sections(ROOT / "AppStore/Copy/metadata_zh.md")

    en_name = get_section(en, "App Name")
    en_sub = get_section(en, "Subtitle")
    en_promo = get_section(en, "Promotional Text")
    en_kw = get_section(en, "Keywords")
    en_desc = get_section(en, "Description")
    review_notes = get_section(en, "App Store Review Notes")

    zh_name = get_section(zh, "应用名称")
    zh_sub = get_section(zh, "副标题")
    zh_promo = get_section(zh, "宣传文本")
    zh_kw = get_section(zh, "关键词")
    zh_desc = get_section(zh, "应用描述")

    with tempfile.TemporaryDirectory(prefix="sc-appinfo-") as td:
        tdir = pathlib.Path(td)
        (tdir / "en-US.strings").write_text(
            f'"name" = "{escape_strings(en_name)}";\n'
            f'"subtitle" = "{escape_strings(en_sub)}";\n'
            f'"privacyPolicyUrl" = "{escape_strings(PRIVACY_URL)}";\n',
            encoding="utf-8",
        )
        (tdir / "zh-Hans.strings").write_text(
            f'"name" = "{escape_strings(zh_name)}";\n'
            f'"subtitle" = "{escape_strings(zh_sub)}";\n'
            f'"privacyPolicyUrl" = "{escape_strings(PRIVACY_URL)}";\n',
            encoding="utf-8",
        )
        asc(["localizations", "upload", "--app", APP_ID, "--type", "app-info", "--path", str(tdir)])

    asc([
        "localizations", "create",
        "--version", VERSION_ID,
        "--locale", "en-US",
        "--description", en_desc,
        "--keywords", en_kw,
        "--promotional-text", en_promo,
        "--support-url", SUPPORT_URL,
        "--marketing-url", MARKETING_URL,
        "--if-exists", "update",
    ])
    asc([
        "localizations", "create",
        "--version", VERSION_ID,
        "--locale", "zh-Hans",
        "--description", zh_desc,
        "--keywords", zh_kw,
        "--promotional-text", zh_promo,
        "--support-url", SUPPORT_URL,
        "--marketing-url", MARKETING_URL,
        "--if-exists", "update",
    ])

    asc(["categories", "set", "--app", APP_ID, "--primary", "PRODUCTIVITY", "--secondary", "GRAPHICS_AND_DESIGN"])
    asc(["age-rating", "edit", "--app", APP_ID, "--all-none"])
    asc(["apps", "content-rights", "edit", "--app", APP_ID, "--uses-third-party-content=false"])

    ref_detail = asc(["review", "details-for-version", "--version-id", REF_CONTACT_VERSION_ID])["data"]["attributes"]
    asc([
        "review", "details-create",
        "--version-id", VERSION_ID,
        "--contact-first-name", ref_detail["contactFirstName"],
        "--contact-last-name", ref_detail["contactLastName"],
        "--contact-email", ref_detail["contactEmail"],
        "--contact-phone", ref_detail["contactPhone"],
        "--demo-account-required=false",
        "--notes", review_notes,
        "--if-exists", "update",
    ])

    en_shots = asc([
        "screenshots", "upload",
        "--app", APP_ID,
        "--version-id", VERSION_ID,
        "--locale", "en-US",
        "--path", str(ROOT / "AppStore/Screenshots/en"),
        "--device-type", "DESKTOP",
        "--skip-existing",
    ], timeout=300)
    zh_shots = asc([
        "screenshots", "upload",
        "--app", APP_ID,
        "--version-id", VERSION_ID,
        "--locale", "zh-Hans",
        "--path", str(ROOT / "AppStore/Screenshots/zh-Hans"),
        "--device-type", "DESKTOP",
        "--skip-existing",
    ], timeout=300)

    en_locs = en_shots.get("localizations", []) if isinstance(en_shots, dict) else []
    zh_locs = zh_shots.get("localizations", []) if isinstance(zh_shots, dict) else []
    return {
        "localesConfigured": ["en-US", "zh-Hans"],
        "enScreenshotsUploaded": len(en_locs[0].get("results", [])) if en_locs else 0,
        "zhScreenshotsUploaded": len(zh_locs[0].get("results", [])) if zh_locs else 0,
        "reviewDetailsConfigured": True,
    }


def main():
    territories = [x["id"] for x in asc(["pricing", "territories", "list", "--paginate"])["data"]]
    print(f"Loaded {len(territories)} ASC territories", flush=True)

    print("=== 1. Configuring Lifetime IAP ($9.99) ===", flush=True)
    iap_res = configure_lifetime_iap(territories)
    print(json.dumps(iap_res, indent=2), flush=True)

    print("=== 2. Configuring Yearly Subscription ($3.99/yr + 14-day free trial) ===", flush=True)
    sub_res = configure_yearly_subscription(territories)
    print(json.dumps(sub_res, indent=2), flush=True)

    print("=== 3. Configuring Bilingual Metadata, Categories, Age Rating, Review Details & Screenshots ===", flush=True)
    meta_res = configure_metadata_and_screenshots()
    print(json.dumps(meta_res, indent=2), flush=True)

    summary = {"appId": APP_ID, "versionId": VERSION_ID, "iap": iap_res, "subscription": sub_res, "metadata": meta_res}
    out_file = ROOT / "build/store-export/asc-store-configured.json"
    out_file.parent.mkdir(parents=True, exist_ok=True)
    out_file.write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")
    print("ALL ASC STORE CONFIGURATION STEPS COMPLETED", flush=True)


if __name__ == "__main__":
    main()
