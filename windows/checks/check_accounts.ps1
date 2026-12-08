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
    $minLen = -1
    $lockout = -1
    try {
        $netOut = & net.exe accounts 2>$null
        foreach ($l in $netOut) {
            if ($l -match 'Minimum password length:\s*(\d+)') { $minLen = [int]$Matches[1] }
            if ($l -match 'Lockout threshold:\s*(\S+)') {
                $lockout = if ($Matches[1] -eq 'Never') { 0 } elseif ($Matches[1] -match '^\d+$') { [int]$Matches[1] } else { -1 }
            }
        }
    } catch {}
    $acct = [PSCustomObject]@{
        users                 = $users
        administrators        = $admins
        min_password_length   = $minLen
        lockout_threshold     = $lockout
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

if ($null -ne $acct.min_password_length -and [int]$acct.min_password_length -ge 0 -and [int]$acct.min_password_length -lt 8) {
    message WARN win015w "Raise minimum password length to at least 12 ('net accounts /minpwlen:12' or via Group Policy)." "Local password policy allows passwords shorter than 8 characters (minimum length: $($acct.min_password_length))."
}

if ($null -ne $acct.lockout_threshold -and [int]$acct.lockout_threshold -eq 0) {
    message WARN win015w "Set an account lockout threshold (e.g. 5 invalid attempts via Group Policy or 'net accounts /lockoutthreshold:5')." "Account lockout threshold is disabled (Never): local accounts are vulnerable to unlimited online password guessing."
}
