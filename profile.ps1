# PSReadLine is auto-loaded by interactive pwsh; combine options into a single call.
# HistorySavePath is pinned to the ConsoleHost file so every host (console, VS Code, ...)
# shares one history instead of each keeping its own.
Set-PSReadLineOption `
    -HistorySavePath (Join-Path $env:APPDATA 'Microsoft\Windows\PowerShell\PSReadLine\ConsoleHost_history.txt') `
    -PredictionSource HistoryAndPlugin `
    -PredictionViewStyle ListView

# Cache starship's full init script (with continuation prompt baked in) to avoid spawning
# starship.exe at all during shell startup. Regenerates when starship.exe, starship.toml,
# or this profile is updated.
$__starshipCache = Join-Path $env:LOCALAPPDATA 'starship\init.ps1'
$__starshipExe = Join-Path $env:ProgramFiles 'starship\bin\starship.exe'
if (-not [System.IO.File]::Exists($__starshipExe)) {
    $__starshipExe = (Get-Command starship -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source
}
if ($__starshipExe) {
    $__starshipSrcTime = [System.IO.File]::GetLastWriteTimeUtc($__starshipExe)
    $__starshipCfg = if ($env:STARSHIP_CONFIG) { $env:STARSHIP_CONFIG } else { Join-Path $HOME '.config\starship.toml' }
    if ([System.IO.File]::Exists($__starshipCfg)) {
        $__cfgTime = [System.IO.File]::GetLastWriteTimeUtc($__starshipCfg)
        if ($__cfgTime -gt $__starshipSrcTime) { $__starshipSrcTime = $__cfgTime }
    }
    if ($PSCommandPath -and [System.IO.File]::Exists($PSCommandPath)) {
        $__profTime = [System.IO.File]::GetLastWriteTimeUtc($PSCommandPath)
        if ($__profTime -gt $__starshipSrcTime) { $__starshipSrcTime = $__profTime }
    }
    $__starshipCacheInfo = [System.IO.FileInfo]::new($__starshipCache)
    if (-not $__starshipCacheInfo.Exists -or $__starshipCacheInfo.LastWriteTimeUtc -lt $__starshipSrcTime) {
        $null = [System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($__starshipCache))
        $__starshipInit = (& $__starshipExe init powershell --print-full-init) -join "`n"
        $__prevTerm = $env:TERM
        if ($__prevTerm -eq 'dumb') { $env:TERM = $null }
        try { $__cont = (& $__starshipExe prompt --continuation) -join "`n" }
        finally { $env:TERM = $__prevTerm }
        if ($__cont -and $__cont -notlike 'Starship disabled*') {
            $__escaped = $__cont.Replace("'", "''")
            $__starshipInit = $__starshipInit -replace '(?s)Set-PSReadLineOption -ContinuationPrompt \(\s*Invoke-Native\b[^)]*"--continuation"\s*\)\s*\)', "Set-PSReadLineOption -ContinuationPrompt '$__escaped'"
        }
        [System.IO.File]::WriteAllText($__starshipCache, $__starshipInit, [System.Text.UTF8Encoding]::new($false))
    }
    . $__starshipCache
}
Remove-Variable __starshipCache, __starshipExe, __starshipSrcTime, __starshipCfg, __cfgTime, __profTime, __starshipCacheInfo, __starshipInit, __prevTerm, __cont, __escaped -ErrorAction SilentlyContinue

