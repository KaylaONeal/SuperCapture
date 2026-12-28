#!/usr/bin/env python3
import argparse
import csv
import json
import os
import pathlib
import subprocess
import sys
import tempfile
import urllib.parse

ROOT = pathlib.Path(__file__).resolve().parents[1]
ASC = pathlib.Path.home() / ".config/apple-release/bin/asc-infra.py"
APP_ID = "6851541943"
LIFETIME_IAP_ID = "6851544094"
YEARLY_SUB_ID = "6851544352"
REDEEM_BASE_URL = f"https://apps.apple.com/redeem?ctx=offercodes&id={APP_ID}"
VALID_ONE_TIME_QUANTITIES = [500, 1000, 1500, 2000, 2500, 5000, 7500, 10000, 15000, 20000, 25000]


def asc_raw(args, timeout=180):
    if not ASC.is_file() or ASC.is_symlink():
        raise RuntimeError(f"Managed ASC launcher unavailable at {ASC}")
    proc = subprocess.run(
        [sys.executable, "-I", str(ASC), *args],
        cwd=str(ROOT),
        capture_output=True,
        text=True,
        timeout=timeout,
    )
    if proc.returncode != 0:
        msg = (proc.stderr or proc.stdout or "").strip()
        raise RuntimeError(f"asc {' '.join(args[:4])} failed ({proc.returncode}): {msg[-1200:]}")
    return proc.stdout


def asc_json(args, timeout=180):
    out = asc_raw([*args, "--output", "json"], timeout=timeout).strip()
    return json.loads(out) if out else {}


def redeem_url(code: str) -> str:
    return f"{REDEEM_BASE_URL}&code={urllib.parse.quote(code.strip().upper(), safe='')}"


def write_private_csv(path: pathlib.Path, fieldnames: list[str], rows: list[dict]):
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    fd, tmp = tempfile.mkstemp(prefix=".sc-codes-", dir=str(path.parent))
    try:
        with os.fdopen(fd, "w", encoding="utf-8", newline="") as f:
            writer = csv.DictWriter(f, fieldnames=fieldnames)
            writer.writeheader()
            for row in rows:
                writer.writerow(row)
            f.flush()
            os.fsync(f.fileno())
        os.chmod(tmp, 0o600)
        os.replace(tmp, path)
    finally:
        if os.path.exists(tmp):
            os.unlink(tmp)


def cmd_status():
    lifetime_codes = asc_json(["iap", "offer-codes", "list", "--iap-id", LIFETIME_IAP_ID]).get("data", [])
    lifetime_details = []
    for offer in lifetime_codes:
        oid = offer["id"]
        custom = asc_json(["iap", "offer-codes", "custom-codes", "list", "--offer-code-id", oid]).get("data", [])
        one_time = asc_json(["iap", "offer-codes", "one-time-codes", "list", "--offer-code-id", oid]).get("data", [])
        lifetime_details.append({
            "id": oid,
            "name": offer.get("attributes", {}).get("name"),
            "active": offer.get("attributes", {}).get("active"),
            "totalNumberOfCodes": offer.get("attributes", {}).get("totalNumberOfCodes"),
            "customCodes": [
                {
                    "id": c["id"],
                    "code": c.get("attributes", {}).get("customCode"),
                    "quantity": c.get("attributes", {}).get("numberOfCodes"),
                    "active": c.get("attributes", {}).get("active"),
                    "expirationDate": c.get("attributes", {}).get("expirationDate"),
                    "redeemUrl": redeem_url(c.get("attributes", {}).get("customCode", "")),
                }
                for c in custom
            ],
            "oneTimeBatches": [
                {
                    "id": b["id"],
                    "quantity": b.get("attributes", {}).get("numberOfCodes"),
                    "active": b.get("attributes", {}).get("active"),
                    "expirationDate": b.get("attributes", {}).get("expirationDate"),
                    "environment": b.get("attributes", {}).get("environment"),
                }
                for b in one_time
            ],
        })

    yearly_codes = asc_json(["subscriptions", "offers", "offer-codes", "list", "--subscription-id", YEARLY_SUB_ID]).get("data", [])
    print(json.dumps({
        "appId": APP_ID,
        "lifetimeIapId": LIFETIME_IAP_ID,
        "yearlySubId": YEARLY_SUB_ID,
        "redeemBaseUrl": REDEEM_BASE_URL,
        "lifetimeOfferCodes": lifetime_details,
        "yearlyOfferCodesCount": len(yearly_codes),
    }, indent=2))


