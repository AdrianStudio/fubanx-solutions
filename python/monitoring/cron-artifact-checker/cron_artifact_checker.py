"""Verify that a cron job produced a fresh, non-trivial output file and report it to a Healthchecks ping endpoint.

Required environment variables (only with --apply):
    HEALTHCHECK_PING_URL  Ping URL of the Healthchecks check for this job.

Usage:
    python cron_artifact_checker.py --artifact-glob '/var/backups/db-*.sql.gz' --max-age-minutes 1500 --min-bytes 1048576
    python cron_artifact_checker.py --artifact-glob '/var/backups/db-*.sql.gz' --max-age-minutes 1500 --min-bytes 1048576 --apply
"""

import argparse
import glob
import os
import sys
import time
from pathlib import Path

import requests

PING_TIMEOUT_SECONDS = 10


def evaluate_artifact(artifact_glob: str, max_age_minutes: int, min_bytes: int) -> tuple[bool, str]:
    artifact_paths = [Path(match) for match in glob.glob(artifact_glob) if Path(match).is_file()]
    if not artifact_paths:
        return False, f"no file matches {artifact_glob}"

    newest_artifact = max(artifact_paths, key=lambda path: path.stat().st_mtime)
    artifact_stat = newest_artifact.stat()
    age_minutes = (time.time() - artifact_stat.st_mtime) / 60
    summary = f"{newest_artifact} age {age_minutes:.0f} min, size {artifact_stat.st_size} bytes"

    problems = []
    if age_minutes > max_age_minutes:
        problems.append(f"older than {max_age_minutes} min")
    if artifact_stat.st_size < min_bytes:
        problems.append(f"smaller than {min_bytes} bytes")
    if problems:
        return False, f"{summary}: {', '.join(problems)}"
    return True, summary


def send_ping(ping_url: str, artifact_healthy: bool, message: str) -> None:
    # Healthchecks treats the /fail suffix as an explicit failure signal and alerts immediately.
    target_url = ping_url if artifact_healthy else ping_url.rstrip("/") + "/fail"
    response = requests.post(target_url, data=message.encode("utf-8"), timeout=PING_TIMEOUT_SECONDS)
    response.raise_for_status()


def main() -> None:
    parser = argparse.ArgumentParser(description="Check the output of a scheduled job and send a heartbeat.")
    parser.add_argument("--artifact-glob", required=True, help="glob matching the files the job should produce")
    parser.add_argument("--max-age-minutes", required=True, type=int, help="maximum age of the newest matching file")
    parser.add_argument("--min-bytes", required=True, type=int, help="minimum size of the newest matching file")
    parser.add_argument("--apply", action="store_true", help="send the ping instead of only reporting")
    arguments = parser.parse_args()

    artifact_healthy, message = evaluate_artifact(
        arguments.artifact_glob, arguments.max_age_minutes, arguments.min_bytes
    )
    verdict = "OK" if artifact_healthy else "FAIL"
    print(f"{verdict}: {message}")

    if arguments.apply:
        send_ping(os.environ["HEALTHCHECK_PING_URL"], artifact_healthy, message)
        print("ping sent")
    else:
        print("report only, no ping sent (use --apply)")

    sys.exit(0 if artifact_healthy else 1)


if __name__ == "__main__":
    main()