# Word count for one or more files. Accepts wildcards (wc *.md) and literal paths.
function wc {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true, Position = 0, ValueFromRemainingArguments = $true)]
        [string[]]$Path
    )

    $files = @(foreach ($p in $Path) {
            # Try as a wildcard pattern first, then literally (for names containing [ ])
            $resolved = @(Resolve-Path -Path $p -ErrorAction SilentlyContinue)
            if (-not $resolved) { $resolved = @(Resolve-Path -LiteralPath $p -ErrorAction SilentlyContinue) }
            if (-not $resolved) { Write-Warning "File not found: $p"; continue }
            $resolved
        })

    foreach ($f in $files) {
        try {
            # -Raw reads as a single string (faster & accurate for Measure-Object -Word)
            $words = (Get-Content -LiteralPath $f.ProviderPath -Raw -ErrorAction Stop | Measure-Object -Word).Words
            if ($files.Count -eq 1) { $words } else { '{0} : {1}' -f $f.ProviderPath, $words }
        }
        catch {
            Write-Warning "Unreadable: $($f.ProviderPath) ($($_.Exception.Message))"
        }
    }
}

# >>> shared helpers (used by the status blocks below) >>>
# Compact relative time: "2d 3h", "4h 12m", "7m". Use -Ago for "... ago" / "just now".
function Format-Span {
    param([timespan]$Span, [switch]$Ago)
    if ($Ago -and $Span.TotalMinutes -lt 1) { return 'just now' }
    $text = if ($Span.TotalDays -ge 1) { '{0}d {1}h' -f $Span.Days, $Span.Hours }
    elseif ($Span.TotalHours -ge 1) { '{0}h {1}m' -f $Span.Hours, $Span.Minutes }
    else { '{0}m' -f [math]::Max($Span.Minutes, 0) }
    if ($Ago) { "$text ago" } else { $text }
}

# Parse CLI output as JSON, skipping any banner text before the first '{'. Returns $null on failure.
function ConvertFrom-CliJson {
    param([AllowNull()][AllowEmptyString()][string]$Raw)
    if (-not $Raw) { return $null }
    $start = $Raw.IndexOf('{')
    if ($start -lt 0) { return $null }
    try { $Raw.Substring($start) | ConvertFrom-Json -ErrorAction Stop }
    catch { $null }
}

function Write-SectionHeader {
    param([string]$Title, [string]$Note)
    Write-Host $Title -ForegroundColor Cyan -NoNewline
    if ($Note) { Write-Host "  ($Note)" -ForegroundColor DarkGray } else { Write-Host '' }
}