HEADER_TOKENS = {"code", "codes", "offer code", "offer_code", "one-time code", "one_time_code"}
LIVE_APP_STATES = {"READY_FOR_SALE", "READY_FOR_DISTRIBUTION"}


def parse_one_time_values(raw_text: str) -> list[str]:
    stripped = raw_text.strip()
    if not stripped:
        return []
    if stripped.startswith("{") or stripped.startswith("["):
        parsed = json.loads(stripped)
        if isinstance(parsed, dict):
            values = parsed.get("codes") or parsed.get("values") or parsed.get("data") or []
            if isinstance(values, str):
                lines = [line.strip() for line in values.splitlines() if line.strip()]
            else:
                lines = [str(v).strip() for v in values if str(v).strip()]
        elif isinstance(parsed, list):
            lines = [str(v).strip() for v in parsed if str(v).strip()]
        else:
            lines = []
    else:
        lines = [line.strip() for line in stripped.splitlines() if line.strip()]
    return [line for line in lines if line.lower() not in HEADER_TOKENS]


def slice_codes(codes: list[str], offset: int, limit: int) -> list[str]:
    tail = codes[offset:]
    return tail[:limit] if limit > 0 else tail


def verify_approval_gates(require_active_app: bool):
    iap_state = asc_json(["iap", "view", "--id", LIFETIME_IAP_ID]).get("data", {}).get("attributes", {}).get("state")
    if iap_state != "APPROVED":
        raise RuntimeError(
            f"Lifetime IAP {LIFETIME_IAP_ID} state is {iap_state}; Apple requires APPROVED before creating offer code batches."
        )
    if require_active_app:
        versions = asc_json(["versions", "list", "--app", APP_ID]).get("data", [])
        states = [v.get("attributes", {}).get("appStoreState") for v in versions]
        if not any(s in LIVE_APP_STATES for s in states):
            raise RuntimeError(
                f"App {APP_ID} version states are {states}; Apple requires an active app ({sorted(LIVE_APP_STATES)}) for PRODUCTION one-time codes."
            )


