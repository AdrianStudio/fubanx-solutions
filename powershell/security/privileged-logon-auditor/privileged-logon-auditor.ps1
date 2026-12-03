<#
.SYNOPSIS
Flags privileged Active Directory accounts that authenticate from many distinct client IPs, a sign of shared credentials.

.DESCRIPTION
Enumerates enabled and disabled user members of Domain Admins and the built-in Administrators group, reads Kerberos TGT
requests (event 4768) from the Security log of each given domain controller, and counts distinct client IP addresses
per privileged account over the lookback window. Accounts at or above the threshold are flagged.

The default run is read-only. With -Apply, flagged accounts are disabled (never deleted). The built-in Administrator
(RID 500) and the account running the script are skipped. -WhatIf and -Confirm are supported.

Requires the ActiveDirectory module, membership in Event Log Readers on each domain controller, and the
"Audit Kerberos Authentication Service" success policy enabled on the domain controllers. -Apply additionally needs
rights to disable the flagged accounts.

.PARAMETER DomainController
One or more domain controller names whose Security log is read. Pass every writable DC, otherwise logons are missed.

.PARAMETER LookbackDays
Number of days of Security log history to analyse.

.PARAMETER ClientIpThreshold
Number of distinct client IPs at which an account is flagged.

.PARAMETER ReportPath
Path of the CSV report.

.PARAMETER Apply
Disable the flagged accounts. Without this switch nothing is changed.

.EXAMPLE
./privileged-logon-auditor.ps1 -DomainController <dc-name> -LookbackDays 30 -ClientIpThreshold 5 -ReportPath ./privileged-logons.csv

.EXAMPLE
./privileged-logon-auditor.ps1 -DomainController <dc-name> -LookbackDays 30 -ClientIpThreshold 5 -ReportPath ./privileged-logons.csv -Apply
#>
#Requires -Version 7.0
#Requires -Modules ActiveDirectory

[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)]
    [string[]]$DomainController,

    [Parameter(Mandatory)]
    [ValidateRange(1, 90)]
    [int]$LookbackDays,

    [Parameter(Mandatory)]
    [ValidateRange(2, 500)]
    [int]$ClientIpThreshold,

    [Parameter(Mandatory)]
    [string]$ReportPath,

    [switch]$Apply
)

$ErrorActionPreference = 'Stop'

$domainSid = (Get-ADDomain).DomainSID.Value
$privilegedGroupSids = @("$domainSid-512", 'S-1-5-32-544')

$privilegedAccounts = foreach ($groupSid in $privilegedGroupSids) {
    Get-ADGroupMember -Identity $groupSid -Recursive |
        Where-Object { $_.objectClass -eq 'user' } |
        ForEach-Object { Get-ADUser -Identity $_.SID -Properties PasswordLastSet }
}
$privilegedAccounts = $privilegedAccounts |
    Group-Object { $_.SID.Value } |
    ForEach-Object { $_.Group[0] }

$privilegedNames = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
foreach ($account in $privilegedAccounts) {
    [void]$privilegedNames.Add($account.SamAccountName)
}

$lookbackMilliseconds = [int64]$LookbackDays * 24 * 60 * 60 * 1000
$ticketRequestFilter = "*[System[EventID=4768 and TimeCreated[timediff(@SystemTime) <= $lookbackMilliseconds]]]"

$privilegedTicketRequests = foreach ($controller in $DomainController) {
    Get-WinEvent -ComputerName $controller -LogName Security -FilterXPath $ticketRequestFilter |
        ForEach-Object {
            $eventFields = ([xml]$_.ToXml()).Event.EventData.Data
            $requestedAccount = ($eventFields | Where-Object { $_.Name -eq 'TargetUserName' }).'#text'
            if ($privilegedNames.Contains($requestedAccount)) {
                $clientAddress = ($eventFields | Where-Object { $_.Name -eq 'IpAddress' }).'#text'
                [pscustomobject]@{
                    SamAccountName = $requestedAccount
                    ClientIp       = $clientAddress -replace '^::ffff:', ''
                    TimeCreated    = $_.TimeCreated
                }
            }
        }
}

$requestsByAccount = $privilegedTicketRequests | Group-Object SamAccountName -AsHashTable

$report = foreach ($account in $privilegedAccounts) {
    $accountRequests = @()
    if ($requestsByAccount -and $requestsByAccount.ContainsKey($account.SamAccountName)) {
        $accountRequests = @($requestsByAccount[$account.SamAccountName])
    }
    $distinctClientIps = @($accountRequests.ClientIp | Sort-Object -Unique)
    $orderedTimes = @($accountRequests.TimeCreated | Sort-Object)

    [pscustomobject]@{
        SamAccountName   = $account.SamAccountName
        Sid              = $account.SID.Value
        Enabled          = $account.Enabled
        PasswordLastSet  = $account.PasswordLastSet
        TicketRequests   = $accountRequests.Count
        DistinctClientIps = $distinctClientIps.Count
        FirstSeen        = if ($orderedTimes.Count -gt 0) { $orderedTimes[0] } else { $null }
        LastSeen         = if ($orderedTimes.Count -gt 0) { $orderedTimes[-1] } else { $null }
        Flagged          = $distinctClientIps.Count -ge $ClientIpThreshold
    }
}

$report | Export-Csv -Path $ReportPath -NoTypeInformation
$report | Sort-Object DistinctClientIps -Descending | Format-Table -AutoSize

$flaggedAccounts = @($report | Where-Object { $_.Flagged -and $_.Enabled })
Write-Host "$($flaggedAccounts.Count) enabled privileged account(s) at or above $ClientIpThreshold distinct client IPs."

if (-not $Apply) {
    Write-Host 'Report-only run. Pass -Apply to disable the flagged accounts.'
    return
}

foreach ($flaggedAccount in $flaggedAccounts) {
    if ($flaggedAccount.Sid -like '*-500') {
        Write-Warning "Skipping built-in Administrator $($flaggedAccount.SamAccountName): rotate its password and restrict its use instead."
        continue
    }
    if ($flaggedAccount.SamAccountName -eq $env:USERNAME) {
        Write-Warning "Skipping $($flaggedAccount.SamAccountName): it is the account running this script."
        continue
    }
    if ($PSCmdlet.ShouldProcess($flaggedAccount.SamAccountName, 'Disable privileged account')) {
        Disable-ADAccount -Identity $flaggedAccount.Sid
    }
}
