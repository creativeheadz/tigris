# check_bitlocker.ps1 - OS volume BitLocker encryption posture
#
# Tigris: needs admin
#
# Checks:
#   win008w - OS volume unencrypted or BitLocker suspended on a portable (battery) device
#   win009i - OS volume unencrypted or BitLocker suspended on a desktop/server
#
# References:
#   Get-BitLockerVolume, Win32_Battery

$bl = $null
if ($null -ne $Script:Fixture) {
    if ($null -ne $Script:Fixture.PSObject.Properties['bitlocker']) {
        $bl = $Script:Fixture.bitlocker
    }
} else {
    $sysDrive = if ($env:SystemDrive) { $env:SystemDrive } else { 'C:' }
    $hasBattery = $false
    try {
        $bat = @(Get-CimInstance -ClassName Win32_Battery -ErrorAction SilentlyContinue)
        $hasBattery = ($bat.Count -gt 0)
    } catch {}
    $vol = $null
    try { $vol = Get-BitLockerVolume -MountPoint $sysDrive -ErrorAction SilentlyContinue } catch {}
    if ($vol) {
        $bl = [PSCustomObject]@{
            mount_point       = [string]$vol.MountPoint
            protection_status = [string]$vol.ProtectionStatus
            volume_status     = [string]$vol.VolumeStatus
            has_battery       = $hasBattery
        }
    }
}

if ($null -eq $bl) { return }

if ($bl.protection_status -ne 'On') {
    $why = "BitLocker protection on $($bl.mount_point) is $($bl.protection_status) (volume status: $($bl.volume_status))"
    if ($bl.has_battery) {
        message WARN win008w "Enable or resume BitLocker on $($bl.mount_point) ('Enable-BitLocker -MountPoint $($bl.mount_point) -TpmProtector' or 'Resume-BitLocker')." "${why}: a lost or stolen laptop exposes all data on disk."
    } else {
        message INFO win009i "Consider enabling BitLocker on $($bl.mount_point) to protect data at rest." "${why}."
    }
}
