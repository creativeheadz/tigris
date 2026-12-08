# check_tasks_autoruns.ps1 - Privileged scheduled tasks and suspicious registry autoruns
#
# Checks:
#   win042w - Non-Microsoft scheduled task running as SYSTEM/Highest from a user-writable or temp path
#   win043w - Registry Run/RunOnce autorun launching from a temp/public path or using encoded PowerShell
#
# References:
#   Get-ScheduledTask, HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run

$ta = $null
if ($null -ne $Script:Fixture) {
    if ($null -ne $Script:Fixture.PSObject.Properties['tasks_autoruns']) {
        $ta = $Script:Fixture.tasks_autoruns
    }
} else {
    $tasks = @()
    try {
        $tasks = @(Get-ScheduledTask -ErrorAction SilentlyContinue |
            Where-Object { $_.State -ne 'Disabled' -and $_.TaskPath -notlike '\Microsoft\*' } |
            ForEach-Object {
                $exec = ($_.Actions | Where-Object { $_.Execute } | ForEach-Object { "$($_.Execute) $($_.Arguments)".Trim() }) -join '; '
                [PSCustomObject]@{
                    name      = "$($_.TaskPath)$($_.TaskName)"
                    run_as    = [string]$_.Principal.UserId
                    run_level = [string]$_.Principal.RunLevel
                    command   = $exec
                }
            })
    } catch {}
    $autoruns = @()
    $runKeys = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run',
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce'
    )
    foreach ($rk in $runKeys) {
        if (-not (Test-Path $rk)) { continue }
        $item = Get-ItemProperty -Path $rk -ErrorAction SilentlyContinue
        if (-not $item) { continue }
        foreach ($prop in $item.PSObject.Properties) {
            if ($prop.Name -in @('PSPath', 'PSParentPath', 'PSChildName', 'PSDrive', 'PSProvider')) { continue }
            $autoruns += [PSCustomObject]@{
                key     = $rk
                name    = [string]$prop.Name
                command = [string]$prop.Value
            }
        }
    }
    $ta = [PSCustomObject]@{
        tasks    = $tasks
        autoruns = $autoruns
    }
}

if ($null -eq $ta) { return }

$writablePat = '(?i)(\\Users\\Public\\|\\Temp\\|\\Tmp\\|\\AppData\\Local\\Temp\\|\\Windows\\Temp\\|\\ProgramData\\[^\\]+\.(exe|bat|cmd|ps1|vbs|js))'
$encodedPat  = '(?i)powershell(\.exe)?\s+.*-(e|ec|enc|encodedcommand)\s+[A-Za-z0-9+/=]{16,}'

foreach ($t in @($ta.tasks)) {
    $isPriv = ($t.run_as -match '(?i)^(SYSTEM|NT AUTHORITY\\SYSTEM|S-1-5-18)$') -or ($t.run_level -eq 'Highest')
    if ($isPriv -and $t.command -and ($t.command -match $writablePat -or $t.command -match $encodedPat)) {
        message WARN win042w "Inspect scheduled task '$($t.name)' and move its executable to a root/Administrator-only directory (e.g. Program Files)." "Privileged scheduled task '$($t.name)' (as $($t.run_as)) executes from a user-writable/temp path or uses encoded PowerShell ($($t.command))."
    }
}

foreach ($a in @($ta.autoruns)) {
    if ($a.command -and ($a.command -match $writablePat -or $a.command -match $encodedPat)) {
        message WARN win043w "Verify autorun entry '$($a.name)' under $($a.key) and remove it if unauthorized." "Registry autorun '$($a.name)' ($($a.key)) executes from a temp/public path or invokes encoded PowerShell ($($a.command))."
    }
}
