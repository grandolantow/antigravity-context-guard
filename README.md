# Antigravity Context Guard (Anti-403)

[English](README.md) | [简体中文](README.zh-CN.md)

An [Antigravity](https://antigravity.google) plugin (Lifecycle Hooks + Companion Skill) that protects long agent conversations from corporate HTTP proxy upload limits (such as a **1 MB HTTP POST cap returning `403 Forbidden`**).

When a conversation approaches the proxy cap, even `/compact` itself can fail with `403` if the payload is already too large. **Context Guard** estimates your real outbound request payload on every turn, warns you progressively, fires native Windows Toast notifications, and automatically brakes at **780 KB**—leaving enough headroom so `/compact` always succeeds cleanly.

---

## Key Features

- **Real-time Payload Estimation (`guard_common.ps1`)**
  - Parses only the active post-compact epoch in `transcript_full.jsonl` (auto-resets on every `CHECKPOINT` / `/compact`).
  - Accounts for system/tool-schema base overhead, JSON escaping, per-step framing, hidden reasoning tokens, and media attachments.
  - Fast even across many `/compact` rounds (~0.3–0.5s).
- **Tiered Visual Alerts (`context_lock.ps1`)**
  - **250 KB (`🔵`)**: Lightweight progress bar notice (0 extra tokens).
  - **500 KB (`🟡`)**: Halfway progress bar notice (0 extra tokens).
  - **680 KB (`🟠`)**: High-visibility warning banner + one-time yellow `> [!WARNING]` callout card + **Windows Toast notification**.
  - **780 KB (`🔴`)**: Automatic **hard brake** (`terminationBehavior: "terminate"`) + persistent Windows Toast (20s cooldown). Always allows `/compact` through.
- **Large Media & Redline File Guard (`file_guard.ps1`)**
  - Blocks `read_file` / `view_file` on binary media files (`pdf`, `png`, `jpg`, `mp4`, etc.) over **250 KB** so a single attachment cannot blow the 1 MB budget.
  - Locks further file reads once context reaches the **780 KB** redline.
- **Zero Dependencies (Windows Native)**
  - Pure Windows PowerShell 5.1 + built-in WinRT `ToastNotificationManager`. No Python, Node.js, or external packages required.
- **Companion Skill (`skills/context-guard/SKILL.md`)**
  - Ask Antigravity directly in chat to inspect your current payload headroom, tune thresholds, or run hook self-tests.

---

## Requirements

- **OS**: Windows 10 / Windows 11 (Windows PowerShell 5.1+)
- **Client**: Google Antigravity (Desktop App, IDE, or CLI supporting `plugins/` and `hooks.json`)

---

## Installation

### Option 1: Git Clone Directly into Antigravity Plugins (Recommended)

```powershell
git clone https://github.com/grandolantow/antigravity-context-guard.git "$env:USERPROFILE\.gemini\config\plugins\antigravity-context-guard"
```

### Option 2: Run the Installer Script

```powershell
git clone https://github.com/grandolantow/antigravity-context-guard.git
cd antigravity-context-guard
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install.ps1
```

Antigravity discovers plugins under `~/.gemini/config/plugins/` automatically (no restart required). You can toggle it on/off anytime from **Customizations → Plugins**.

---

## Configuration

All thresholds and behaviors work out of the box for a **1 MB (1024 KB)** corporate proxy limit.

To customize, copy `config.example.json` to `config.json` inside the installed plugin folder (or inside `$env:PLUGIN_DATA\config.json`):

```json
{
  "proxyLimitKB": 1024,
  "redlineKB": 780,
  "warnKB": 680,
  "milestonesKB": [250, 500, 680],
  "mediaLimitKB": 250,
  "enableToast": true,
  "enableModelWarningCard": true,
  "toastCooldownSeconds": 20,
  "language": "en"
}
```

| Field | Default | Description |
| :--- | :--- | :--- |
| `proxyLimitKB` | `1024` | Your proxy's HTTP POST upload cap in KB. |
| `redlineKB` | `780` | Hard-brake threshold in KB (leaves margin for `/compact`). |
| `warnKB` | `680` | Warning banner + Toast + model `> [!WARNING]` threshold in KB. |
| `milestonesKB` | `[250, 500, 680]` | Progressive milestone thresholds shown once per `/compact` epoch. |
| `mediaLimitKB` | `250` | Max binary/media file size allowed for direct `read_file` / `view_file`. |
| `enableToast` | `true` | Enable native Windows Toast desktop notifications at `warnKB` / `redlineKB`. |
| `enableModelWarningCard` | `true` | Ask the model to render a yellow `> [!WARNING]` card once at `warnKB`. Set `false` for strictly 0-token alerts. |
| `toastCooldownSeconds` | `20` | Minimum seconds between repeated hard-brake Toast notifications. |
| `language` | `"zh"` | Alert message language: `"zh"` (Chinese) or `"en"` (English). |

---

## Verification & Self-Test

Run the built-in test suite to verify UTF-8 BOM integrity, all milestone tiers, hard braking, `/compact` passthrough, media blocking, and `config.json` overrides:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\test_hooks.ps1
```

---

## Repository Structure

```text
antigravity-context-guard/
├── plugin.json                  # Antigravity plugin manifest
├── hooks.json                   # Lifecycle hook registrations (file-guard + context-lock)
├── config.example.json          # Optional user configuration template
├── assets/
│   └── logo.svg                 # Plugin icon
├── hooks/
│   ├── guard_common.ps1         # Transcript parser, payload estimator & config loader
│   ├── file_guard.ps1           # PreToolUse media size cap & redline lock
│   ├── context_lock.ps1         # PreInvocation/PostInvocation alerts & hard brake
│   └── notify_toast.ps1         # Native Windows WinRT Toast notifier
├── skills/
│   └── context-guard/
│       └── SKILL.md             # Companion skill for chat inspection & tuning
└── scripts/
    ├── install.ps1              # One-command Windows installer
    └── test_hooks.ps1           # Automated hook test suite
```

> **Windows PowerShell 5.1 Note:** All `.ps1` files in `hooks/` are saved with **UTF-8 BOM** (`EF BB BF`) so PowerShell 5.1 renders Chinese characters and emojis properly. If you edit them, keep UTF-8 with BOM enabled.

---

## License

[MIT](LICENSE)
