# Cron Artifact Checker

Checks that a scheduled job produced a fresh, large enough output file and sends the verdict as a heartbeat to a Healthchecks ping endpoint.

## Problem
Backups, cleanups and exports run from cron can exit 0 without producing anything, or silently stop running. Exit codes and log monitoring do not catch this, so the failure surfaces weeks later when something downstream breaks. Operators need a check on the result of the job and an alert when the check itself stops arriving.

## Prerequisites
- Python 3.12 and the `requests` package.
- `HEALTHCHECK_PING_URL`: ping URL of the Healthchecks check for this job (hosted or self-hosted). Required only with `--apply`. Treat it as a secret.
- No API key is needed, the ping URL is the only credential.
- Read access to the directory that holds the job output.
- In Healthchecks, set the check period and grace time to match the cron schedule. A missed run of this script then raises an alert.
- Run it from cron after the job, for example `30 2 * * * python /opt/jobs/cron_artifact_checker.py ... --apply`.

## Usage
```
# report only, nothing is sent
python cron_artifact_checker.py --artifact-glob '/var/backups/db-*.sql.gz' --max-age-minutes 1500 --min-bytes 1048576

# send the success or /fail ping
export HEALTHCHECK_PING_URL=<ping-url>
python cron_artifact_checker.py --artifact-glob '/var/backups/db-*.sql.gz' --max-age-minutes 1500 --min-bytes 1048576 --apply
```
- Exit code is 0 when the newest file is fresh and large enough, 1 otherwise.
- A healthy result posts to the ping URL, an unhealthy one posts to the ping URL with `/fail` appended. The message body holds the file path, age and size.
