# PowerShell Profile

A personal Windows PowerShell 7 profile with:

- **PSReadLine** — Predictive IntelliSense (history + plugins) in list view, with one
  history file shared across hosts
- **Starship** prompt (init script cached, regenerated when starship.exe updates)
- **`wc`** — Word-count helper for files; accepts wildcards (`wc *.md`)
- **Antigravity quota** — Shows Google Antigravity (`agy`) quota and reset times
  on shell start (via `agy usage --json`)
- **Tailscale Tailnet status** — Shows tailnet device names, online/offline status,
  and Tailscale IPs on shell start (via `tailscale status --json`, local IPC — no
  network call, no identifying info in this file; all data is read at runtime
  from the local `tailscaled`/`agy` daemons)

![PowerShell profile screenshot](screenshot.jpg)

## Install

You'll need to have a PowerShell profile already set up to copy this code into. 

If you don't have Starship prompt installed you can get it from `winget install starship.starship`.

The Antigravity and Tailscale features were created with assistance from my local Hermes Agent, but have been tested thoroughly. No identifying data is held by the scripts, the information is provided directly by calling Antigravity CLI (agy) and Tailscale. 

Both status blocks load from a cached snapshot taken by your last shell, and indicate how long ago the information is from. A hidden background refresh then runs for the next shell. This keeps the shell loading quickly: calling `agy` directly had shell loading time between three and four seconds, and the cache brings it to under half a second. The data is pulled from the JSON output of each CLI rather than the plain text output to enable caching and custom formatting. If a background Antigravity refresh fails (e.g. you've been signed out), the next shell tells you so rather than silently showing stale data. 

The Tailscale display intentionally omits your account email address, `.ts.net` tailnet domain, and relay node details—showing only each device's Tailscale machine name (from MagicDNS, so renames in the admin portal are picked up automatically), online/offline status, and Tailscale IP. Only that reduced summary is written to the cache file in `%TEMP%`. 

On shell start, the status blocks stay silent if the respective CLI is missing, so the profile still loads cleanly before they're installed. Running `agy-quota` / `ts-status` manually will tell you if the CLI can't be found.

## Usage

While I set this up primarily to have the information load when I open a new shell, both can be called independently at any time. Neither replaces the native `agy usage` or `tailscale status`; the functions here make use of their JSON outputs to customize the appearance and layout. Invoking `agy-quota` or `ts-status` always fetches live data and refreshes the cache for the next shell launch. 

| Command | What it does |
|---|---|
| open a new shell | quota + tailnet status print automatically |
| `agy-quota` | live Antigravity quota display (also refreshes cache) |
| `ts-status` | live Tailscale tailnet display (also refreshes cache) |
| `AGY_NO_QUOTA=1` (env) | skip quota display for one shell |
| `TS_NO_STATUS=1` (env) | skip Tailscale display for one shell |
