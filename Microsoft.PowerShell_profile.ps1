


# ===== Below: user profile (sh1nyfox/windows-terminal), applied by Hermes on 20261223-114323 =====
# Load the PSReadLine module
Import-Module PSReadLine

# Set command history options for older PSReadLine versions
Set-PSReadLineOption -HistorySavePath (Join-Path $env:APPDATA 'Microsoft\Windows\PowerShell\PSReadLine\ConsoleHost_history.txt')
Set-PSReadLineOption -HistorySaveStyle SaveIncrementally

# Enable predictive IntelliSense from history
Set-PSReadLineOption -PredictionSource HistoryAndPlugin

# (Optional) Set the view style to ListView
Set-PSReadLineOption -PredictionViewStyle ListView

Invoke-Expression (&starship init powershell)

# Function to run fastfetch, but only once per hour
function Invoke-FastfetchWithCooldown {
    # Define the path for the timestamp file in the user's temp directory
    $timestampFile = Join-Path $env:TEMP "fastfetch_last_run.txt"

    # Default to running fastfetch
    $shouldRun = $true

    # Check if the timestamp file exists
    if (Test-Path $timestampFile) {
        try {
            # Read the last run timestamp from the file
            $lastRunString = Get-Content $timestampFile
            $lastRunTime = [datetime]::Parse($lastRunString, $null, [System.Globalization.DateTimeStyles]::RoundtripKind)

            # If the last run was less than an hour ago, don't run it again
            if ((Get-Date) - $lastRunTime -lt [TimeSpan]::FromHours(1)) {
                $shouldRun = $false
            }
        } catch {
            # If there's an error reading or parsing the file, just proceed to run fastfetch
            # and overwrite the corrupted file.
            Write-Warning "Could not parse timestamp file. Running fastfetch and resetting timestamp."
        }
    }

    if ($shouldRun) {
        # Run fastfetch
        fastfetch

        # Update the timestamp file with the current time in a round-trippable format (ISO 8601)
        (Get-Date).ToString("o") | Set-Content -Path $timestampFile
    }
}

# Run fastfetch with the hourly cooldown
Invoke-FastfetchWithCooldown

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
# Shows Antigravity quota + reset times on shell start (agy usage --json).
# Skip for one shell: set AGY_NO_QUOTA=1 before launching.
# Run manually anytime: Invoke-AgyQuota  (alias: agy-quota)
function Invoke-AgyQuota {
    $agyCmd = Get-Command agy -ErrorAction SilentlyContinue
    if (-not $agyCmd) {
        $candidate = Join-Path $env:LOCALAPPDATA 'agy\bin\agy.exe'
        if (Test-Path $candidate) { $agyCmd = Get-Command -LiteralPath $candidate -ErrorAction SilentlyContinue }
    }
    if (-not $agyCmd) { Write-Host 'agy quota: agy not found' -ForegroundColor DarkYellow; return }

    $text = ((& $agyCmd.Source usage --json 2>$null) -join "`n").Trim()
    $start = $text.IndexOf('{')
    if ($start -lt 0) { Write-Host 'agy quota: no data (run `agy login` if signed out)' -ForegroundColor DarkYellow; return }
    try { $j = $text.Substring($start) | ConvertFrom-Json }
    catch { Write-Host "agy quota: parse error: $($_.Exception.Message)" -ForegroundColor DarkYellow; return }

    if ($j.status -ne 'SUCCESS') { Write-Host "agy quota: $($j.status)" -ForegroundColor Yellow; return }

    $now = [datetime]::Now
    foreach ($g in $j.command.data.groups) {
        foreach ($b in $g.buckets) {
            $pct = 100
            if ($null -ne $b.remaining_fraction) { $pct = [math]::Round($b.remaining_fraction * 100) }
            $label = if ($b.window -eq '5h') { '5-hour' } else { $b.window }
            $verb  = if ($b.window -eq '5h') { 'refills' } else { 'resets' }

            if ($b.reset_time) {
                $dt = [datetime]::Parse($b.reset_time)
                $span = $dt - $now
                if ($span.TotalDays -ge 1) { $rel = '{0}d {1}h' -f [int]$span.TotalDays, $span.Hours }
                elseif ($span.TotalHours -ge 1) { $rel = '{0}h {1}m' -f [int]$span.TotalHours, $span.Minutes }
                else { $rel = '{0}m' -f [math]::Max([int]$span.TotalMinutes, 0) }
                $when = '{0} (in {1})' -f $dt.ToString('dd MMM HH:mm'), $rel
            } else {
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
        Write-Host 'Antigravity quota' -ForegroundColor Cyan
        Invoke-AgyQuota
    } catch {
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
            Name = [string]$p.HostName
            Online = [bool]$p.Online
            Ip = $p.TailscaleIPs[0]
            Relay = $p.Relay
            LastSeen = $ls
            Sort = if ($p.Online) { 1 } else { 2 }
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
