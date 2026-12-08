# check_credentials.ps1 - LSASS protection, WDigest, NTLM level, and LAPS
#
# Checks:
#   win035w - WDigest UseLogonCredential enabled (cleartext passwords in LSASS)
#   win036w - LSASS Protected Process Light (RunAsPPL) not enabled
#   win037w - NTLMv1 or LM authentication still allowed (LmCompatibilityLevel < 5)
#   win038i - Windows LAPS not configured on a domain-joined host
#
# References:
#   HKLM:\SYSTEM\CurrentControlSet\Control\SecurityProviders\WDigest
#   HKLM:\SYSTEM\CurrentControlSet\Control\Lsa
#   HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\LAPS

$cred = $null
if ($null -ne $Script:Fixture) {
    if ($null -ne $Script:Fixture.PSObject.Properties['credentials']) {
        $cred = $Script:Fixture.credentials
    }
} else {
    $wdigest = 0
    try {
        $w = Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\SecurityProviders\WDigest' -ErrorAction SilentlyContinue
        if ($w -and $null -ne $w.PSObject.Properties['UseLogonCredential']) { $wdigest = [int]$w.UseLogonCredential }
    } catch {}
    $runAsPpl = 0
    $lmLevel  = -1
    try {
        $lsa = Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa' -ErrorAction SilentlyContinue
        if ($lsa) {
            if ($null -ne $lsa.PSObject.Properties['RunAsPPL']) { $runAsPpl = [int]$lsa.RunAsPPL }
            if ($null -ne $lsa.PSObject.Properties['LmCompatibilityLevel']) { $lmLevel = [int]$lsa.LmCompatibilityLevel }
        }
    } catch {}
    $partOfDomain = $false
    try {
        $cs = Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction SilentlyContinue
        if ($cs) { $partOfDomain = [bool]$cs.PartOfDomain }
    } catch {}
    $lapsConfigured = $false
    try {
        $laps1 = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\LAPS' -ErrorAction SilentlyContinue
        $laps2 = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft Services\AdmPwd' -ErrorAction SilentlyContinue
        if (($laps1 -and $null -ne $laps1.PSObject.Properties['BackupDirectory'] -and [int]$laps1.BackupDirectory -gt 0) -or
            ($laps2 -and $null -ne $laps2.PSObject.Properties['AdmPwdEnabled'] -and [int]$laps2.AdmPwdEnabled -eq 1)) {
            $lapsConfigured = $true
        }
    } catch {}
    $cred = [PSCustomObject]@{
        wdigest_use_logon_credential = $wdigest
        lsa_run_as_ppl               = $runAsPpl
        lm_compatibility_level       = $lmLevel
        part_of_domain               = $partOfDomain
        laps_configured              = $lapsConfigured
    }
}

if ($null -eq $cred) { return }

if ([int]$cred.wdigest_use_logon_credential -eq 1) {
    message WARN win035w "Set UseLogonCredential=0 under HKLM:\SYSTEM\CurrentControlSet\Control\SecurityProviders\WDigest." "WDigest authentication caches cleartext passwords in LSASS memory (UseLogonCredential=1)."
}

if ([int]$cred.lsa_run_as_ppl -lt 1) {
    message WARN win036w "Enable LSA Protection by setting RunAsPPL=1 under HKLM:\SYSTEM\CurrentControlSet\Control\Lsa (or via Group Policy / Windows Security)." "LSASS is not configured to run as a Protected Process Light (RunAsPPL not enabled): credential dumping tools can read LSASS memory more easily."
}

if ($null -ne $cred.lm_compatibility_level -and [int]$cred.lm_compatibility_level -ge 0 -and [int]$cred.lm_compatibility_level -lt 5) {
    message WARN win037w "Set LmCompatibilityLevel=5 (Send NTLMv2 response only; refuse LM & NTLM) under HKLM:\SYSTEM\CurrentControlSet\Control\Lsa." "LM or NTLMv1 authentication is permitted (LmCompatibilityLevel=$($cred.lm_compatibility_level), recommended 5)."
}

if ($cred.part_of_domain -and (-not $cred.laps_configured)) {
    message INFO win038i "Deploy Windows LAPS via Group Policy or Microsoft Intune so each host has a unique, rotated local administrator password." "Host is domain-joined, but Windows LAPS is not configured."
}
