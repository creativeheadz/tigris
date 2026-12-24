#Requires -Version 5.1
<#
.SYNOPSIS
    Tigris security auditor for Windows: the PowerShell engine implementing the
    Tigris schema v1 contract.
.DESCRIPTION
    Read-only, offline-by-default security auditor for Windows hosts. Emits the
    same JSON Lines report format (schema: 1), finding metadata (meta/ID),
    compliance mappings (CIS v8, NIST 800-53, ISO 27001:2022, UK Cyber
    Essentials), acceptance handling (tigris.accepted), transparent score, and
    exit codes (0, 1, 2, 3, 4, 5) as the POSIX Tigris engine.
.EXAMPLE
    .\windows\tigris.ps1
    .\windows\tigris.ps1 -Profile server -Identity nightly
    .\windows\tigris.ps1 explain <FINDING_ID>
    .\windows\tigris.ps1 -FixtureFile .\tests\fixtures\windows\weak.json -OutDir .\tmp
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [string]$Command = '',

    [Parameter(Position = 1)]
    [string]$CommandArg = '',

    [ValidateSet('', 'quick', 'server', 'workstation')]
    [string]$Profile = '',

    [string]$Identity = '',

    [string]$OutDir = '',

    [string]$AcceptFile = '',

    [string]$FixtureFile = '',

    [switch]$ShowInfo,

    [switch]$Quiet
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RepoRoot  = Split-Path -Parent $ScriptDir
$MetaDir   = Join-Path $RepoRoot 'meta'
$ChecksDir = Join-Path $ScriptDir 'checks'

# Read version from repo root version file
$VersionFile = Join-Path $RepoRoot 'version'
$TigrisVersion = if (Test-Path $VersionFile) {
    (Get-Content -Path $VersionFile -TotalCount 1).Trim()
} else {
    'unknown'
}

# --- Subcommand: explain ID ---
if ($Command -eq 'explain') {
    if (-not $CommandArg) {
        [Console]::Error.WriteLine('Usage: tigris.ps1 explain <FINDING_ID>')
        exit 1
    }
    $metaPath = Join-Path $MetaDir $CommandArg
    if (-not (Test-Path $metaPath)) {
        [Console]::Error.WriteLine("tigris: no explanation for '$CommandArg'")
        exit 1
    }
    Get-Content -Path $metaPath | ForEach-Object { Write-Output $_ }
    exit 0
} elseif ($Command -ne '') {
    [Console]::Error.WriteLine("tigris: unknown command '$Command' (try: explain <ID>)")
    exit 1
}

