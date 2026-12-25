# check_audit.ps1 - Windows Advanced Audit Policy and Security Event Log sizing
#
# Tigris: needs admin
#
# Checks:
#   win027w - Critical audit subcategories set to No Auditing
#   win028w - Security event log max size below 64 MB
#
# References:
#   auditpol /get /category:*, Get-WinEvent -ListLog Security

# Get-TigrisAuditGaps CSV: which of the five subcategories that matter
# are set to No Auditing, from the rows of "auditpol /get /category:* /r":
#   Machine Name,Policy Target,Subcategory,Subcategory GUID,Inclusion Setting,Exclusion Setting
# A subcategory is known by its GUID, which is the same in every language
# (its name is not). The setting is the fifth field and the row goes on
# after it: until the field pass of 25 December 2026 the check looked for
# "No Auditing" at the end of the line, where auditpol puts a comma and
# an empty sixth field, so no real host could ever raise win027w.
function Get-TigrisAuditGaps {
    param([string[]]$Csv)
    $want = [ordered]@{
        '{0CCE9215-69AE-11D9-BED3-505054503030}' = 'Logon'
        '{0CCE9217-69AE-11D9-BED3-505054503030}' = 'Account Lockout'
        '{0CCE9235-69AE-11D9-BED3-505054503030}' = 'User Account Management'
        '{0CCE922F-69AE-11D9-BED3-505054503030}' = 'Audit Policy Change'
        '{0CCE922B-69AE-11D9-BED3-505054503030}' = 'Process Creation'
    }
    $off = @{}
    foreach ($row in $Csv) {
        $c = @("$row" -split ',')
        if ($c.Count -lt 5) { continue }
        $guid = $c[3].Trim().ToUpperInvariant()
        if ($want.Contains($guid) -and $c[4].Trim() -eq 'No Auditing') { $off[$guid] = $true }
    }
    # (in auditpol's order of the five, each once; nothing at all when
    # none is off, which the caller's @() makes an empty list)
    foreach ($g in $want.Keys) { if ($off.ContainsKey($g)) { $want[$g] } }
}

$aud = $null
if ($null -ne $Script:Fixture) {
    if ($null -ne $Script:Fixture.PSObject.Properties['audit']) {
        $aud = $Script:Fixture.audit
    }
} else {
    $polLines = @()
    try { $polLines = @(& auditpol.exe /get /category:* /r 2>$null) } catch {}
    $secMaxMb = -1
    try {
        $log = Get-WinEvent -ListLog Security -ErrorAction SilentlyContinue
        if ($log) { $secMaxMb = [int]([Math]::Floor($log.MaximumSizeInBytes / 1MB)) }
    } catch {}
    $aud = [PSCustomObject]@{
        auditpol_csv           = $polLines
        security_log_max_mb    = $secMaxMb
    }
}

if ($null -eq $aud) { return }

# from auditpol's own rows where there are any (a live host, or a fixture
# that carries them as a host printed them), else the list a fixture gives
if ($null -ne $aud.PSObject.Properties['auditpol_csv'] -and @($aud.auditpol_csv).Count -gt 0) {
    $disabled = @(Get-TigrisAuditGaps -Csv @($aud.auditpol_csv))
} elseif ($null -ne $aud.PSObject.Properties['disabled_subcategories']) {
    $disabled = @($aud.disabled_subcategories | Where-Object { $_ })
} else {
    $disabled = @()
}
if ($disabled.Count -gt 0) {
    $list = $disabled -join ', '
    message WARN win027w "Enable Success/Failure auditing for critical subcategories via Advanced Audit Policy Configuration or 'auditpol /set'." "Critical Windows audit subcategories are set to No Auditing: $list."
}

if ($null -ne $aud.security_log_max_mb -and [int]$aud.security_log_max_mb -ge 0 -and [int]$aud.security_log_max_mb -lt 64) {
    message WARN win028w "Increase the Security event log maximum size to at least 196608 KB (192 MB) via Group Policy or 'wevtutil sl Security /ms:201326592'." "Security event log maximum size is only $($aud.security_log_max_mb) MB (recommended >= 64 MB): forensic evidence rolls over quickly."
}