function Find-CliExe {
    param([string]$Name, [string[]]$KnownPaths)
    foreach ($p in $KnownPaths) {
        if ($p -and [System.IO.File]::Exists($p)) { return $p }
    }
    (Get-Command $Name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source
}

function Get-CliCachePath {
    param([string]$Name)
    Join-Path $env:TEMP "${Name}_cache.json"
}

function Save-CliJsonCache {
    param([string]$Name, $Data, [datetime]$Timestamp = [datetime]::Now)
    try {
        $file = Get-CliCachePath $Name
        $jsonText = $Data | ConvertTo-Json -Depth 10 -Compress
        [System.IO.File]::WriteAllText($file, $jsonText, [System.Text.UTF8Encoding]::new($false))
        [System.IO.File]::SetLastWriteTime($file, $Timestamp)
    }
    catch { }
}

$global:__deferredCliRefreshes = [System.Collections.Generic.List[hashtable]]::new()
$global:__deferredCliRefreshRegistered = $false

function Register-DeferredCliRefresh {
    param([string]$Exe, [string[]]$ArgumentList, [string]$TmpFile, [string]$ErrFile)
    $global:__deferredCliRefreshes.Add(@{
        Exe          = $Exe
        ArgumentList = $ArgumentList
        TmpFile      = $TmpFile
        ErrFile      = $ErrFile
    })
    if (-not $global:__deferredCliRefreshRegistered) {
        $global:__deferredCliRefreshRegistered = $true
        $null = Register-EngineEvent -SourceIdentifier PowerShell.OnIdle -SupportEvent -MaxTriggerCount 1 -Action {
            foreach ($item in $global:__deferredCliRefreshes) {
                try {
                    Start-Process -FilePath $item.Exe -ArgumentList $item.ArgumentList `
                        -RedirectStandardOutput $item.TmpFile `
                        -RedirectStandardError $item.ErrFile `
                        -WindowStyle Hidden
                }
                catch { }
            }
            $global:__deferredCliRefreshes.Clear()
            $global:__deferredCliRefreshRegistered = $false
        }
    }
}

# Instant cached read + deferred background refresh, so shell start never waits on a CLI.
#  1. If the previous background run finished with valid JSON, promote it into the cache
#     (optionally reduced by -Transform) and reuse it directly without re-reading disk.
#     Valid-but-failed output is returned as .Failure.
#  2. Otherwise read the cache and its age.
#  3. Queue a hidden refresh on PowerShell.OnIdle for the next shell (throttled to one per 10s).
# Returns [pscustomobject]@{ Data; Age; Failure }.
function Get-CliJsonCache {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [string]$Exe,
        [string[]]$ArgumentList,
        [scriptblock]$IsValid = { $true },
        [scriptblock]$Transform
    )

    $cacheFile = Get-CliCachePath $Name
    $tmpFile = "$cacheFile.tmp"
    $data = $null
    $age = $null
    $failure = $null
    $now = [datetime]::Now

    $tmpInfo = [System.IO.FileInfo]::new($tmpFile)
    if ($tmpInfo.Exists) {
        try {
            $json = ConvertFrom-CliJson ([System.IO.File]::ReadAllText($tmpFile))
            if ($json -and (& $IsValid $json)) {
                if ($Transform) { $json = & $Transform $json }
                $tmpTime = $tmpInfo.LastWriteTime
                Save-CliJsonCache -Name $Name -Data $json -Timestamp $tmpTime
                [System.IO.File]::Delete($tmpFile)
                $data = $json
                $age = $now - $tmpTime
            }
            elseif ($json) {
                $failure = $json
            }
        }
        catch {
            # Still being written or unreadable; leave it for the next shell
        }
    }

    if ($null -eq $data) {
        $cacheInfo = [System.IO.FileInfo]::new($cacheFile)
        if ($cacheInfo.Exists) {
            try {
                $data = ConvertFrom-CliJson ([System.IO.File]::ReadAllText($cacheFile))
                $age = $now - $cacheInfo.LastWriteTime
            }
            catch { }
        }
    }

    if ($Exe) {
        $tmpInfo.Refresh()
        if (-not $tmpInfo.Exists -or ($now - $tmpInfo.LastWriteTime).TotalSeconds -ge 10) {
            Register-DeferredCliRefresh -Exe $Exe -ArgumentList $ArgumentList -TmpFile $tmpFile -ErrFile "$cacheFile.err"
        }
    }

    [pscustomobject]@{ Data = $data; Age = $age; Failure = $failure }
}
# <<< shared helpers <<<

# >>> antigravity quota (agy usage) >>>
# Shows Antigravity quota + reset times on shell start (instant cache + background refresh).
# Skip for one shell: set AGY_NO_QUOTA=1 before launching.
# Run manually anytime (always live): Invoke-AgyQuota  (alias: agy-quota)
function Invoke-AgyQuota {
    param([switch]$UseCache)

    $agy = Find-CliExe 'agy' @((Join-Path $env:LOCALAPPDATA 'agy\bin\agy.exe'))

    $note = $null
    $failure = $null
    if ($UseCache) {
        $cache = Get-CliJsonCache -Name 'agy_quota' -Exe $agy -ArgumentList 'usage', '--json' `
            -IsValid { param($j) $j.status -eq 'SUCCESS' }
        $j = $cache.Data
        $failure = $cache.Failure
        if (-not $j) {
            if (-not $agy) { return }  # not installed and nothing cached: stay silent
            if ($failure) {
                Write-SectionHeader 'Antigravity quota' "last refresh: $($failure.status); run agy-quota or agy login"
            }
            else {
                Write-SectionHeader 'Antigravity quota' 'refreshing in background; run agy-quota for live'
            }
            return
        }
        $note = 'cached ' + (Format-Span $cache.Age -Ago)
    }
    else {
        if (-not $agy) { Write-Host 'agy quota: agy not found' -ForegroundColor DarkYellow; return }
        $j = ConvertFrom-CliJson ((& $agy usage --json 2>$null) -join "`n")
        if (-not $j) { Write-Host 'agy quota: no data (run `agy login` if signed out)' -ForegroundColor DarkYellow; return }
        if ($j.status -eq 'SUCCESS') { Save-CliJsonCache -Name 'agy_quota' -Data $j }
    }

    Write-SectionHeader 'Antigravity quota' $note
    if ($failure) {
        Write-Host "  last refresh failed: $($failure.status) (run agy-quota or agy login)" -ForegroundColor DarkYellow
    }
    if ($j.status -ne 'SUCCESS') { Write-Host "  agy quota: $($j.status)" -ForegroundColor Yellow; return }

    $groups = @($j.command.data.groups | ForEach-Object {
        [pscustomobject]@{
            Name    = $_.name -replace '\s+and\s+GPT\b', ''
            Buckets = $_.buckets
        }
    })
    $nameWidth = [math]::Max(15, [int](($groups.Name | Measure-Object -Property Length -Maximum).Maximum) + 2)

    foreach ($g in $groups) {
        foreach ($b in $g.Buckets) {
            $pct = if ($null -ne $b.remaining_fraction) { [math]::Round($b.remaining_fraction * 100) } else { 100 }
            if ($b.window -eq '5h') { $label = '5-hour'; $verb = 'refills' }
            else { $label = $b.window; $verb = 'resets' }

            if ($b.reset_time) {
                # PS7's ConvertFrom-Json may already return a (UTC) DateTime; a cast handles both
                # that and an ISO string without depending on the current culture.
                $dt = [datetime]$b.reset_time
                if ($dt.Kind -eq [DateTimeKind]::Utc) { $dt = $dt.ToLocalTime() }
                $when = $dt.ToString('dd MMM HH:mm')
            }
            else {
                $when = 'no window active yet'
            }

            $color = if ($pct -ge 50) { 'Green' } elseif ($pct -ge 15) { 'Yellow' } else { 'Red' }
            Write-Host ('  {0}{1,-7} {2,4}%  {3}' -f $g.Name.PadRight($nameWidth), $label, $pct, $verb) -NoNewline
            Write-Host "  $when" -ForegroundColor $color
        }
    }
}
Set-Alias agy-quota Invoke-AgyQuota

if ($env:AGY_NO_QUOTA -ne '1' -and $Host.Name -eq 'ConsoleHost') {
    try { Invoke-AgyQuota -UseCache }
    catch { Write-Host "agy quota: $($_.Exception.Message)" -ForegroundColor DarkYellow }
}
# <<< antigravity quota (agy usage) <<<

# >>> tailscale tailnet status >>>
# Shows Tailscale device names, online/offline status, and tailscale IPs on shell start
# (instant cache + background refresh, like the quota block above).
# Uses MagicDNS machine names from the admin portal, and omits tailnet email, .ts.net domain,
# and relay node details. Only that reduced summary is ever written to the cache.
# Skip for one shell: set TS_NO_STATUS=1 before launching.
# Run manually anytime (always live): Invoke-TailscaleStatus  (alias: ts-status)

# Reduce raw `tailscale status --json` to { BackendState; Nodes = [{ Name; Online; Ip; IsSelf }] }
function ConvertTo-TailscaleSummary {
    param($Status)

    $toNode = {
        param($n, [bool]$isSelf)
        $name = [string]$n.HostName
        if (-not [string]::IsNullOrWhiteSpace($n.DNSName)) {
            $label = ($n.DNSName.Trim().TrimEnd('.') -split '\.')[0]
            if ($label) { $name = $label }
        }
        $online = if ($isSelf -and $null -eq $n.Online) { $Status.BackendState -eq 'Running' } else { [bool]$n.Online }
        [pscustomobject]@{ Name = $name; Online = $online; Ip = [string]@($n.TailscaleIPs)[0]; IsSelf = $isSelf }
    }

    $nodes = @()
    if ($Status.Self) { $nodes += & $toNode $Status.Self $true }
    if ($Status.Peer) { $nodes += foreach ($p in $Status.Peer.PSObject.Properties.Value) { & $toNode $p $false } }
    [pscustomobject]@{ BackendState = [string]$Status.BackendState; Nodes = $nodes }
}

function Invoke-TailscaleStatus {
    param([switch]$UseCache)

    $ts = Find-CliExe 'tailscale' @((Join-Path $env:ProgramFiles 'Tailscale\tailscale.exe'))

    $note = $null
    if ($UseCache) {
        $cache = Get-CliJsonCache -Name 'tailscale_status' -Exe $ts -ArgumentList 'status', '--json' `
            -IsValid { param($j) $null -ne $j.BackendState } `
            -Transform ${function:ConvertTo-TailscaleSummary}
        $j = $cache.Data
        if (-not $j) {
            if ($ts) { Write-SectionHeader 'Tailscale' 'refreshing in background; run ts-status for live' }
            return  # not installed and nothing cached: stay silent
        }
        $note = 'cached ' + (Format-Span $cache.Age -Ago)
    }
    else {
        if (-not $ts) { Write-Host 'tailscale: not installed' -ForegroundColor DarkYellow; return }
        $raw = ConvertFrom-CliJson ((& $ts status --json 2>$null) -join "`n")
        if (-not $raw) { Write-Host 'tailscale: no data (is tailscaled running? try `tailscale up`)' -ForegroundColor DarkYellow; return }
        $j = ConvertTo-TailscaleSummary $raw
        Save-CliJsonCache -Name 'tailscale_status' -Data $j
    }

    Write-SectionHeader 'Tailscale' $note
    if ($j.BackendState -ne 'Running') {
        Write-Host "  backend state: $($j.BackendState) (expected 'Running')" -ForegroundColor Yellow
    }

    # This device first, then online peers, then offline peers; alphabetical within each group
    $rows = @($j.Nodes |
        Sort-Object @{ Expression = { if ($_.IsSelf) { 0 } elseif ($_.Online) { 1 } else { 2 } } }, Name |
        Select-Object @{ n = 'Name'; e = { if ($_.IsSelf) { '{0} (this device)' -f $_.Name } else { $_.Name } } }, Online, Ip)
    $nameWidth = [math]::Max(26, [int](($rows.Name | Measure-Object -Property Length -Maximum).Maximum) + 2)

    foreach ($r in $rows) {
        Write-Host ('  ' + $r.Name.PadRight($nameWidth)) -NoNewline
        if ($r.Online) {
            Write-Host 'online  ' -ForegroundColor Green -NoNewline
            Write-Host $r.Ip -ForegroundColor Gray
        }
        else {
            Write-Host "offline $($r.Ip)" -ForegroundColor DarkGray
        }
    }
}
Set-Alias ts-status Invoke-TailscaleStatus

if ($env:TS_NO_STATUS -ne '1' -and $Host.Name -eq 'ConsoleHost') {
    try { Invoke-TailscaleStatus -UseCache }
    catch { Write-Host "tailscale: $($_.Exception.Message)" -ForegroundColor DarkYellow }
}
# <<< tailscale tailnet status <<<

# >>> intelligent-terminal shell-integration >>>
# Auto-generated by Intelligent Terminal. Do not edit between markers.
# Documents is resolved at runtime so this survives OneDrive Known
# Folder Move and is a silent no-op on machines without IT installed.
$__it_si = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'PowerShell\shell-integration_v15.ps1'
if (Test-Path -LiteralPath $__it_si) { . $__it_si }
Remove-Variable __it_si -ErrorAction SilentlyContinue
# <<< intelligent-terminal shell-integration <<<
