# DNS Drift Monitor

Compares DNS Made Easy zone records against a saved baseline and lists recent crt.sh certificates for each zone.

## Problem
After DNS Made Easy forced a password and API key reset with a possible breach, MSPs could not tell whether records were changed in the meantime. A single added TXT or CNAME record is enough to pass domain validation for a certificate. Today the check is manual: export zones, compare by hand, search crt.sh per domain.

## Prerequisites
- Python 3.12 and `requests`.
- `DNSME_API_KEY`: DNS Made Easy API key, generated after the password reset.
- `DNSME_SECRET_KEY`: the secret key paired with that API key.
- The key pair needs read access to managed domains and their records. The script never modifies DNS.
- Outbound HTTPS to the DNS Made Easy API and crt.sh.
- A baseline file from a known good export. The first `--apply` run creates it from the current records, so review the zones before running it.

## Usage
```
export DNSME_API_KEY=<api-key>
export DNSME_SECRET_KEY=<secret-key>

# Report only: drift against the baseline and certificates from the last 7 days
python dns_drift_monitor.py --baseline dns_baseline.json --lookback-days 7

# Write the current records as the new baseline
python dns_drift_monitor.py --baseline dns_baseline.json --apply
```
- Exit code is 1 when record drift is found, so it can run from a scheduler.
- Certificates are listed for manual review. The script cannot tell which ones are legitimate.
- `--apply` accepts the current records as the baseline, including any drift in this run.

## Unverified
- DNS Made Easy paths `/dns/managed/` and `/dns/managed/{id}/records`, and the response fields `data`, `id`, `name`, `type`, `value`.
- The domain list is assumed to come back in one response, without pagination.
- The request signing scheme (HMAC-SHA1 of the request date in `x-dnsme-hmac`).
- crt.sh JSON fields `id`, `entry_timestamp`, `issuer_name`, `name_value`.
