# PowerShell Profile

A personal Windows PowerShell 7 profile with:

- **PSReadLine** — predictive IntelliSense from history
- **Starship** prompt
- **fastfetch** — system info on shell start, throttled to once per hour
- **`wc`** — word-count helper for files
- **Antigravity quota** — shows Google Antigravity (`agy`) quota and reset times
  on shell start (via `agy usage --json`)
- **Tailscale tailnet status** — shows tailnet nodes online/offline with IPs and
  relay status on shell start (via `tailscale status --json`, local IPC — no
  network call, no identifying info in this file; all data is read at runtime
  from the local `tailscaled`/`agy` daemons)

## Install

Copy `Microsoft.PowerShell_profile.ps1` to your profile location:

```powershell
# pwsh 7
Copy-Item .\Microsoft.PowerShell_profile.ps1 $PROFILE.CurrentUserAllHosts -Force
```

Requires: `starship`, `fastfetch` on PATH, and (for the status blocks)
`agy` (Google Antigravity CLI) and/or `tailscale` installed and signed in.

## Usage

| Command | What it does |
|---|---|
| open a new shell | quota + tailnet status print automatically |
| `agy-quota` | refresh Antigravity quota display |
| `ts-status` | refresh Tailscale tailnet display |
| `AGY_NO_QUOTA=1` (env) | skip quota display for one shell |
| `TS_NO_STATUS=1` (env) | skip Tailscale display for one shell |

The status blocks are no-ops if the respective CLI is missing, so the profile
still loads cleanly on machines without them.
