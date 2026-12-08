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

$aud = $null
if ($null -ne $Script:Fixture) {
    if ($null -ne $Script:Fixture.PSObject.Properties['audit']) {
        $aud = $Script:Fixture.audit
    }
} else {
    $missingSubs = @()
    $wanted = @('Logon', 'Account Lockout', 'User Account Management', 'Audit Policy Change', 'Process Creation')
    try {
        $polLines = & auditpol.exe /get /category:* /r 2>$null
        foreach ($w in $wanted) {
            $match = $polLines | Where-Object { $_ -match ",$w," } | Select-Object -First 1
            if ($match -and $match -match ',No Auditing\s*$') {
                $missingSubs += $w
            }
        }
    } catch {}
    $secMaxMb = -1
    try {
        $log = Get-WinEvent -ListLog Security -ErrorAction SilentlyContinue
        if ($log) { $secMaxMb = [int]([Math]::Floor($log.MaximumSizeInBytes / 1MB)) }
    } catch {}
    $aud = [PSCustomObject]@{
        disabled_subcategories = $missingSubs
        security_log_max_mb    = $secMaxMb
    }
}

if ($null -eq $aud) { return }

$disabled = @($aud.disabled_subcategories | Where-Object { $_ })
if ($disabled.Count -gt 0) {
    $list = $disabled -join ', '
    message WARN win027w "Enable Success/Failure auditing for critical subcategories via Advanced Audit Policy Configuration or 'auditpol /set'." "Critical Windows audit subcategories are set to No Auditing: $list."
}

if ($null -ne $aud.security_log_max_mb -and [int]$aud.security_log_max_mb -ge 0 -and [int]$aud.security_log_max_mb -lt 64) {
    message WARN win028w "Increase the Security event log maximum size to at least 196608 KB (192 MB) via Group Policy or 'wevtutil sl Security /ms:201326592'." "Security event log maximum size is only $($aud.security_log_max_mb) MB (recommended >= 64 MB): forensic evidence rolls over quickly."
}
