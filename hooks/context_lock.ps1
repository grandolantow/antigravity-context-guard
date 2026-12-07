$ErrorActionPreference = "SilentlyContinue"
[Console]::InputEncoding = [System.Text.Encoding]::UTF8
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$raw = [Console]::In.ReadToEnd()
try {
  $p = $raw | ConvertFrom-Json
} catch {
  Write-Output '{}'
  exit 0
}

$hookDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$cid = [string]$p.conversationId
$ev  = [string]$p.hookEventName
$lui = [string]$p.lastUserInput

# Always allow /compact itself so the user can compact cleanly!
if ($ev -eq "PreInvocation" -and $lui -match '^\s*/compact\b') {
  Write-Output '{}'
  exit 0
}

. (Join-Path $hookDir "guard_common.ps1")
$cfg  = Get-GuardConfig -HookDir $hookDir
$isEn = ($cfg.language -eq "en")
$m    = Get-GuardMetrics -TranscriptPath ([string]$p.transcriptPath) -ConversationId $cid -Config $cfg

$LIMIT_KB      = [int]$cfg.proxyLimitKB
$LIMIT_BYTES   = [long]($cfg.proxyLimitKB * 1024)
$REDLINE_KB    = [int]$cfg.redlineKB
$REDLINE_BYTES = [long]($cfg.redlineKB * 1024)
$WARN_KB       = [int]$cfg.warnKB
$MILESTONES_KB = @($cfg.milestonesKB)
$MID_KB        = if ($MILESTONES_KB.Count -ge 2) { [int]$MILESTONES_KB[$MILESTONES_KB.Count - 2] } else { [int][math]::Round($LIMIT_KB * 0.5) }

$tokStr    = if ($m.latestTok -gt 0) { "$([math]::Round($m.latestTok / 1000.0, 1))K" } else { "-" }
$remRedKB  = [math]::Max(0, [math]::Round(($REDLINE_BYTES - $m.estBytes) / 1024.0, 0))
$remLimKB  = [math]::Max(0, [math]::Round(($LIMIT_BYTES - $m.estBytes) / 1024.0, 0))
$epochNote = if ($m.compactCount -gt 0) {
  if ($isEn) { " (after compact #$($m.compactCount))" } else { "（第 $($m.compactCount) 次压缩后）" }
} else { "" }
$bt = [char]96

function Build-ProgressBar([int]$pct, [string]$fillBlock) {
  $filled = [math]::Min(10, [math]::Max(1, [int][math]::Round($pct / 10.0)))
  $empty  = 10 - $filled
  return ($fillBlock * $filled) + ("⬜" * $empty)
}

function Send-DesktopToast([string]$title, [string]$body, [switch]$long) {
  if (-not $cfg.enableToast) { return }
  if ($cid -and $cid -match '^unit-test-') { return }
  $toastScript = Join-Path $hookDir "notify_toast.ps1"
  if (-not (Test-Path $toastScript)) { return }
  try {
    $tB64 = [System.Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($title))
    $bB64 = [System.Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($body))
    $argList = @(
      "-NoProfile", "-ExecutionPolicy", "Bypass", "-WindowStyle", "Hidden",
      "-File", $toastScript,
      "-TitleB64", $tB64,
      "-BodyB64",  $bB64
    )
    if ($long) { $argList += "-Long" }
    Start-Process -FilePath "powershell.exe" -ArgumentList $argList -WindowStyle Hidden | Out-Null
  } catch {}
}

# Load per-conversation state
$stateDir    = $cfg.stateDir
$stateFile   = if ($cid -and $stateDir) { Join-Path $stateDir "$cid.json" } else { "" }
$lastCompact = -1
$lastShownKB = 0
$lastBrakeTs = 0
if ($stateFile -and (Test-Path $stateFile)) {
  try {
    $st = Get-Content $stateFile -Raw -Encoding UTF8 | ConvertFrom-Json
    $lastCompact = [int]$st.compactCount
    $lastShownKB = [int]$st.lastShownKB
    if ($null -ne $st.lastBrakeTs) { $lastBrakeTs = [long]$st.lastBrakeTs }
  } catch {}
}
if ($m.compactCount -ne $lastCompact) {
  $lastCompact = $m.compactCount
  $lastShownKB = 0
  $lastBrakeTs = 0
}

function Save-State([int]$cp, [int]$shownKB, [long]$brakeTs) {
  if (-not $stateFile) { return }
  New-Item -ItemType Directory -Force -Path $stateDir | Out-Null
  $obj = @{ compactCount = $cp; lastShownKB = $shownKB; lastBrakeTs = $brakeTs } | ConvertTo-Json -Compress
  [System.IO.File]::WriteAllText($stateFile, $obj, (New-Object System.Text.UTF8Encoding($false)))
}

