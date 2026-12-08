# check_uac.ps1 - User Account Control (UAC) policy settings
#
# Checks:
#   win010f - UAC disabled (EnableLUA = 0)
#   win011w - Admin elevation silently granted (ConsentPromptBehaviorAdmin = 0) or Secure Desktop disabled (PromptOnSecureDesktop = 0)
#
# References:
#   HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System

$uac = $null
if ($null -ne $Script:Fixture) {
    if ($null -ne $Script:Fixture.PSObject.Properties['uac']) {
        $uac = $Script:Fixture.uac
    }
} else {
    $key = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
    if (Test-Path $key) {
        $props = Get-ItemProperty -Path $key -ErrorAction SilentlyContinue
        if ($props) {
            $uac = [PSCustomObject]@{
                enable_lua                    = [int]$props.EnableLUA
                consent_prompt_behavior_admin = [int]$props.ConsentPromptBehaviorAdmin
                prompt_on_secure_desktop      = [int]$props.PromptOnSecureDesktop
            }
        }
    }
}

if ($null -eq $uac) { return }

if ([int]$uac.enable_lua -eq 0) {
    message FAIL win010f "Set EnableLUA to 1 under HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System and reboot." "User Account Control (UAC) is disabled (EnableLUA=0): every administrator process runs elevated without a prompt."
} else {
    if ([int]$uac.consent_prompt_behavior_admin -eq 0) {
        message WARN win011w "Set ConsentPromptBehaviorAdmin to 2 (Prompt for consent on the secure desktop) or 5 (Prompt for consent for non-Windows binaries)." "UAC elevates administrators silently without prompting (ConsentPromptBehaviorAdmin=0)."
    }
    if ([int]$uac.prompt_on_secure_desktop -eq 0) {
        message WARN win011w "Set PromptOnSecureDesktop to 1 so UAC prompts cannot be spoofed or clicked by unprivileged processes." "UAC does not switch to the Secure Desktop for elevation prompts (PromptOnSecureDesktop=0)."
    }
}
