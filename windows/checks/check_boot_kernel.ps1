# check_boot_kernel.ps1 - Secure Boot, VBS/Credential Guard, and PowerShell hardening
#
# Checks:
#   win023w - UEFI Secure Boot disabled
#   win024i - Virtualization-Based Security (VBS) / Credential Guard not running
#   win025w - PowerShell v2 engine still enabled (bypasses AMSI and script block logging)
#   win026i - PowerShell Script Block Logging disabled
#
# References:
#   Confirm-SecureBootUEFI, Win32_DeviceGuard, PowerShell ScriptBlockLogging

$bk = $null
if ($null -ne $Script:Fixture) {
    if ($null -ne $Script:Fixture.PSObject.Properties['boot_kernel']) {
        $bk = $Script:Fixture.boot_kernel
    }
} else {
    $sbState = 'unknown'
    try {
        $sb = Confirm-SecureBootUEFI -ErrorAction Stop
        $sbState = if ($sb) { 'on' } else { 'off' }
    } catch {}
    $vbsRunning = $false
    try {
        $dg = Get-CimInstance -Namespace root/Microsoft/Windows/DeviceGuard -ClassName Win32_DeviceGuard -ErrorAction SilentlyContinue
        if ($dg -and [int]$dg.VirtualizationBasedSecurityStatus -eq 2) { $vbsRunning = $true }
    } catch {}
    $ps2Enabled = $false
    try {
        $f = Get-WindowsOptionalFeature -Online -FeatureName MicrosoftWindowsPowerShellV2 -ErrorAction SilentlyContinue
        if ($f -and $f.State -eq 'Enabled') { $ps2Enabled = $true }
    } catch {}
    $sbLogging = $false
    try {
        $sbl = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\PowerShell\ScriptBlockLogging' -ErrorAction SilentlyContinue
        if ($sbl -and [int]$sbl.EnableScriptBlockLogging -eq 1) { $sbLogging = $true }
    } catch {}
    $bk = [PSCustomObject]@{
        secure_boot         = $sbState
        vbs_running         = $vbsRunning
        powershell_v2       = $ps2Enabled
        scriptblock_logging = $sbLogging
    }
}

if ($null -eq $bk) { return }

if ($bk.secure_boot -eq 'off') {
    message WARN win023w "Enable UEFI Secure Boot in system firmware settings." "UEFI Secure Boot is disabled: unsigned bootloaders or kernel drivers can load before Windows starts."
}

if (-not $bk.vbs_running) {
    message INFO win024i "Enable Virtualization-Based Security (VBS) and Credential Guard via Group Policy or Windows Security (Core Isolation)." "Virtualization-Based Security (VBS) is not running on this host."
}

if ($bk.powershell_v2) {
    message WARN win025w "Disable PowerShell v2 ('Disable-WindowsOptionalFeature -Online -FeatureName MicrosoftWindowsPowerShellV2Root')." "PowerShell v2 engine is enabled: attackers can invoke 'powershell -version 2' to bypass AMSI and Script Block Logging."
}

if (-not $bk.scriptblock_logging) {
    message INFO win026i "Enable PowerShell Script Block Logging (EnableScriptBlockLogging=1 under HKLM:\SOFTWARE\Policies\Microsoft\Windows\PowerShell\ScriptBlockLogging)." "PowerShell Script Block Logging is not enabled: obfuscated or in-memory scripts are not recorded in the PowerShell Operational log."
}