# 1. Hard brake at >= redlineKB (default 780 KB)
if ($m.estBytes -ge $REDLINE_BYTES) {
  $bar = Build-ProgressBar -pct $m.pct -fillBlock "🟥"
  $msg = if ($isEn) {
    @(
      "🔴 ━━━━━━━━ 🛑 ContextLock Hard Brake (Anti-403)${epochNote} ━━━━━━━━"
      "${bar}  **$($m.estKB) KB / ${LIMIT_KB} KB** ($($m.pct)%) | Tokens: ${tokStr} | ~**${remLimKB} KB** left before proxy cap"
      "👉 Request paused to keep enough headroom for ${bt}/compact${bt} — send ${bt}/compact${bt} now, then continue!"
      "🔴 ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    ) -join "`n"
  } else {
    @(
      "🔴 ━━━━━━━━ 🛑 ContextLock 已自动刹车（防 403）${epochNote} ━━━━━━━━"
      "${bar}  **$($m.estKB) KB / ${LIMIT_KB} KB**（$($m.pct)%）｜Token：${tokStr}｜距代理上限仅剩约 **${remLimKB} KB**"
      "👉 为确保 ${bt}/compact${bt} 自身能顺利发出，已自动暂停本次请求——请直接发送 ${bt}/compact${bt} 压缩后继续！"
      "🔴 ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    ) -join "`n"
  }

  $nowTs = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
  if (($nowTs - $lastBrakeTs) -ge [int]$cfg.toastCooldownSeconds) {
    Save-State -cp $lastCompact -shownKB $lastShownKB -brakeTs $nowTs
    if ($isEn) {
      Send-DesktopToast `
        -title "🛑 Antigravity Auto-Braked ($($m.estKB) KB / ${LIMIT_KB} KB)" `
        -body  "Context reached $($m.pct)% (~${remLimKB} KB left). Paused to prevent HTTP 403 — send /compact to continue!" `
        -long
    } else {
      Send-DesktopToast `
        -title "🛑 Antigravity 已自动刹车（$($m.estKB) KB / ${LIMIT_KB} KB）" `
        -body  "上下文已达 $($m.pct)%（距代理上限仅剩 ${remLimKB} KB），已暂停防 403。请回窗口发送 /compact 压缩后继续！" `
        -long
    }
  }

  @{
    injectSteps = @(
      @{
        errorMessage = @{
          userMessage = $msg
        }
      }
    )
    terminationBehavior = "terminate"
  } | ConvertTo-Json -Depth 6 -Compress
  exit 0
}

# 2. Milestone notices (default 250 / 500 / 680 KB)
if ($cid) {
  $hitKB = 0
  foreach ($ms in $MILESTONES_KB) {
    if ($m.estKB -ge $ms -and $ms -gt $lastShownKB) {
      $hitKB = $ms
    }
  }

  if ($hitKB -gt 0) {
    Save-State -cp $lastCompact -shownKB $hitKB -brakeTs $lastBrakeTs

    $steps = @()

    if ($hitKB -ge $WARN_KB) {
      $bar = Build-ProgressBar -pct $m.pct -fillBlock "🟧"
      $md = if ($isEn) {
        @(
          "🟠 ━━━━━━━━ ⚠️ ContextLock Warning${epochNote} ━━━━━━━━"
          "${bar}  **$($m.estKB) KB / ${LIMIT_KB} KB** ($($m.pct)%) | Tokens: ${tokStr} | ~**${remRedKB} KB** before ${REDLINE_KB} KB brake"
          "👉 Approaching the ${REDLINE_KB} KB brake line. Run ${bt}/compact${bt} right after this turn!"
          "🟠 ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
        ) -join "`n"
      } else {
        @(
          "🟠 ━━━━━━━━ ⚠️ ContextLock 预警${epochNote} ━━━━━━━━"
          "${bar}  **$($m.estKB) KB / ${LIMIT_KB} KB**（$($m.pct)%）｜Token：${tokStr}｜距 ${REDLINE_KB} KB 刹车线仅剩约 **${remRedKB} KB**"
          "👉 接近 ${REDLINE_KB} KB 刹车线，建议本轮结束后立即发送 ${bt}/compact${bt} 压缩上下文！"
          "🟠 ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
        ) -join "`n"
      }

      $steps += @{
        errorMessage = @{
          userMessage = $md
        }
      }

      if ($cfg.enableModelWarningCard) {
        $sysPrompt = if ($isEn) {
          @(
            "[ContextLock ${WARN_KB}KB Warning] Estimated payload reached $($m.estKB) KB / ${LIMIT_KB} KB ($($m.pct)%, ~${tokStr} tokens), with ~${remRedKB} KB left before the ${REDLINE_KB} KB auto-brake."
            "At the very top of your reply (this turn only, do not repeat), output the following GitHub Alert warning block verbatim, then answer the user normally:"
            "> [!WARNING]"
            "> **ContextLock Warning${epochNote}**: Estimated payload is **$($m.estKB) KB / ${LIMIT_KB} KB ($($m.pct)%)** (Tokens: ${tokStr}), ~**${remRedKB} KB** left before the ${REDLINE_KB} KB auto-brake. Send ${bt}/compact${bt} right after this turn!"
          ) -join "`n"
        } else {
          @(
            "[ContextLock ${WARN_KB}KB 预警] 当前估算请求体已达 $($m.estKB) KB / ${LIMIT_KB} KB（$($m.pct)%，Token 约 ${tokStr}），距 ${REDLINE_KB} KB 自动刹车仅剩约 ${remRedKB} KB。"
            "请在本次给用户的回复最开头（仅此一次，不要重复），原样输出以下 GitHub Alert 黄色警告卡片，然后再正常回答用户："
            "> [!WARNING]"
            "> **ContextLock 上下文预警${epochNote}**：当前估算请求体已达 **$($m.estKB) KB / ${LIMIT_KB} KB（$($m.pct)%）**（Token：${tokStr}），距 ${REDLINE_KB} KB 自动刹车仅剩约 **${remRedKB} KB**。建议本轮结束后立即发送 ${bt}/compact${bt} 压缩上下文！"
          ) -join "`n"
        }

        $steps += @{
          systemMessage = @{
            systemMessage = $sysPrompt
          }
        }
      }

      if ($isEn) {
        Send-DesktopToast `
          -title "⚠️ Antigravity Context Warning ($($m.estKB) KB / ${LIMIT_KB} KB)" `
          -body  "Reached $($m.pct)% (~${remRedKB} KB before ${REDLINE_KB} KB brake). Consider sending /compact after this turn."
      } else {
        Send-DesktopToast `
          -title "⚠️ Antigravity 上下文预警（$($m.estKB) KB / ${LIMIT_KB} KB）" `
          -body  "已达 $($m.pct)%（距 ${REDLINE_KB} KB 刹车线仅剩 ${remRedKB} KB），建议本轮结束后发送 /compact 压缩。"
      }
    } elseif ($hitKB -ge $MID_KB) {
      $bar = Build-ProgressBar -pct $m.pct -fillBlock "🟨"
      $md = if ($isEn) {
        @(
          "🟡 ━━━━━━━━ 📊 ContextLock (Past Halfway)${epochNote} ━━━━━━━━"
          "${bar}  **$($m.estKB) KB / ${LIMIT_KB} KB** ($($m.pct)%) | Tokens: ${tokStr} | ~**${remRedKB} KB** before ${REDLINE_KB} KB brake"
        ) -join "`n"
      } else {
        @(
          "🟡 ━━━━━━━━ 📊 ContextLock（上下文已过半）${epochNote} ━━━━━━━━"
          "${bar}  **$($m.estKB) KB / ${LIMIT_KB} KB**（$($m.pct)%）｜Token：${tokStr}｜距 ${REDLINE_KB} KB 刹车线还剩约 **${remRedKB} KB**"
        ) -join "`n"
      }

      $steps += @{
        errorMessage = @{
          userMessage = $md
        }
      }
    } else {
      $bar = Build-ProgressBar -pct $m.pct -fillBlock "🟦"
      $md = if ($isEn) {
        @(
          "🔵 ━━━━━━━━ 📊 ContextLock${epochNote} ━━━━━━━━"
          "${bar}  **$($m.estKB) KB / ${LIMIT_KB} KB** ($($m.pct)%) | Tokens: ${tokStr} | ~**${remRedKB} KB** before ${REDLINE_KB} KB brake"
        ) -join "`n"
      } else {
        @(
          "🔵 ━━━━━━━━ 📊 ContextLock${epochNote} ━━━━━━━━"
          "${bar}  **$($m.estKB) KB / ${LIMIT_KB} KB**（$($m.pct)%）｜Token：${tokStr}｜距 ${REDLINE_KB} KB 刹车线还剩约 **${remRedKB} KB**"
        ) -join "`n"
      }

      $steps += @{
        errorMessage = @{
          userMessage = $md
        }
      }
    }

    @{
      injectSteps = $steps
    } | ConvertTo-Json -Depth 6 -Compress
    exit 0
  }
}

Write-Output '{}'
exit 0
