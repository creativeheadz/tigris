# check_accounts.ps1 - Local accounts, Administrators group, password and lockout policy
#
# Checks:
#   win012w - Built-in Guest account is enabled
#   win013f - Enabled local account has PasswordRequired = False
#   win014w - Excessive members in the local Administrators group (> 2)
#   win015w - Weak local password minimum length (< 8) or account lockout disabled (LockoutThreshold = 0)
#
# References:
#   Get-LocalUser, Get-LocalGroupMember, net accounts

# Get-TigrisNetAccounts LINES: the minimum password length and the lockout
# threshold from what "net accounts" prints: 0 for a threshold of Never,
# -1 for what the lines do not say. Each value is put in a variable of
# its own before it is tested: a second -match replaces $Matches, and
# until the field pass of 25 December 2026 a threshold of "10" was read
# through the new, groupless match as nothing, which [int] makes 0, so
# every host that locks accounts out was told that it never does.
function Get-TigrisNetAccounts {
    param([string[]]$Lines)
    $min = -1
    $lock = -1
    foreach ($l in $Lines) {
        if ($l -match 'Minimum password length:\s*(\d+)') { $min = [int]$Matches[1] }
        if ($l -match 'Lockout threshold:\s*(\S+)') {
            $v = $Matches[1]
            if ($v -eq 'Never') { $lock = 0 } elseif ($v -match '^\d+$') { $lock = [int]$v }
        }
    }
    return [PSCustomObject]@{ min_password_length = $min; lockout_threshold = $lock }
}

$acct = $null
if ($null -ne $Script:Fixture) {
    if ($null -ne $Script:Fixture.PSObject.Properties['accounts']) {
        $acct = $Script:Fixture.accounts
    }
} else {
    $users = @()
    try {
        $users = @(Get-LocalUser -ErrorAction SilentlyContinue | ForEach-Object {
            [PSCustomObject]@{
                name              = [string]$_.Name
                sid               = [string]$_.SID.Value
                enabled           = [bool]$_.Enabled
                password_required = [bool]$_.PasswordRequired
            }
        })
    } catch {}
    $admins = @()
    try {
        $admins = @(Get-LocalGroupMember -SID 'S-1-5-32-544' -ErrorAction SilentlyContinue | ForEach-Object { [string]$_.Name })
    } catch {}
    $netLines = @()
    try { $netLines = @(& net.exe accounts 2>$null) } catch {}
    $acct = [PSCustomObject]@{
        users                 = $users
        administrators        = $admins
        net_accounts          = $netLines
    }
}

if ($null -eq $acct) { return }

foreach ($u in @($acct.users)) {
    if ($u.enabled -and ($u.sid -like '*-501' -or $u.name -eq 'Guest')) {
        message WARN win012w "Disable the Guest account ('Disable-LocalUser -Name $($u.name)')." "The built-in Guest account ($($u.name)) is enabled."
    }
    if ($u.enabled -and (-not $u.password_required)) {
        message FAIL win013f "Require a password ('Set-LocalUser -Name $($u.name) -PasswordNeverExpires `$false') and set a strong password." "Enabled local account '$($u.name)' does not require a password (PASSWD_NOTREQD flag set)."
    }
}

$adminList = @($acct.administrators)
if ($adminList.Count -gt 2) {
    $names = ($adminList | Select-Object -First 10) -join ', '
    message WARN win014w "Review local Administrators membership ('Get-LocalGroupMember -Group Administrators') and remove unnecessary accounts." "Local Administrators group has $($adminList.Count) members ($names): minimize privileged accounts."
}

# The policy: from net accounts' own lines where there are any (a live
# host, or a fixture that carries them as a host printed them), else from
# the two numbers a fixture gives outright.
$minLen = -1
$lockout = -1
if ($null -ne $acct.PSObject.Properties['net_accounts'] -and @($acct.net_accounts).Count -gt 0) {
    $na = Get-TigrisNetAccounts -Lines @($acct.net_accounts)
    $minLen = $na.min_password_length
    $lockout = $na.lockout_threshold
} else {
    if ($null -ne $acct.PSObject.Properties['min_password_length'] -and $null -ne $acct.min_password_length) { $minLen = [int]$acct.min_password_length }
    if ($null -ne $acct.PSObject.Properties['lockout_threshold'] -and $null -ne $acct.lockout_threshold) { $lockout = [int]$acct.lockout_threshold }
}

if ($minLen -ge 0 -and $minLen -lt 8) {
    message WARN win015w "Raise minimum password length to at least 12 ('net accounts /minpwlen:12' or via Group Policy)." "Local password policy allows passwords shorter than 8 characters (minimum length: $minLen)."
}

if ($lockout -eq 0) {
    message WARN win015w "Set an account lockout threshold (e.g. 5 invalid attempts via Group Policy or 'net accounts /lockoutthreshold:5')." "Account lockout threshold is disabled (Never): local accounts are vulnerable to unlimited online password guessing."
}
