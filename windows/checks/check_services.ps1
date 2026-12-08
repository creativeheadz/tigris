# check_services.ps1 - Unquoted service paths and insecure legacy Windows services
#
# Checks:
#   win029w - Auto-start or manual service has an unquoted PathName containing spaces outside System32
#   win030w - Insecure or legacy service is running (RemoteRegistry, Telnet, FTPSVC, SNMP)
#
# References:
#   Win32_Service

$svcs = @()
if ($null -ne $Script:Fixture) {
    if ($null -ne $Script:Fixture.PSObject.Properties['services']) {
        $svcs = @($Script:Fixture.services)
    }
} else {
    try {
        $svcs = @(Get-CimInstance -ClassName Win32_Service -ErrorAction SilentlyContinue | ForEach-Object {
            [PSCustomObject]@{
                name       = [string]$_.Name
                state      = [string]$_.State
                start_mode = [string]$_.StartMode
                path_name  = [string]$_.PathName
            }
        })
    } catch {}
}

$insecureNames = @('RemoteRegistry', 'TlntSvr', 'FTPSVC', 'SNMP', 'SimpTcp')

foreach ($s in $svcs) {
    if ($s.state -eq 'Running' -and ($insecureNames -contains $s.name)) {
        message WARN win030w "Stop and disable $($s.name) ('Stop-Service $($s.name); Set-Service $($s.name) -StartupType Disabled') unless explicitly required." "Legacy or insecure service '$($s.name)' is running."
    }
    $p = $s.path_name
    if ($p -and $s.start_mode -ne 'Disabled') {
        $trimmed = $p.Trim()
        # Unquoted executable path with spaces before .exe, excluding C:\Windows\System32
        if (-not $trimmed.StartsWith('"') -and $trimmed -match '^[A-Za-z]:\\[^\"]* [^\"]*\.exe(\s|$)' -and $trimmed -notmatch '^[A-Za-z]:\\Windows\\System32\\') {
            message WARN win029w "Quote the ImagePath value in HKLM:\SYSTEM\CurrentControlSet\Services\$($s.name) so Windows does not probe parent paths." "Service '$($s.name)' has an unquoted executable path containing spaces ($trimmed): local privilege escalation risk if a parent directory is writable."
        }
    }
}
