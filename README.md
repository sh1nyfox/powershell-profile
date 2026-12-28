# PowerShell Profile

A personal Windows PowerShell 7 profile with:

- **PSReadLine** — Predictive IntelliSense from history
- **Starship** prompt
- **`wc`** — Word-count helper for files
- **Antigravity quota** — Shows Google Antigravity (`agy`) quota and reset times
  on shell start (via `agy usage --json`)
- **Tailscale Tailnet status** — Shows tailnet nodes online/offline with IPs and
  relay status on shell start (via `tailscale status --json`, local IPC — no
  network call, no identifying info in this file; all data is read at runtime
  from the local `tailscaled`/`agy` daemons)

## Install

You'll need to have a PowerShell profile already set up to copy this code into. 

If you don't have Starship prompt installed you can get it from `winget install starship.starship`.

The Antigravity and Tailscale features were created with assistance from my local Hermes Agent, but have been tested thoroughly. No identifying data is held by the scripts, the information is provided directly by calling Antigravity CLI (agy) and Tailscale. 

Antigravity usage is loaded from a cached snapshot taken from your last shell, and will indicate how long ago the information is from. This is to ensure that the shell still loads quickly. Calling the data directly had shell loading time between three and four seconds, this speeds it up to under half a second. The data is pulled from the JSON output from the Antigravity CLI rather than the plain text output to enable caching and custom formatting. 

Be aware that while no identifying information is captured in the script your Tailscale email address will be visible in the shell if there's a chance you'll have eyes on it that aren't your own. Adding an option to hide the Tailscale login information is on my todo list, as is improving the layout. 

The status blocks are no-ops if the respective CLI is missing, so the profile still loads cleanly before they're installed.

## Usage

While I set this up primarily to have the information load when I open a new shell, both can be called independently at any time. Neither replaces the native `agy usage` or `tailscale status` the functions here make use of the JSON outputs to customize the appearance and layout. Invoking `agy-quota` at any time will refresh the cache before the next shell launch. 

| Command | What it does |
|---|---|
| open a new shell | quota + tailnet status print automatically |
| `agy-quota` | refresh Antigravity quota display |
| `ts-status` | refresh Tailscale tailnet display |
| `AGY_NO_QUOTA=1` (env) | skip quota display for one shell |
| `TS_NO_STATUS=1` (env) | skip Tailscale display for one shell |
