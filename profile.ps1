
# PSReadLine is auto-loaded by interactive pwsh; combine options into a single call
Set-PSReadLineOption `
    -HistorySavePath (Join-Path $env:APPDATA 'Microsoft\Windows\PowerShell\PSReadLine\ConsoleHost_history.txt') `
    -HistorySaveStyle SaveIncrementally `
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

function wc {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true, Position = 0, ValueFromRemainingArguments = $true)]
        [string[]]$Path
    )

    foreach ($file in $Path) {
        try {
            # Resolve relative paths from the current directory
            $resolved = Resolve-Path -LiteralPath $file -ErrorAction Stop

            # -Raw reads as a single string (faster & accurate for Measure-Object -Word)
            $wordCount = (Get-Content -LiteralPath $resolved -Raw | Measure-Object -Word).Words

            if ($Path.Count -eq 1) {
                # If one file, just output the number
                $wordCount
            }
            else {
                # If multiple, label each
                "{0} : {1}" -f $resolved.Path, $wordCount
            }
        }
        catch {
            Write-Warning "File not found or unreadable: $file"
        }
    }
}

# >>> antigravity quota (agy usage) >>>
# Shows Antigravity quota + reset times on shell start (instant cache + background refresh).
# Skip for one shell: set AGY_NO_QUOTA=1 before launching.
# Run manually anytime (always live): Invoke-AgyQuota  (alias: agy-quota)
function Invoke-AgyQuota {
    param([switch]$UseCache)

    $cacheFile = Join-Path $env:TEMP 'agy_quota_cache.json'
    $tmpFile = "$cacheFile.tmp"
    $errFile = "$cacheFile.err"

    $agyCmd = Get-Command agy -ErrorAction SilentlyContinue
    if (-not $agyCmd) {
        $candidate = Join-Path $env:LOCALAPPDATA 'agy\bin\agy.exe'
        if (Test-Path -LiteralPath $candidate) { $agyCmd = Get-Command -LiteralPath $candidate -ErrorAction SilentlyContinue }
    }

    $parseAgyJson = {
        param([string]$raw)
        if (-not $raw) { return $null }
        $start = $raw.IndexOf('{')
        if ($start -lt 0) { return $null }
        try { return $raw.Substring($start) | ConvertFrom-Json }
        catch { return $null }
    }

    $startBgRefresh = {
        if (-not $agyCmd) { return }
        $tmpItem = Get-Item -LiteralPath $tmpFile -ErrorAction SilentlyContinue
        if ($tmpItem -and ((Get-Date) - $tmpItem.LastWriteTime).TotalSeconds -lt 10) { return }
        try {
            Start-Process -FilePath $agyCmd.Source `
                -ArgumentList 'usage', '--json' `
                -RedirectStandardOutput $tmpFile `
                -RedirectStandardError $errFile `
                -WindowStyle Hidden | Out-Null
        }
        catch { }
    }

    $j = $null
    $ageLabel = $null

    if ($UseCache) {
        # Promote a completed, valid background refresh if present
        if (Test-Path -LiteralPath $tmpFile) {
            try {
                $tmpRaw = Get-Content -LiteralPath $tmpFile -Raw -ErrorAction Stop
                $tmpJson = & $parseAgyJson $tmpRaw
                if ($tmpJson -and $tmpJson.status -eq 'SUCCESS') {
                    Move-Item -LiteralPath $tmpFile -Destination $cacheFile -Force -ErrorAction Stop
                }
            }
            catch {
                # Still being written or unreadable; leave it for the next shell
            }
        }

        if (Test-Path -LiteralPath $cacheFile) {
            $cacheItem = Get-Item -LiteralPath $cacheFile -ErrorAction SilentlyContinue
            $raw = Get-Content -LiteralPath $cacheFile -Raw -ErrorAction SilentlyContinue
            $j = & $parseAgyJson $raw
            if ($cacheItem) {
                $age = (Get-Date) - $cacheItem.LastWriteTime
                if ($age.TotalDays -ge 1) { $ageLabel = '{0}d {1}h ago' -f [int]$age.TotalDays, $age.Hours }
                elseif ($age.TotalHours -ge 1) { $ageLabel = '{0}h {1}m ago' -f [int]$age.TotalHours, $age.Minutes }
                elseif ($age.TotalMinutes -ge 1) { $ageLabel = '{0}m ago' -f [int]$age.TotalMinutes }
                else { $ageLabel = 'just now' }
            }
        }

        # Always kick off a non-blocking refresh for the next shell
        & $startBgRefresh

        if (-not $j) {
            Write-Host 'Antigravity quota' -ForegroundColor Cyan -NoNewline
            Write-Host '  (refreshing in background; run agy-quota for live)' -ForegroundColor DarkGray
            return
        }
    }
    else {
        if (-not $agyCmd) { Write-Host 'agy quota: agy not found' -ForegroundColor DarkYellow; return }
        $raw = ((& $agyCmd.Source usage --json 2>$null) -join "`n").Trim()
        $j = & $parseAgyJson $raw
        if (-not $j) { Write-Host 'agy quota: no data (run `agy login` if signed out)' -ForegroundColor DarkYellow; return }
        if ($j.status -eq 'SUCCESS') {
            try { $raw | Set-Content -LiteralPath $cacheFile -Encoding UTF8 } catch { }
        }
    }

    Write-Host 'Antigravity quota' -ForegroundColor Cyan -NoNewline
    if ($ageLabel) {
        Write-Host "  (cached $ageLabel)" -ForegroundColor DarkGray
    }
    else {
        Write-Host ''
    }

    if ($j.status -ne 'SUCCESS') { Write-Host "  agy quota: $($j.status)" -ForegroundColor Yellow; return }

    $now = [datetime]::Now
    foreach ($g in $j.command.data.groups) {
        foreach ($b in $g.buckets) {
            $pct = 100
            if ($null -ne $b.remaining_fraction) { $pct = [math]::Round($b.remaining_fraction * 100) }
            $label = if ($b.window -eq '5h') { '5-hour' } else { $b.window }
            $verb = if ($b.window -eq '5h') { 'refills' } else { 'resets' }

            if ($b.reset_time) {
                $dt = [datetime]::Parse($b.reset_time)
                $span = $dt - $now
                if ($span.TotalDays -ge 1) { $rel = '{0}d {1}h' -f [int]$span.TotalDays, $span.Hours }
                elseif ($span.TotalHours -ge 1) { $rel = '{0}h {1}m' -f [int]$span.TotalHours, $span.Minutes }
                else { $rel = '{0}m' -f [math]::Max([int]$span.TotalMinutes, 0) }
                $when = '{0} (in {1})' -f $dt.ToString('dd MMM HH:mm'), $rel
            }
            else {
                $when = 'no window active yet'
            }

            $color = if ($pct -ge 50) { 'Green' } elseif ($pct -ge 15) { 'Yellow' } else { 'Red' }
            Write-Host '  ' -NoNewline
            Write-Host $g.name.PadRight(23) -NoNewline
            Write-Host ('{0,-7} ' -f $label) -NoNewline
            Write-Host ('{0,4}%' -f $pct) -NoNewline
            Write-Host "  $verb" -NoNewline
            Write-Host "  $when" -ForegroundColor $color
        }
    }
}
Set-Alias agy-quota Invoke-AgyQuota

