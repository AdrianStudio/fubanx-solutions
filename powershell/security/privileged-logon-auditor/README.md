# Privileged Logon Auditor

A PowerShell 7 script that flags Domain Admin and Administrators accounts authenticating from many distinct client IPs, which indicates shared credentials.

## Problem

When technicians share one Domain Admin password, nothing in the directory shows it. The account simply authenticates from many machines. Security teams and auditors cannot tell personal use from shared use, and a permission change on sensitive data cannot be traced to a person.

## Prerequisites

- PowerShell 7.0 or later on a domain-joined Windows host.
- ActiveDirectory module (RSAT).
- No environment variables are read. The script uses the current user's Kerberos identity and the account name in `$env:USERNAME` only to avoid disabling itself.
- Read access to the domain's Domain Admins and built-in Administrators membership (any authenticated domain user).
- Membership in Event Log Readers on each domain controller listed in `-DomainController`.
- Audit policy "Audit Kerberos Authentication Service" set to Success on the domain controllers, so event 4768 is recorded.
- For `-Apply` only: rights to disable the flagged user accounts.

## Usage

```powershell
# Report only: writes the CSV and changes nothing
./privileged-logon-auditor.ps1 -DomainController <dc-name-1>,<dc-name-2> -LookbackDays 30 -ClientIpThreshold 5 -ReportPath ./privileged-logons.csv

# Disable flagged accounts (add -WhatIf to preview)
./privileged-logon-auditor.ps1 -DomainController <dc-name-1>,<dc-name-2> -LookbackDays 30 -ClientIpThreshold 5 -ReportPath ./privileged-logons.csv -Apply
```

- Pass every writable domain controller, otherwise logons served by the others are missed.
- DHCP churn can inflate the IP count for a single machine. Pick a threshold from the baseline in the first report.
- Disabled accounts are never deleted. The built-in Administrator (RID 500) and the operator's own account are skipped.
- The script does not deploy LAPS or Windows LAPS. Use it to find which accounts to replace with per-user, least-privilege administration.
