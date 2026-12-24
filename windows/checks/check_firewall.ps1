# check_firewall.ps1 - Windows Defender Firewall profiles and default inbound policy
#
# Checks:
#   win006f - Windows Firewall disabled on Domain, Private, or Public profile
#   win007w - Default inbound action set to Allow on an active firewall profile
#
# References:
#   Get-NetFirewallProfile (NetSecurity)

$profiles = @()
if ($null -ne $Script:Fixture) {
    if ($null -ne $Script:Fixture.PSObject.Properties['firewall']) {
        $profiles = @($Script:Fixture.firewall)
    }
} else {
    try {
        # the active store: what is in force, Group Policy included. The
        # default (the local store) says nothing of a profile a domain
        # policy switched off, or on.
        $profiles = @(Get-NetFirewallProfile -PolicyStore ActiveStore -ErrorAction SilentlyContinue | ForEach-Object {
            [PSCustomObject]@{
                name           = [string]$_.Name
                enabled        = [bool]$_.Enabled
                default_inbound = [string]$_.DefaultInboundAction
            }
        })
    } catch {}
}

foreach ($p in $profiles) {
    if (-not $p.enabled) {
        message FAIL win006f "Enable the $($p.name) profile ('Set-NetFirewallProfile -Profile $($p.name) -Enabled True')." "Windows Defender Firewall is disabled on the $($p.name) profile: all inbound connections are permitted."
    } elseif ($p.default_inbound -eq 'Allow') {
        message WARN win007w "Set default inbound to Block ('Set-NetFirewallProfile -Profile $($p.name) -DefaultInboundAction Block')." "Windows Defender Firewall $($p.name) profile allows unsolicited inbound traffic by default."
    }
}