if ($env:AGY_NO_QUOTA -ne '1' -and $Host.Name -eq 'ConsoleHost') {
    try {
        Invoke-AgyQuota -UseCache
    }
    catch {
        Write-Host "agy quota: $($_.Exception.Message)" -ForegroundColor DarkYellow
    }
}
# <<< antigravity quota (agy usage) <<<

# >>> tailscale tailnet status >>>
# Shows Tailscale tailnet status (nodes online/offline) on shell start.
# Data comes from the local tailscaled (fast, no network needed).
# Skip for one shell: set TS_NO_STATUS=1 before launching.
# Run manually anytime: Invoke-TailscaleStatus  (alias: ts-status)
function Invoke-TailscaleStatus {
    $ts = Get-Command tailscale -ErrorAction SilentlyContinue
    if (-not $ts) { Write-Host 'tailscale: not installed' -ForegroundColor DarkYellow; return }

    $text = ((& $ts.Source status --json 2>$null) -join "`n").Trim()
    $start = $text.IndexOf('{')
    if ($start -lt 0) { Write-Host 'tailscale: no data (is tailscaled running? try `tailscale up`)' -ForegroundColor DarkYellow; return }
    try { $j = $text.Substring($start) | ConvertFrom-Json }
    catch { Write-Host "tailscale: parse error: $($_.Exception.Message)" -ForegroundColor DarkYellow; return }

    $tn = $j.CurrentTailnet
    Write-Host ('Tailscale  {0} ({1})  v{2}' -f $tn.Name, $tn.MagicDNSSuffix, ($j.Version -split '-')[0]) -ForegroundColor Cyan
    if ($j.BackendState -ne 'Running') {
        Write-Host "  backend state: $($j.BackendState) (expected 'Running')" -ForegroundColor Yellow
    }

    $now = [datetime]::Now
    $ago = {
        param($dt)
        $span = $now - $dt
        if ($span -lt [timespan]::Zero -or $span.TotalMinutes -lt 1) { return 'just now' }
        if ($span.TotalDays -ge 1) { return '{0}d {1}h ago' -f [int]$span.TotalDays, $span.Hours }
        if ($span.TotalHours -ge 1) { return '{0}h ago' -f [int]$span.TotalHours }
        return '{0}m ago' -f [int]$span.TotalMinutes
    }

    $rows = New-Object System.Collections.Generic.List[object]
    if ($j.Self) {
        $rows.Add([pscustomobject]@{
                Name = '{0} (this device)' -f $j.Self.HostName
                Online = $true; Ip = $j.Self.TailscaleIPs[0]; Relay = $j.Self.Relay
                Sort = 0
            })
    }
    $peerList = @()
    if ($null -ne $j.Peer) {
        if ($j.Peer -is [array]) { $peerList = @($j.Peer) }
        elseif ($j.Peer -is [System.Collections.IDictionary]) { $peerList = @($j.Peer.Values) }
        else { $peerList = @($j.Peer.PSObject.Properties | ForEach-Object { $_.Value }) }
    }
    foreach ($p in $peerList) {
        $ls = $null
        if ($p.LastSeen -and $p.LastSeen -notlike '0001-01-01*') { $ls = [datetime]::Parse($p.LastSeen) }
        $rows.Add([pscustomobject]@{
                Name     = [string]$p.HostName
                Online   = [bool]$p.Online
                Ip       = $p.TailscaleIPs[0]
                Relay    = $p.Relay
                LastSeen = $ls
                Sort     = if ($p.Online) { 1 } else { 2 }
            })
    }

    foreach ($r in ($rows | Sort-Object Sort, Name)) {
        Write-Host '  ' -NoNewline
        Write-Host $r.Name.PadRight(26) -NoNewline
        if ($r.Online) {
            $extra = if ($r.Relay) { "via relay $($r.Relay)" } else { 'direct' }
            Write-Host 'online  ' -ForegroundColor Green -NoNewline
            Write-Host ('{0,-15} {1}' -f $r.Ip, $extra) -ForegroundColor Gray
        }
        else {
            $extra = if ($r.LastSeen) { "last seen $(& $ago $r.LastSeen)" } else { 'never seen' }
            Write-Host 'offline ' -ForegroundColor DarkGray -NoNewline
            Write-Host $extra -ForegroundColor DarkGray
        }
    }
}
Set-Alias ts-status Invoke-TailscaleStatus

if ($env:TS_NO_STATUS -ne '1' -and $Host.Name -eq 'ConsoleHost') {
    try { Invoke-TailscaleStatus } catch { Write-Host "tailscale: $($_.Exception.Message)" -ForegroundColor DarkYellow }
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
