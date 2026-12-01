"""Report DNS Made Easy record drift against a baseline and recent crt.sh certificates.

Required environment variables:
    DNSME_API_KEY     DNS Made Easy API key.
    DNSME_SECRET_KEY  DNS Made Easy secret key.

Usage:
    python dns_drift_monitor.py [--baseline PATH] [--lookback-days N]
    python dns_drift_monitor.py --apply

Without --apply the script only reports. With --apply it writes the current
records to the baseline file. Exit code is 1 when drift is found.
"""

import argparse
import hashlib
import hmac
import json
import os
import sys
from datetime import datetime, timedelta, timezone
from email.utils import formatdate
from pathlib import Path

import requests

DNSME_API_BASE = "https://api.dnsmadeeasy.com/V2.0"
DNSME_DOMAINS_PATH = "/dns/managed/"
DNSME_RECORDS_PATH = "/dns/managed/{domain_id}/records"
CRT_SH_URL = "https://crt.sh/"
DNSME_TIMEOUT_SECONDS = 30
CRT_SH_TIMEOUT_SECONDS = 90


def dnsme_get(path: str) -> dict:
    request_date = formatdate(usegmt=True)
    # The API signs the request date header, not the request body or path.
    signature = hmac.new(
        os.environ["DNSME_SECRET_KEY"].encode(),
        request_date.encode(),
        hashlib.sha1,
    ).hexdigest()
    headers = {
        "x-dnsme-apiKey": os.environ["DNSME_API_KEY"],
        "x-dnsme-requestDate": request_date,
        "x-dnsme-hmac": signature,
        "Accept": "application/json",
    }
    response = requests.get(
        DNSME_API_BASE + path, headers=headers, timeout=DNSME_TIMEOUT_SECONDS
    )
    response.raise_for_status()
    return response.json()


def fetch_zone_records() -> dict[str, list[dict]]:
    zone_records = {}
    for domain in dnsme_get(DNSME_DOMAINS_PATH)["data"]:
        records = dnsme_get(DNSME_RECORDS_PATH.format(domain_id=domain["id"]))["data"]
        zone_records[domain["name"]] = sorted(
            (
                {"name": record["name"], "type": record["type"], "value": record["value"]}
                for record in records
            ),
            key=lambda record: (record["name"], record["type"], record["value"]),
        )
    return zone_records


def record_keys(records: list[dict]) -> set[tuple[str, str, str]]:
    return {(record["name"], record["type"], record["value"]) for record in records}


def fetch_recent_certificates(domain: str, lookback_days: int) -> list[dict]:
    response = requests.get(
        CRT_SH_URL,
        params={"q": f"%.{domain}", "output": "json"},
        timeout=CRT_SH_TIMEOUT_SECONDS,
    )
    response.raise_for_status()
    cutoff = datetime.now(timezone.utc) - timedelta(days=lookback_days)
    recent_by_id = {}
    for entry in response.json():
        logged_at = datetime.fromisoformat(entry["entry_timestamp"]).replace(
            tzinfo=timezone.utc
        )
        if logged_at >= cutoff:
            recent_by_id[entry["id"]] = entry
    return sorted(recent_by_id.values(), key=lambda entry: entry["entry_timestamp"])


def report_zone_drift(
    zone_records: dict[str, list[dict]], baseline: dict[str, list[dict]]
) -> int:
    drift_count = 0
    for domain, records in zone_records.items():
        if domain not in baseline:
            print(f"[NEW ZONE] {domain}: not present in baseline ({len(records)} records)")
            drift_count += 1
            continue
        current_keys = record_keys(records)
        baseline_keys = record_keys(baseline[domain])
        for name, record_type, value in sorted(current_keys - baseline_keys):
            print(f"[ADDED] {domain}: {record_type} {name} -> {value}")
            drift_count += 1
        for name, record_type, value in sorted(baseline_keys - current_keys):
            print(f"[REMOVED] {domain}: {record_type} {name} -> {value}")
            drift_count += 1
    for domain in sorted(set(baseline) - set(zone_records)):
        print(f"[MISSING ZONE] {domain}: in baseline but not returned by the API")
        drift_count += 1
    return drift_count


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--baseline", default="dns_baseline.json", type=Path)
    parser.add_argument("--lookback-days", default=7, type=int)
    parser.add_argument(
        "--apply",
        action="store_true",
        help="write the current records to the baseline file",
    )
    arguments = parser.parse_args()

    zone_records = fetch_zone_records()

    drift_count = 0
    if arguments.baseline.exists():
        baseline = json.loads(arguments.baseline.read_text(encoding="utf-8"))
        drift_count = report_zone_drift(zone_records, baseline)
        if drift_count == 0:
            print("No record drift against baseline.")
    else:
        print(f"No baseline at {arguments.baseline}; drift check skipped.")

    for domain in zone_records:
        certificates = fetch_recent_certificates(domain, arguments.lookback_days)
        print(
            f"{domain}: {len(certificates)} certificate(s) logged in the last "
            f"{arguments.lookback_days} day(s)"
        )
        for certificate in certificates:
            names = certificate["name_value"].replace("\n", ", ")
            print(
                f"  crt.sh id {certificate['id']} logged {certificate['entry_timestamp']} "
                f"issuer {certificate['issuer_name']} names {names}"
            )

    if arguments.apply:
        arguments.baseline.write_text(
            json.dumps(zone_records, indent=2, sort_keys=True), encoding="utf-8"
        )
        print(f"Baseline written to {arguments.baseline}")
    else:
        print("Report only. Re-run with --apply to write the current records as baseline.")

    return 1 if drift_count else 0


if __name__ == "__main__":
    sys.exit(main())
