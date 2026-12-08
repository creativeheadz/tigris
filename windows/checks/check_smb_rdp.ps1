# check_smb_rdp.ps1 - SMBv1, SMB signing, and Remote Desktop (RDP / NLA) posture
#
# Checks:
#   win016f - SMBv1 protocol enabled
#   win017w - SMB server signing not required
#   win018f - RDP enabled without Network Level Authentication (NLA)
#   win019i - Remote Desktop (RDP) is enabled
#
# References:
#   Get-SmbServerConfiguration, HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server

$net = $null
if ($null -ne $Script:Fixture) {
    if ($null -ne $Script:Fixture.PSObject.Properties['smb_rdp']) {
        $net = $Script:Fixture.smb_rdp
    }
} else {
    $smb1 = $false
    $smbSignReq = $true
    try {
        $smb = Get-SmbServerConfiguration -ErrorAction SilentlyContinue
        if ($smb) {
            $smb1 = [bool]$smb.EnableSMB1Protocol
            $smbSignReq = [bool]$smb.RequireSecuritySignature
        }
    } catch {}
    $rdpEnabled = $false
    $rdpNla = $true
    try {
        $ts = Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' -ErrorAction SilentlyContinue
        if ($ts -and [int]$ts.fDenyTSConnections -eq 0) { $rdpEnabled = $true }
        $rdpKey = Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp' -ErrorAction SilentlyContinue
        if ($rdpKey -and [int]$rdpKey.UserAuthentication -eq 0) { $rdpNla = $false }
    } catch {}
    $net = [PSCustomObject]@{
        smb1_enabled         = $smb1
        smb_signing_required = $smbSignReq
        rdp_enabled          = $rdpEnabled
        rdp_nla_required     = $rdpNla
    }
}

if ($null -eq $net) { return }

if ($net.smb1_enabled) {
    message FAIL win016f "Disable SMBv1 ('Set-SmbServerConfiguration -EnableSMB1Protocol `$false -Force' and remove the FS-SMB1 feature)." "SMBv1 protocol is enabled: SMBv1 is deprecated and exposed to wormable exploits and relay attacks."
}

if (-not $net.smb_signing_required) {
    message WARN win017w "Require SMB server signing ('Set-SmbServerConfiguration -RequireSecuritySignature `$true -Force')." "SMB server signing is not required: SMB sessions are vulnerable to NTLM relay and tampering."
}

if ($net.rdp_enabled) {
    if (-not $net.rdp_nla_required) {
        message FAIL win018f "Require Network Level Authentication (set UserAuthentication=1 under HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp)." "Remote Desktop (RDP) is enabled without Network Level Authentication (NLA): pre-authentication RDP attack surface is exposed."
    }
    message INFO win019i "Ensure RDP (TCP 3389) is restricted to management networks or VPN and protected by MFA." "Remote Desktop (RDP) is enabled on this host."
}
