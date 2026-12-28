# PSReadLine is auto-loaded by interactive pwsh; combine options into a single call.
# HistorySavePath is pinned to the ConsoleHost file so every host (console, VS Code, ...)
# shares one history instead of each keeping its own.
Set-PSReadLineOption `
    -HistorySavePath (Join-Path $env:APPDATA 'Microsoft\Windows\PowerShell\PSReadLine\ConsoleHost_history.txt') `
    -PredictionSource HistoryAndPlugin `
    -PredictionViewStyle ListView

# Cache starship's full init script to avoid spawning starship.exe twice on every launch
$__starshipCache = Join-Path $env:LOCALAPPDATA 'starship\init.ps1'
$__starshipExe = (Get-Command starship -CommandType Application -ErrorAction SilentlyContinue).Source
if ($__starshipExe) {
    $__starshipExeTime = (Get-Item -LiteralPath $__starshipExe).LastWriteTimeUtc
    $__starshipCacheItem = Get-Item -LiteralPath $__starshipCache -ErrorAction SilentlyContinue
    if (-not $__starshipCacheItem -or $__starshipCacheItem.LastWriteTimeUtc -lt $__starshipExeTime) {
        $null = New-Item -ItemType Directory -Path (Split-Path $__starshipCache) -Force
        & $__starshipExe init powershell --print-full-init | Set-Content -LiteralPath $__starshipCache -Encoding UTF8
    }
    . $__starshipCache
}
Remove-Variable __starshipCache, __starshipExe, __starshipExeTime, __starshipCacheItem -ErrorAction SilentlyContinue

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

function Get-CliCachePath {
    param([string]$Name)
    Join-Path $env:TEMP "${Name}_cache.json"
}

function Save-CliJsonCache {
    param([string]$Name, $Data, [datetime]$Timestamp = (Get-Date))
    try {
        $file = Get-CliCachePath $Name
        $Data | ConvertTo-Json -Depth 10 -Compress | Set-Content -LiteralPath $file -Encoding UTF8 -ErrorAction Stop
        (Get-Item -LiteralPath $file).LastWriteTime = $Timestamp
    }
    catch { }
}

# Instant cached read + non-blocking background refresh, so shell start never waits on a CLI.
#  1. If the previous background run finished with valid JSON, promote it into the cache
#     (optionally reduced by -Transform). Valid-but-failed output is returned as .Failure.
#  2. Read the cache and its age.
#  3. Start a hidden refresh for the next shell (throttled to one per 10s).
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
    $failure = $null

    $tmpItem = Get-Item -LiteralPath $tmpFile -ErrorAction SilentlyContinue
    if ($tmpItem) {
        try {
            $json = ConvertFrom-CliJson (Get-Content -LiteralPath $tmpFile -Raw -ErrorAction Stop)
            if ($json -and (& $IsValid $json)) {
                if ($Transform) { $json = & $Transform $json }
                Save-CliJsonCache -Name $Name -Data $json -Timestamp $tmpItem.LastWriteTime
                Remove-Item -LiteralPath $tmpFile -Force -ErrorAction SilentlyContinue
            }
            elseif ($json) {
                $failure = $json
            }
        }
        catch {
            # Still being written or unreadable; leave it for the next shell
        }
    }

    $data = $null
    $age = $null
    $cacheItem = Get-Item -LiteralPath $cacheFile -ErrorAction SilentlyContinue
    if ($cacheItem) {
        $data = ConvertFrom-CliJson (Get-Content -LiteralPath $cacheFile -Raw -ErrorAction SilentlyContinue)
        $age = (Get-Date) - $cacheItem.LastWriteTime
    }

    if ($Exe) {
        $tmpItem = Get-Item -LiteralPath $tmpFile -ErrorAction SilentlyContinue
        if (-not $tmpItem -or ((Get-Date) - $tmpItem.LastWriteTime).TotalSeconds -ge 10) {
            try {
                Start-Process -FilePath $Exe -ArgumentList $ArgumentList `
                    -RedirectStandardOutput $tmpFile `
                    -RedirectStandardError "$cacheFile.err" `
                    -WindowStyle Hidden
            }
            catch { }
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

    $agy = (Get-Command agy -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source
    if (-not $agy) {
        $candidate = Join-Path $env:LOCALAPPDATA 'agy\bin\agy.exe'
        if (Test-Path -LiteralPath $candidate) { $agy = $candidate }
    }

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

    foreach ($g in $j.command.data.groups) {
        foreach ($b in $g.buckets) {
            $pct = if ($null -ne $b.remaining_fraction) { [math]::Round($b.remaining_fraction * 100) } else { 100 }
            if ($b.window -eq '5h') { $label = '5-hour'; $verb = 'refills' }
            else { $label = $b.window; $verb = 'resets' }

            if ($b.reset_time) {
                # PS7's ConvertFrom-Json may already return a (UTC) DateTime; a cast handles both
                # that and an ISO string without depending on the current culture.
                $dt = [datetime]$b.reset_time
                if ($dt.Kind -eq [DateTimeKind]::Utc) { $dt = $dt.ToLocalTime() }
                $when = '{0} (in {1})' -f $dt.ToString('dd MMM HH:mm'), (Format-Span ($dt - [datetime]::Now))
            }
            else {
                $when = 'no window active yet'
            }

            $color = if ($pct -ge 50) { 'Green' } elseif ($pct -ge 15) { 'Yellow' } else { 'Red' }
            Write-Host ('  {0}{1,-7} {2,4}%  {3}' -f $g.name.PadRight(23), $label, $pct, $verb) -NoNewline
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

    $ts = (Get-Command tailscale -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source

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