def cmd_create_lifetime_free(args):
    if args.offset < 0:
        raise RuntimeError("--offset must be >= 0")
    if args.export_limit < 0:
        raise RuntimeError("--export-limit must be >= 0")
    if args.one_time_quantity < 0:
        raise RuntimeError("--one-time-quantity must be >= 0")
    if args.one_time_quantity > 0:
        if args.one_time_quantity not in VALID_ONE_TIME_QUANTITIES:
            raise RuntimeError(
                f"--one-time-quantity must be one of {VALID_ONE_TIME_QUANTITIES} (Apple API minimum is 500; use --export-limit 50 to slice)"
            )
        if not args.expiration_date:
            raise RuntimeError("--expiration-date YYYY-MM-DD is required for one-time codes")

    if args.custom_code or args.one_time_quantity > 0:
        verify_approval_gates(require_active_app=(args.one_time_quantity > 0 and args.environment == "PRODUCTION"))

    if args.territories.upper() == "ALL":
        territories = [x["id"] for x in asc_json(["pricing", "territories", "list", "--paginate"]).get("data", [])]
    else:
        territories = [t.strip().upper() for t in args.territories.split(",") if t.strip()]
    if not territories:
        raise RuntimeError("No territories resolved for offer code creation")

    existing = asc_json(["iap", "offer-codes", "list", "--iap-id", LIFETIME_IAP_ID]).get("data", [])
    offer = next((x for x in existing if x.get("attributes", {}).get("name") == args.name), None)
    if offer is None:
        prices_arg = ",".join(f"{t}:FREE" for t in territories)
        create_cmd = [
            "iap", "offer-codes", "create",
            "--iap-id", LIFETIME_IAP_ID,
            "--name", args.name,
            "--prices", prices_arg,
        ]
        if args.eligibilities:
            create_cmd.extend(["--eligibilities", args.eligibilities])
        offer = asc_json(create_cmd, timeout=300)["data"]
    offer_id = offer["id"]

    rows = []
    custom_result = None
    if args.custom_code:
        custom_cmd = [
            "iap", "offer-codes", "custom-codes", "create",
            "--offer-code-id", offer_id,
            "--custom-code", args.custom_code.strip().upper(),
            "--quantity", str(args.custom_quantity),
        ]
        if args.expiration_date:
            custom_cmd.extend(["--expiration-date", args.expiration_date])
        custom_result = asc_json(custom_cmd)["data"]
        code_val = custom_result.get("attributes", {}).get("customCode", args.custom_code.strip().upper())
        rows.append({
            "type": "custom",
            "code": code_val,
            "redeem_url": redeem_url(code_val),
            "quantity": str(args.custom_quantity),
            "expiration_date": args.expiration_date or "",
        })

    one_time_result = None
    one_time_codes = []
    selected_codes = []
    all_csv_path = None
    if args.one_time_quantity > 0:
        existing_batches = asc_json(["iap", "offer-codes", "one-time-codes", "list", "--offer-code-id", offer_id]).get("data", [])
        active_batches = [
            b for b in existing_batches
            if b.get("attributes", {}).get("active") and b.get("attributes", {}).get("environment") == args.environment
        ]
        if active_batches and not args.allow_additional_batch:
            batch_id = active_batches[0]["id"]
            raise RuntimeError(
                f"Active {args.environment} one-time batch {batch_id} already exists for {args.name}. "
                f"Export slices with: python3 -I scripts/manage_offer_codes.py export-one-time --one-time-code-id {batch_id} --offset 0 --export-limit 50 "
                f"(or pass --allow-additional-batch to mint another batch)."
            )
        ot_cmd = [
            "iap", "offer-codes", "one-time-codes", "create",
            "--offer-code-id", offer_id,
            "--quantity", str(args.one_time_quantity),
            "--expiration-date", args.expiration_date,
            "--environment", args.environment,
        ]
        one_time_result = asc_json(ot_cmd)["data"]
        batch_id = one_time_result["id"]
        print(f"Created one-time batch {batch_id} (quantity={args.one_time_quantity}, environment={args.environment})", file=sys.stderr, flush=True)
        raw_vals = asc_raw(["iap", "offer-codes", "one-time-codes", "values", "--one-time-code-id", batch_id])
        one_time_codes = parse_one_time_values(raw_vals)
        selected_codes = slice_codes(one_time_codes, args.offset, args.export_limit)
        if args.offset > 0 or (args.export_limit > 0 and len(selected_codes) < len(one_time_codes)):
            all_csv_path = ROOT / f"build/store-export/offer-codes-{args.name}-{batch_id}-all.csv"
            all_rows = [
                {
                    "type": "one_time",
                    "code": code,
                    "redeem_url": redeem_url(code),
                    "quantity": "1",
                    "expiration_date": args.expiration_date,
                }
                for code in one_time_codes
            ]
            write_private_csv(all_csv_path, ["type", "code", "redeem_url", "quantity", "expiration_date"], all_rows)
        for code in selected_codes:
            rows.append({
                "type": "one_time",
                "code": code,
                "redeem_url": redeem_url(code),
                "quantity": "1",
                "expiration_date": args.expiration_date,
            })

    out_csv = pathlib.Path(args.out_csv) if args.out_csv else (ROOT / f"build/store-export/offer-codes-{args.name}.csv")
    if rows:
        write_private_csv(out_csv, ["type", "code", "redeem_url", "quantity", "expiration_date"], rows)

    print(json.dumps({
        "offerCodeId": offer_id,
        "name": args.name,
        "territoriesCount": len(territories),
        "customCode": custom_result.get("attributes", {}).get("customCode") if custom_result else None,
        "oneTimeBatchId": one_time_result["id"] if one_time_result else None,
        "oneTimeCodesTotal": len(one_time_codes),
        "oneTimeCodesOffset": args.offset,
        "oneTimeCodesExported": len(selected_codes),
        "csvPath": str(out_csv) if rows else None,
        "allCodesCsvPath": str(all_csv_path) if all_csv_path else None,
    }, indent=2))