# Validate identity format against schema pattern ^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$
if ($Identity -and ($Identity -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$')) {
    [Console]::Error.WriteLine("tigris: invalid identity '$Identity'")
    exit 1
}

# --- Helper: parse meta/ID for category and controls ---
$Script:MetaCache = @{}

function Get-TigrisMeta {
    param([string]$Id)
    if ($Script:MetaCache.ContainsKey($Id)) {
        return $Script:MetaCache[$Id]
    }
    $info = @{ category = ''; controls = $null }
    $path = Join-Path $MetaDir $Id
    if (Test-Path $path) {
        foreach ($line in (Get-Content -Path $path)) {
            if ($line -eq '') { break }
            if ($line -match '^Category:\s*([a-z]+)\s*$') {
                $info.category = $Matches[1]
            } elseif ($line -match '^Controls:\s*(.+)$') {
                $ctrlObj = [ordered]@{}
                foreach ($part in ($Matches[1] -split ';')) {
                    $p = $part.Trim()
                    if ($p -match '^CIS\s+(.+)$') {
                        $ctrlObj['cis_v8'] = @($Matches[1] -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
                    } elseif ($p -match '^NIST\s+(.+)$') {
                        $ctrlObj['nist_800_53'] = @($Matches[1] -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
                    } elseif ($p -match '^ISO\s+(.+)$') {
                        $ctrlObj['iso_27001_2022'] = @($Matches[1] -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
                    } elseif ($p -match '^CE\s+(.+)$') {
                        $ctrlObj['cyber_essentials'] = @($Matches[1] -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
                    }
                }
                if ($ctrlObj.Count -gt 0) {
                    $info.controls = $ctrlObj
                }
            }
        }
    }
    $Script:MetaCache[$Id] = $info
    return $info
}

# --- Helper: load the acceptance file ---
# tigris.accepted, as tigris-accept writes it and the POSIX engine reads
# it: one entry per line, tab-separated: the finding id, its expiry
# (YYYY-MM-DD, or - for none), a pattern the message must match (a glob
# over the whole message, or - for any message), and the reason. An
# entry whose date has passed accepts nothing and is reported once
# (acpt001w), as the POSIX engine reports it.
$Script:AcceptRules    = @()
$Script:ExpiredAccepts = @()
if (-not $AcceptFile) {
    $defaultAccept = Join-Path $RepoRoot 'tigris.accepted'
    if (Test-Path $defaultAccept) { $AcceptFile = $defaultAccept }
}
$TodayStr = (Get-Date).ToString('yyyy-MM-dd')
if ($AcceptFile -and (Test-Path $AcceptFile)) {
    foreach ($line in (Get-Content -Path $AcceptFile)) {
        if ($line -match '^\s*#' -or $line -match '^\s*$') { continue }
        # sh reads the line with IFS set to a tab: a run of tabs is one
        # separator, and the reason is the rest of the line
        $cols = @($line.TrimStart("`t") -split "`t+", 4)
        $aid    = $cols[0].Trim()
        $until  = if ($cols.Count -ge 2 -and $cols[1].Trim()) { $cols[1].Trim() } else { '-' }
        $glob   = if ($cols.Count -ge 3 -and $cols[2]) { $cols[2] } else { '-' }
        $reason = if ($cols.Count -ge 4) { $cols[3] } else { '' }
        if (-not $aid) { continue }
        if ($until -match '^\d{4}-\d{2}-\d{2}$' -and [string]::CompareOrdinal($until, $TodayStr) -lt 0) {
            $Script:ExpiredAccepts += [PSCustomObject]@{ Id = $aid; Until = $until; Reason = $reason }
            continue
        }
        if ($until -notmatch '^(-|\d{4}-\d{2}-\d{2})$') { $until = '-' }
        $Script:AcceptRules += [PSCustomObject]@{
            Id      = $aid
            Pattern = $glob
            Until   = $until
            Reason  = $reason
        }
    }
}

function Find-Acceptance {
    param([string]$Id, [string]$Text)
    foreach ($r in $Script:AcceptRules) {
        if ($r.Id -cne $Id) { continue }
        # -clike: the whole message, case kept, as sh's case matches it
        if ($r.Pattern -eq '-' -or $Text -clike $r.Pattern) {
            return [ordered]@{ reason = $r.Reason; until = $r.Until }
        }
    }
    return $null
}

# --- Host facts & fixture mode ---
$Script:Fixture = $null
if ($FixtureFile) {
    if (-not (Test-Path $FixtureFile)) {
        [Console]::Error.WriteLine("tigris: fixture file not found: $FixtureFile")
        exit 1
    }
    $Script:Fixture = Get-Content -Path $FixtureFile -Raw | ConvertFrom-Json
}

function Test-IsAdmin {
    if ($null -ne $Script:Fixture -and $null -ne $Script:Fixture.PSObject.Properties['is_admin']) {
        return [bool]$Script:Fixture.is_admin
    }
    # $IsWindows does not exist before PowerShell 6, where reading it is
    # an error under strict mode; -or does not look at it there
    if (-not ($PSVersionTable.PSVersion.Major -lt 6 -or $IsWindows)) { return $false }
    try {
        $id = [Security.Principal.WindowsIdentity]::GetCurrent()
        $p  = New-Object Security.Principal.WindowsPrincipal($id)
        return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch {
        return $false
    }
}

function Get-HostFacts {
    if ($null -ne $Script:Fixture -and $null -ne $Script:Fixture.PSObject.Properties['host']) {
        return $Script:Fixture.host
    }
    $osInfo = $null
    try { $osInfo = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction SilentlyContinue } catch {}
    $hostName = if ($env:COMPUTERNAME) { $env:COMPUTERNAME } else { [System.Net.Dns]::GetHostName() }
    $release  = if ($osInfo) { "$($osInfo.Caption) ($($osInfo.Version))" } else { [System.Environment]::OSVersion.VersionString }
    $arch     = if ($env:PROCESSOR_ARCHITECTURE) { $env:PROCESSOR_ARCHITECTURE } else { 'AMD64' }
    return [PSCustomObject]@{
        name    = $hostName
        os      = 'Windows'
        release = $release
        arch    = $arch
    }
}

$IsAdmin   = Test-IsAdmin
$HostFacts = Get-HostFacts

# --- Report state ---
$StartUtc  = (Get-Date).ToUniversalTime()
$StartIso  = $StartUtc.ToString('yyyy-MM-ddTHH:mm:ssZ')
$Stamp     = $StartUtc.ToString('yyMMdd-HHmmss')
$RunId     = "$($HostFacts.name)-$Stamp-$PID"

if (-not $OutDir) {
    $OutDir = Join-Path $RepoRoot 'log'
}
if (-not (Test-Path $OutDir)) {
    New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
}
$TextReportPath = Join-Path $OutDir "security.report.$($HostFacts.name).$Stamp"
$JsonReportPath = "$TextReportPath.jsonl"

$Script:JsonLines      = New-Object System.Collections.Generic.List[string]
$Script:TextLines      = New-Object System.Collections.Generic.List[string]
$Script:CurrentCheck   = 'tigris.ps1'
$Script:Counts         = [ordered]@{ ALERT = 0; FAIL = 0; WARN = 0; INFO = 0; ERROR = 0 }
$Script:UnacceptedCnt  = [ordered]@{ ALERT = 0; FAIL = 0; WARN = 0; INFO = 0; ERROR = 0 }
$Script:DistinctIds    = @{
    ALERT = New-Object System.Collections.Generic.HashSet[string]
    FAIL  = New-Object System.Collections.Generic.HashSet[string]
    WARN  = New-Object System.Collections.Generic.HashSet[string]
}
$Script:CatCounts      = @{}
$Script:SkippedCount   = 0
$Script:AcceptedCount  = 0

# One record, one line, plain ASCII as the POSIX engine writes it (doc/
# json-format.md, Encoding): every byte above 126 as \u00XX, one escape
# per byte. The POSIX engine meets names as bytes; here they are
# strings, so their UTF-8 bytes are what is written, and a reader gets
# the text back the same way from either engine.
function Write-JsonRecord {
    param([System.Collections.IDictionary]$Obj)
    $json = $Obj | ConvertTo-Json -Compress -Depth 6
    $json = [regex]::Replace($json, '[^\x00-\x7E]+', {
        param($m)
        $sb = New-Object System.Text.StringBuilder
        foreach ($b in [System.Text.Encoding]::UTF8.GetBytes($m.Value)) { [void]$sb.AppendFormat('\u{0:x4}', $b) }
        $sb.ToString()
    })
    $Script:JsonLines.Add($json)
}

# Emit run record (first line of .jsonl)
$RunRecord = [ordered]@{
    type    = 'run'
    schema  = 1
    id      = $RunId
    tool    = 'tigris'
    version = $TigrisVersion
    host    = [string]$HostFacts.name
    os      = [string]$HostFacts.os
    release = [string]$HostFacts.release
    arch    = [string]$HostFacts.arch
    start   = $StartIso
}
if ($Profile)  { $RunRecord['profile']  = $Profile }
if ($Identity) { $RunRecord['identity'] = $Identity }
Write-JsonRecord $RunRecord

$Script:TextLines.Add("# Tigris $TigrisVersion (Windows) on $($HostFacts.name), $StartIso")

# --- Core emitter: named 'message' to match POSIX scripts & explain_check.sh ---
function message {
    param(
        [Parameter(Mandatory = $true, Position = 0)]
        [ValidateSet('ALERT', 'FAIL', 'WARN', 'INFO', 'ERROR')]
        [string]$Level,

        [Parameter(Mandatory = $true, Position = 1)]
        [string]$Id,

        [Parameter(Position = 2)]
        [string]$Detail = '',

        [Parameter(Mandatory = $true, Position = 3)]
        [string]$Text
    )

    # Every id a check reports, accepted ones too, when Tigris_Fired_Log
    # names a file: tests/fired.sh proves with it that each finding id
    # can fire. Nothing sets it in a real run.
    if ($env:Tigris_Fired_Log) { Add-Content -Path $env:Tigris_Fired_Log -Value $Id }

    $meta = Get-TigrisMeta -Id $Id
    $cat  = if ($meta.category) { $meta.category } else { 'other' }
    $acc  = Find-Acceptance -Id $Id -Text $Text

    $rec = [ordered]@{
        type    = 'finding'
        level   = $Level
        id      = $Id
        check   = $Script:CurrentCheck
        message = $Text
    }
    if ($Detail) { $rec['detail'] = $Detail }
    if ($meta.category) { $rec['category'] = $meta.category }
    if ($null -ne $meta.controls) { $rec['controls'] = $meta.controls }
    if ($null -ne $acc) { $rec['accepted'] = $acc }

    Write-JsonRecord $rec
    $Script:Counts[$Level]++

    if ($null -ne $acc) {
        $Script:AcceptedCount++
        return
    }

    $Script:UnacceptedCnt[$Level]++
    if (-not $Script:CatCounts.ContainsKey($cat)) {
        $Script:CatCounts[$cat] = [ordered]@{ ALERT = 0; FAIL = 0; WARN = 0; INFO = 0; ERROR = 0 }
    }
    $Script:CatCounts[$cat][$Level]++

    if ($Level -in @('ALERT', 'FAIL', 'WARN')) {
        [void]$Script:DistinctIds[$Level].Add($Id)
    }

    if ($Level -ne 'INFO' -or $ShowInfo) {
        $Script:TextLines.Add("--$Level-- [$Id] $Text")
        if ($Detail) {
            $Script:TextLines.Add("        $Detail")
        }
    }
}

# --- Run checks ---
$CheckFiles = Get-ChildItem -Path $ChecksDir -Filter 'check_*.ps1' | Sort-Object Name

foreach ($cf in $CheckFiles) {
    $Script:CurrentCheck = $cf.Name
    # Profile filtering: quick skips slower/inventory checks if any
    $headerLines = Get-Content -Path $cf.FullName -TotalCount 20
    $needsAdmin  = $false
    foreach ($hl in $headerLines) {
        if ($hl -match '^\s*#\s*Tigris:\s*needs admin\s*$') { $needsAdmin = $true }
    }
    if ($needsAdmin -and -not $IsAdmin) {
        $Script:SkippedCount++
        Write-JsonRecord ([ordered]@{
            type   = 'skip'
            check  = $cf.Name
            reason = 'needs root'
        })
        $Script:TextLines.Add("# Skipped $($cf.Name) (needs Administrator)")
        continue
    }

    try {
        . $cf.FullName
    } catch {
        message ERROR win031e "Check $($cf.Name) threw: $($_.Exception.Message)" "Check $($cf.Name) failed to complete."
    }
}

# Acceptances that have run out are findings again; say so once each
$Script:CurrentCheck = 'tigris.ps1'
foreach ($e in $Script:ExpiredAccepts) {
    message WARN acpt001w '' "The acceptance of $($e.Id) expired on $($e.Until) (reason given: $($e.Reason)); it is reported again. Renew or remove it with tigris-accept."
}

# --- Summary record (exact same formula as util/summary) ---
$EndIso = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
$dAlert = $Script:DistinctIds['ALERT'].Count
$dFail  = $Script:DistinctIds['FAIL'].Count
$dWarn  = $Script:DistinctIds['WARN'].Count

$dedAlert = 10 * $dAlert
$dedFail  = 4  * $dFail
$dedWarn  = 1  * $dWarn
$scoreVal = [Math]::Max(0, 100 - $dedAlert - $dedFail - $dedWarn)

$sortedCats = [ordered]@{}
foreach ($k in ($Script:CatCounts.Keys | Sort-Object)) {
    $sortedCats[$k] = $Script:CatCounts[$k]
}

$SummaryRecord = [ordered]@{
    type       = 'summary'
    id         = $RunId
    end        = $EndIso
    counts     = $Script:Counts
    skipped    = $Script:SkippedCount
    distinct   = [ordered]@{ ALERT = $dAlert; FAIL = $dFail; WARN = $dWarn }
    categories = $sortedCats
    score      = [ordered]@{
        value    = $scoreVal
        formula  = '100 - 10*ALERT - 4*FAIL - 1*WARN, each distinct finding id once, not below 0; INFO, ERROR, accepted findings and skipped checks do not count'
        deducted = [ordered]@{ ALERT = $dedAlert; FAIL = $dedFail; WARN = $dedWarn }
    }
}
Write-JsonRecord $SummaryRecord

$Script:TextLines.Add('')
$Script:TextLines.Add("# Summary: $($Script:UnacceptedCnt['ALERT']) ALERT, $($Script:UnacceptedCnt['FAIL']) FAIL, $($Script:UnacceptedCnt['WARN']) WARN, $($Script:UnacceptedCnt['INFO']) INFO, $($Script:UnacceptedCnt['ERROR']) ERROR")
$Script:TextLines.Add("# Score: $scoreVal / 100 (100 - 10*$dAlert ALERT - 4*$dFail FAIL - 1*$dWarn WARN)")
if ($Script:SkippedCount -gt 0) {
    $Script:TextLines.Add("# Skipped: $($Script:SkippedCount) check(s) require Administrator privileges")
}

# Write both reports (UTF-8 without BOM). The JSON Lines end in LF on
# every system, so tigris-diff and tigris-export read a report made on
# Windows as they read any other; the text report has the system's own
# line ends.
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($JsonReportPath, (($Script:JsonLines -join "`n") + "`n"), $utf8NoBom)
[System.IO.File]::WriteAllLines($TextReportPath, $Script:TextLines, $utf8NoBom)

if (-not $Quiet) {
    Write-Output "Tigris $TigrisVersion (Windows) on $($HostFacts.name)"
    Write-Output "  $($Script:UnacceptedCnt['ALERT']) ALERT   $($Script:UnacceptedCnt['FAIL']) FAIL   $($Script:UnacceptedCnt['WARN']) WARN   $($Script:UnacceptedCnt['INFO']) INFO   $($Script:UnacceptedCnt['ERROR']) ERROR"
    if ($Script:AcceptedCount -gt 0) {
        Write-Output "  $($Script:AcceptedCount) accepted finding(s) excluded."
    }
    if ($Script:SkippedCount -gt 0) {
        Write-Output "  $($Script:SkippedCount) check(s) need Administrator and were skipped."
    }
    Write-Output "  Score $scoreVal of 100"
    Write-Output "  Report: $TextReportPath"
    Write-Output "  JSON:   $JsonReportPath"
}

# Exit status: worst unaccepted finding (0, 2, 3, 4, 5)
if ($Script:UnacceptedCnt['ALERT'] -gt 0) { exit 5 }
if ($Script:UnacceptedCnt['FAIL']  -gt 0) { exit 4 }
if ($Script:UnacceptedCnt['WARN']  -gt 0) { exit 3 }
if ($Script:UnacceptedCnt['ERROR'] -gt 0 -or $Script:SkippedCount -gt 0) { exit 2 }
exit 0
