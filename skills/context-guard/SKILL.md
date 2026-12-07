---
name: context-guard
description: Inspect current conversation payload headroom against corporate proxy HTTP 403 upload limits, customize Context Guard thresholds or toast notifications, and run hook self-tests.
---

# Context Guard Companion Skill

Use this skill when the user asks to:
- Check the current conversation's estimated POST payload size, token usage, compact count, or remaining headroom before the auto-brake or proxy upload cap (default 1 MB).
- Adjust Context Guard thresholds (`proxyLimitKB`, `redlineKB`, `warnKB`, `milestonesKB`, `mediaLimitKB`), switch language (`zh` / `en`), or toggle Windows toast notifications / model warning cards.
- Test whether `file-guard`, `context-lock`, or Windows toast notifications are working properly.
- Diagnose why a conversation hit HTTP 403 or why a media file read was blocked.

## Plugin Layout

This skill ships inside the `antigravity-context-guard` plugin (typically installed at `~/.gemini/config/plugins/antigravity-context-guard/`):

- `hooks.json` — Registers `file-guard` (`PreToolUse` on `read_file|view_file`) and `context-lock` (`PreInvocation` and `PostInvocation`).
- `hooks/guard_common.ps1` — Reads `transcript_full.jsonl` (post-compact active epoch only) and estimates outbound HTTP POST payload bytes.
- `hooks/file_guard.ps1` — Blocks reading large media files (> `mediaLimitKB`) and locks file reads once context reaches `redlineKB`.
- `hooks/context_lock.ps1` — Renders tiered progress banners (`250 / 500 / 680 KB`), triggers an optional model `> [!WARNING]` card and Windows toast at `680 KB`, and hard-brakes (`terminationBehavior: "terminate"`) at `780 KB` while always allowing `/compact`.
- `hooks/notify_toast.ps1` — Native Windows WinRT toast notifier (zero external dependencies).
- `config.json` — Optional user override file (create from `config.example.json`).

## 1. Check Current Conversation Usage

Run PowerShell to inspect the current conversation's `transcript_full.jsonl` using `guard_common.ps1`:

```powershell
$pluginDir = "$env:USERPROFILE\.gemini\config\plugins\antigravity-context-guard"
$hookDir   = Join-Path $pluginDir "hooks"
Invoke-Expression (Get-Content -Raw -Encoding UTF8 (Join-Path $hookDir "guard_common.ps1"))
$cfg = Get-GuardConfig -HookDir $hookDir
$m   = Get-GuardMetrics -ConversationId "<CURRENT_CONVERSATION_ID>" -Config $cfg
$m | Select-Object estKB, pct, latestTok, compactCount, activeSteps, hiddenThinkTok, mediaBytes
```

Report back clearly:
- Estimated payload: `estKB / proxyLimitKB` (`pct%`)
- Remaining headroom to `redlineKB` brake line and to `proxyLimitKB` hard cap
- Active steps, latest token count, and number of `/compact` epochs

## 2. Customize Thresholds or Toggles

Create or edit `config.json` in the plugin root (`~/.gemini/config/plugins/antigravity-context-guard/config.json`) — or in `$env:PLUGIN_DATA\config.json` if set. Only keys you want to override are required:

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
  "language": "zh"
}
```

Changes take effect immediately on the next hook invocation (no Antigravity restart needed).

> [!IMPORTANT]
> If you ever edit any `.ps1` script in `hooks/`, you **must** save it with **UTF-8 BOM** (`New-Object System.Text.UTF8Encoding($true)`) so Windows PowerShell 5.1 does not corrupt Chinese characters or emoji symbols.

## 3. Run Self-Tests or Test Toast Notification

Run the bundled verification script:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\.gemini\config\plugins\antigravity-context-guard\scripts\test_hooks.ps1"
```

To fire a live Windows desktop toast test:

```powershell
$t = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("Context Guard Test"))
$b = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("Windows Toast notifications are working!"))
powershell -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\.gemini\config\plugins\antigravity-context-guard\hooks\notify_toast.ps1" -TitleB64 $t -BodyB64 $b
```

## 4. Enable / Disable the Plugin

Remind the user they can toggle `[antigravity-context-guard](customization://antigravity-context-guard)` directly on the Antigravity Customizations page without deleting any files.
