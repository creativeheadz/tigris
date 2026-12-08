# check_updates.ps1 - Windows Update service, patch currency, and pending reboot
#
# Checks:
#   win020w - Pending reboot to apply installed updates
#   win021w - No hotfix installed in more than 90 days
#   win022w - Windows Update service (wuauserv) is disabled
#
# References:
#   Get-HotFix, Get-Service wuauserv, WindowsUpdate\Auto Update\RebootRequired

$upd = $null
if ($null -ne $Script:Fixture) {
    if ($null -ne $Script:Fixture.PSObject.Properties['updates']) {
        $upd = $Script:Fixture.updates
    }
} else {
    $rebootPending = (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') -or
                     (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending')
    $lastDays = -1
    try {
        $latest = Get-HotFix -ErrorAction SilentlyContinue |
            Where-Object { $null -ne $_.InstalledOn } |
            Sort-Object InstalledOn -Descending |
            Select-Object -First 1
        if ($latest) {
            $lastDays = [int]((Get-Date) - $latest.InstalledOn).TotalDays
        }
    } catch {}
    $wuaStart = ''
    try {
        $s = Get-CimInstance -ClassName Win32_Service -Filter "Name='wuauserv'" -ErrorAction SilentlyContinue
        if ($s) { $wuaStart = [string]$s.StartMode }
    } catch {}
    $upd = [PSCustomObject]@{
        reboot_pending     = $rebootPending
        last_hotfix_days   = $lastDays
        wuauserv_startmode = $wuaStart
    }
}

if ($null -eq $upd) { return }

if ($upd.reboot_pending) {
    message WARN win020w "Reboot this host to complete installation of pending Windows updates." "A reboot is pending to put installed Windows updates into effect."
}

if ($null -ne $upd.last_hotfix_days -and [int]$upd.last_hotfix_days -gt 90) {
    message WARN win021w "Run Windows Update or check WSUS/Intune patch compliance." "No Windows hotfix has been installed in $($upd.last_hotfix_days) days (threshold: 90 days)."
}

if ($upd.wuauserv_startmode -eq 'Disabled') {
    message WARN win022w "Set the Windows Update service (wuauserv) startup type to Manual or Automatic." "The Windows Update service (wuauserv) is disabled: security patches will not be installed."
}
