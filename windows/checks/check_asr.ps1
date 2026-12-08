# check_asr.ps1 - Defender Attack Surface Reduction (ASR) and Network Protection
#
# Checks:
#   win032w - No Defender ASR rules configured (or all disabled)
#   win033i - ASR rules configured in Audit mode only (none in Block mode)
#   win034w - Defender Network Protection disabled (EnableNetworkProtection = 0)
#
# References:
#   Get-MpPreference (AttackSurfaceReductionRules_Actions, EnableNetworkProtection)

$asr = $null
if ($null -ne $Script:Fixture) {
    if ($null -ne $Script:Fixture.PSObject.Properties['asr']) {
        $asr = $Script:Fixture.asr
    }
} else {
    $pref = $null
    try { $pref = Get-MpPreference -ErrorAction SilentlyContinue } catch {}
    if ($pref) {
        $actions = @()
        if ($null -ne $pref.AttackSurfaceReductionRules_Actions) {
            $actions = @($pref.AttackSurfaceReductionRules_Actions | ForEach-Object { [int]$_ })
        }
        $asr = [PSCustomObject]@{
            rule_actions       = $actions
            network_protection = if ($null -ne $pref.EnableNetworkProtection) { [int]$pref.EnableNetworkProtection } else { 0 }
        }
    }
}

if ($null -eq $asr) { return }

$actions = @($asr.rule_actions | ForEach-Object { [int]$_ })
$blockCount = @($actions | Where-Object { $_ -eq 1 }).Count
$auditCount = @($actions | Where-Object { $_ -eq 2 -or $_ -eq 6 }).Count

if ($blockCount -eq 0 -and $auditCount -eq 0) {
    message WARN win032w "Enable Defender Attack Surface Reduction (ASR) rules via Group Policy, Intune, or 'Add-MpPreference -AttackSurfaceReductionRules_Ids ... -AttackSurfaceReductionRules_Actions Enabled'." "No Microsoft Defender Attack Surface Reduction (ASR) rules are enabled."
} elseif ($blockCount -eq 0 -and $auditCount -gt 0) {
    message INFO win033i "Review ASR audit events and move validated rules from Audit (2) to Block (1)." "Microsoft Defender ASR has $auditCount rule(s) in Audit/Warn mode only and none enforcing Block."
}

if ($null -ne $asr.network_protection -and [int]$asr.network_protection -eq 0) {
    message WARN win034w "Enable Defender Network Protection ('Set-MpPreference -EnableNetworkProtection Enabled') to block connections to malicious domains and IPs." "Microsoft Defender Network Protection is disabled (EnableNetworkProtection=0)."
}
