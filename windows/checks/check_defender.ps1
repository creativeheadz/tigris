# check_defender.ps1 - Microsoft Defender and endpoint antivirus posture
#
# Checks:
#   win001f - Defender real-time protection disabled (and no third-party AV active)
#   win002w - Defender Tamper Protection disabled
#   win003w - Defender signatures older than 7 days
#   win004i - Defender cloud-delivered protection (MAPS) disabled
#   win005w - No active antivirus product registered or Defender service stopped
#
# References:
#   Get-MpComputerStatus, Get-MpPreference, SecurityCenter2 AntiVirusProduct

$def = $null
if ($null -ne $Script:Fixture) {
    if ($null -ne $Script:Fixture.PSObject.Properties['defender']) {
        $def = $Script:Fixture.defender
    }
} else {
    $mp = $null
    try { $mp = Get-MpComputerStatus -ErrorAction SilentlyContinue } catch {}
    $pref = $null
    try { $pref = Get-MpPreference -ErrorAction SilentlyContinue } catch {}
    $avProducts = @()
    try {
        $avProducts = @(Get-CimInstance -Namespace root/SecurityCenter2 -ClassName AntiVirusProduct -ErrorAction SilentlyContinue |
            ForEach-Object { $_.displayName })
    } catch {}
    $svc = Get-Service -Name WinDefend -ErrorAction SilentlyContinue
    if ($mp) {
        $def = [PSCustomObject]@{
            service_running       = ($null -ne $svc -and $svc.Status -eq 'Running')
            realtime_enabled      = [bool]$mp.RealTimeProtectionEnabled
            tamper_protected      = [bool]$mp.IsTamperProtected
            signature_age_days    = [int]$mp.AntivirusSignatureAge
            maps_reporting        = if ($pref) { [int]$pref.MAPSReporting } else { 2 }
            third_party_av        = @($avProducts | Where-Object { $_ -and $_ -notmatch 'Windows Defender|Microsoft Defender' })
        }
    } else {
        $def = [PSCustomObject]@{
            service_running       = ($null -ne $svc -and $svc.Status -eq 'Running')
            realtime_enabled      = $false
            tamper_protected      = $false
            signature_age_days    = -1
            maps_reporting        = 0
            third_party_av        = @($avProducts | Where-Object { $_ -and $_ -notmatch 'Windows Defender|Microsoft Defender' })
        }
    }
}

if ($null -eq $def) { return }

$hasThirdParty = ($null -ne $def.third_party_av -and @($def.third_party_av).Count -gt 0)

if (-not $def.service_running) {
    if (-not $hasThirdParty) {
        message WARN win005w "Start the Microsoft Defender Antivirus service ('Start-Service WinDefend') or verify that a supported endpoint AV is active." "Microsoft Defender Antivirus service (WinDefend) is not running and no third-party antivirus product was detected."
    }
    return
}

if (-not $def.realtime_enabled -and -not $hasThirdParty) {
    message FAIL win001f "Enable real-time protection ('Set-MpPreference -DisableRealtimeMonitoring `$false') or check Group Policy / Intune." "Microsoft Defender real-time protection is disabled and no third-party antivirus product is active."
}

if (-not $def.tamper_protected) {
    message WARN win002w "Enable Tamper Protection in Windows Security (Virus & threat protection settings) or via Microsoft Intune." "Microsoft Defender Tamper Protection is disabled: local administrators or malware can turn off Defender."
}

if ($null -ne $def.signature_age_days -and [int]$def.signature_age_days -gt 7) {
    message WARN win003w "Update definitions ('Update-MpSignature') and verify Windows Update / WSUS connectivity." "Microsoft Defender antivirus signatures are $($def.signature_age_days) days old (threshold: 7 days)."
}

if ($null -ne $def.maps_reporting -and [int]$def.maps_reporting -eq 0) {
    message INFO win004i "Enable cloud-delivered protection ('Set-MpPreference -MAPSReporting Advanced') for faster zero-day blocking." "Microsoft Defender cloud-delivered protection (MAPS) is disabled."
}