def cmd_export_one_time(args):
    if args.offset < 0:
        raise RuntimeError("--offset must be >= 0")
    if args.export_limit < 0:
        raise RuntimeError("--export-limit must be >= 0")
    expiration_date = args.expiration_date or ""
    if not expiration_date:
        batch_info = asc_json(["iap", "offer-codes", "one-time-codes", "view", "--one-time-code-id", args.one_time_code_id])
        expiration_date = batch_info.get("data", {}).get("attributes", {}).get("expirationDate", "")
    raw_vals = asc_raw(["iap", "offer-codes", "one-time-codes", "values", "--one-time-code-id", args.one_time_code_id])
    codes = parse_one_time_values(raw_vals)
    selected = slice_codes(codes, args.offset, args.export_limit)
    rows = [
        {"type": "one_time", "code": c, "redeem_url": redeem_url(c), "quantity": "1", "expiration_date": expiration_date}
        for c in selected
    ]
    out_csv = pathlib.Path(args.out_csv) if args.out_csv else (ROOT / f"build/store-export/offer-codes-{args.one_time_code_id}.csv")
    write_private_csv(out_csv, ["type", "code", "redeem_url", "quantity", "expiration_date"], rows)
    print(json.dumps({
        "oneTimeBatchId": args.one_time_code_id,
        "total": len(codes),
        "offset": args.offset,
        "exported": len(selected),
        "expirationDate": expiration_date,
        "csvPath": str(out_csv),
    }, indent=2))


def main():
    parser = argparse.ArgumentParser(description="Manage Apple App Store Free Lifetime Offer Codes for SuperCapture.")
    sub = parser.add_subparsers(dest="cmd", required=True)

    sub.add_parser("status", help="List existing IAP and Subscription offer codes")

    p_create = sub.add_parser("create-lifetime-free", help="Create $0 FREE Lifetime Pro IAP offer codes")
    p_create.add_argument("--name", required=True, help="Offer code reference name in App Store Connect")
    p_create.add_argument("--eligibilities", default="NON_SPENDER,ACTIVE_SPENDER,CHURNED_SPENDER", help="Comma-separated customer eligibilities (e.g. NON_SPENDER,ACTIVE_SPENDER,CHURNED_SPENDER)")
    p_create.add_argument("--territories", default="ALL", help="ALL or comma-separated territory codes")
    p_create.add_argument("--custom-code", default=None, help="Optional reusable custom code (e.g. SUPERFREE2026)")
    p_create.add_argument("--custom-quantity", type=int, default=100, help="Max redemptions for custom code")
    p_create.add_argument("--one-time-quantity", type=int, default=0, help="Count of unique one-time use codes to generate (Apple valid values: 500..25000)")
    p_create.add_argument("--offset", type=int, default=0, help="Starting index into one-time codes for CSV export")
    p_create.add_argument("--export-limit", type=int, default=0, help="Optional limit on number of one-time codes written to CSV (full batch is also archived)")
    p_create.add_argument("--allow-additional-batch", action="store_true", help="Allow minting a new one-time batch even when an active batch already exists")
    p_create.add_argument("--expiration-date", default=None, help="Expiration date YYYY-MM-DD")
    p_create.add_argument("--environment", choices=["PRODUCTION", "SANDBOX"], default="PRODUCTION")
    p_create.add_argument("--out-csv", default=None, help="Private CSV export path (0600)")

    p_export = sub.add_parser("export-one-time", help="Export values for an existing one-time-use batch")
    p_export.add_argument("--one-time-code-id", required=True)
    p_export.add_argument("--offset", type=int, default=0, help="Starting index into one-time codes for CSV export")
    p_export.add_argument("--export-limit", type=int, default=0, help="Optional limit on number of codes written to CSV")
    p_export.add_argument("--expiration-date", default=None, help="Optional override expiration date YYYY-MM-DD")
    p_export.add_argument("--out-csv", default=None)

    args = parser.parse_args()
    if args.cmd == "status":
        cmd_status()
    elif args.cmd == "create-lifetime-free":
        cmd_create_lifetime_free(args)
    elif args.cmd == "export-one-time":
        cmd_export_one_time(args)


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:
        raise SystemExit(f"ERROR: {exc}")
