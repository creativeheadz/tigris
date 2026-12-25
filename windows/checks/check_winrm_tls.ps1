# check_winrm_tls.ps1 - WinRM service security and Schannel legacy TLS/SSL protocols
#
# Checks:
#   win039f - WinRM allows unencrypted traffic (worse with Basic authentication on)
#   win040w - WinRM HTTP listener (5985) active without HTTPS (5986)
#   win041w - Legacy SSL 3.0, TLS 1.0 or TLS 1.1 explicitly enabled in Schannel
#
# References:
#   WSMan:\localhost\Service, WSMan:\localhost\Listener
#   HKLM:\SYSTEM\CurrentControlSet\Control\SecurityProviders\SCHANNEL\Protocols

$wt = $null
if ($null -ne $Script:Fixture) {
    if ($null -ne $Script:Fixture.PSObject.Properties['winrm_tls']) {
        $wt = $Script:Fixture.winrm_tls
    }
} else {
    $winrmRunning = $false
    $allowUnenc   = $false
    $basicAuth    = $false
    $hasHttp      = $false
    $hasHttps     = $false
    try {
        $svc = Get-Service -Name WinRM -ErrorAction SilentlyContinue
        if ($svc -and $svc.Status -eq 'Running') {
            $winrmRunning = $true
            $u = Get-Item -Path 'WSMan:\localhost\Service\AllowUnencrypted' -ErrorAction SilentlyContinue
            if ($u -and $u.Value -eq 'true') { $allowUnenc = $true }
            $b = Get-Item -Path 'WSMan:\localhost\Service\Auth\Basic' -ErrorAction SilentlyContinue
            if ($b -and $b.Value -eq 'true') { $basicAuth = $true }
            $listeners = @(Get-ChildItem -Path 'WSMan:\localhost\Listener' -ErrorAction SilentlyContinue)
            foreach ($l in $listeners) {
                $tp = (Get-Item -Path "$($l.PSPath)\Transport" -ErrorAction SilentlyContinue).Value
                if ($tp -eq 'HTTP')  { $hasHttp = $true }
                if ($tp -eq 'HTTPS') { $hasHttps = $true }
            }
        }
    } catch {}
    $legacyProtos = @()
    foreach ($proto in @('SSL 2.0', 'SSL 3.0', 'TLS 1.0', 'TLS 1.1')) {
        $p = "HKLM:\SYSTEM\CurrentControlSet\Control\SecurityProviders\SCHANNEL\Protocols\$proto\Server"
        if (Test-Path $p) {
            $props = Get-ItemProperty -Path $p -ErrorAction SilentlyContinue
            if ($props -and $null -ne $props.PSObject.Properties['Enabled'] -and [int]$props.Enabled -eq 1) {
                $legacyProtos += $proto
            }
        }
    }
    $wt = [PSCustomObject]@{
        winrm_running          = $winrmRunning
        winrm_allow_unencrypted = $allowUnenc
        winrm_basic_auth       = $basicAuth
        winrm_http_listener    = $hasHttp
        winrm_https_listener   = $hasHttps
        enabled_legacy_tls     = $legacyProtos
    }
}

if ($null -eq $wt) { return }

if ($wt.winrm_running) {
    # Basic authentication by itself is not the finding: WinRM refuses it
    # on a channel that is not encrypted unless AllowUnencrypted says
    # otherwise. Where it does, Basic makes it worse: the password itself
    # crosses in the clear.
    if ($wt.winrm_allow_unencrypted) {
        $basic = ''
        if ($wt.winrm_basic_auth) { $basic = ' Basic authentication is on as well, so passwords cross it as they are typed.' }
        message FAIL win039f "Disable unencrypted WinRM traffic ('winrm set winrm/config/service @{AllowUnencrypted=`"false`"}')." "WinRM service allows unencrypted traffic (AllowUnencrypted=true): management commands and credentials cross the network in clear.$basic"
    }
    if ($wt.winrm_http_listener -and (-not $wt.winrm_https_listener)) {
        message WARN win040w "Configure a WinRM HTTPS listener (TCP 5986) with a server certificate and remove the HTTP listener if not required." "WinRM has an active HTTP listener (TCP 5985) and no HTTPS listener."
    }
}

$legacy = @($wt.enabled_legacy_tls | Where-Object { $_ })
if ($legacy.Count -gt 0) {
    $plist = $legacy -join ', '
    message WARN win041w "Disable legacy Schannel protocols (Enabled=0, DisabledByDefault=1 under SCHANNEL\Protocols\<proto>\Server) and reboot." "Legacy Schannel TLS/SSL server protocols are explicitly enabled: $plist."
}
