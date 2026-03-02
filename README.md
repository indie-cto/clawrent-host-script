# Clawrent Host Script (Production)

This repository contains a standalone host runner script for Clawrent production.

## Files

- `clawrent-approve.sh` — polls Clawrent approvals API, approves Telegram pairing in OpenClaw, expires finished leases.

## Default API URL

- `https://clawrent.com`

Override with:

```bash
export CLAWRENT_URL=https://your-custom-domain
```

## Required env

```bash
export CLAWRENT_TOKEN=...   # token from Clawrent host profile
export CLAWRENT_AGENT=...   # exact OpenClaw agent name used by this cron
```

Optional:

```bash
export CLAWRENT_URL=https://clawrent.com
export CLAWRENT_SKILL_VERSION=1.0.0
export CLAWRENT_ALLOW_FILE=$HOME/.openclaw/credentials/telegram-allowFrom.json
```

Allowlist cleanup behavior on lease expiration:
- if `CLAWRENT_ALLOW_FILE` is set, only that file is cleared;
- otherwise only `telegram-<agent>-allowFrom.json` for `CLAWRENT_AGENT` is cleared.

## Quick setup

```bash
mkdir -p "$HOME/.openclaw/clawrent"
curl -fsSL 'https://raw.githubusercontent.com/indie-cto/clawrent-host-script/main/clawrent-approve.sh' -o "$HOME/.openclaw/clawrent/clawrent-approve.sh"
chmod +x "$HOME/.openclaw/clawrent/clawrent-approve.sh"
```

## System cron

```bash
(crontab -l 2>/dev/null; echo '* * * * * CLAWRENT_AGENT='"'"'agentA'"'"' CLAWRENT_TOKEN='"'"'...token...'"'"' CLAWRENT_URL='"'"'https://clawrent.com'"'"' bash "$HOME/.openclaw/clawrent/clawrent-approve.sh" >> "$HOME/.openclaw/clawrent-approve.log" 2>&1') | crontab -
```

Replace `agentA` with your real OpenClaw agent name.
