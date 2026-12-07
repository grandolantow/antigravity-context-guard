$ErrorActionPreference = "SilentlyContinue"
[Console]::InputEncoding = [System.Text.Encoding]::UTF8
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$raw = [Console]::In.ReadToEnd()
try {
  $p = $raw | ConvertFrom-Json
} catch {
  Write-Output '{"decision":"allow"}'
  exit 0
}

$hookDir = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $hookDir "guard_common.ps1")
$cfg = Get-GuardConfig -HookDir $hookDir
$isEn = ($cfg.language -eq "en")

$toolName = if ($p.toolCall) { [string]$p.toolCall.name } else { "" }
if ($toolName -ne "read_file" -and $toolName -ne "view_file") {
  Write-Output '{"decision":"allow"}'
  exit 0
}

$argPath = [string]$p.toolCall.args.Path
if (-not $argPath) { $argPath = [string]$p.toolCall.args.AbsolutePath }

# Rule 1: Block direct read of large binary/media files (> mediaLimitKB, default 250 KB)
$MEDIA_LIMIT = [long]($cfg.mediaLimitKB * 1024)
if ($argPath -and ($argPath -match '\.(pdf|png|jpg|jpeg|webp|bmp|gif|tif|tiff|mp4|mov|wav|mp3)$') -and (Test-Path $argPath)) {
  $fLen = (Get-Item $argPath).Length
  if ($fLen -gt $MEDIA_LIMIT) {
    $kb = [math]::Round($fLen / 1024.0, 1)
    $reason = if ($isEn) {
      "[FileGuard] Media file $argPath is ${kb} KB (exceeds the $($cfg.mediaLimitKB) KB safety cap). Reading it directly consumes the proxy's $($cfg.proxyLimitKB) KB POST quota and risks HTTP 403. Extract plain text or compress it locally first."
    } else {
      "[FileGuard] 媒体文件 $argPath 体积为 ${kb} KB（超过 $($cfg.mediaLimitKB) KB 安全上限），直接读取会挤占代理 $($cfg.proxyLimitKB) KB 请求体配额并触发 403。请改用本地脚本提取纯文本或压缩后再读取。"
    }
    @{
      decision = "deny"
      reason   = $reason
    } | ConvertTo-Json -Compress
    exit 0
  }
}

# Rule 2: Block further file reads once context reaches redline (default 780 KB)
$REDLINE_BYTES = [long]($cfg.redlineKB * 1024)
$LIMIT_BYTES   = [long]($cfg.proxyLimitKB * 1024)
$m = Get-GuardMetrics -TranscriptPath ([string]$p.transcriptPath) -ConversationId ([string]$p.conversationId) -Config $cfg
if ($m.estBytes -ge $REDLINE_BYTES) {
  $remKB = [math]::Max(0, [math]::Round(($LIMIT_BYTES - $m.estBytes) / 1024.0, 0))
  $reason = if ($isEn) {
    "[FileGuard] Estimated request payload reached $($m.estKB) KB / $($cfg.proxyLimitKB) KB ($($m.pct)%, ~${remKB} KB left before proxy limit). File reads are locked. Tell the user to send /compact before continuing."
  } else {
    "[FileGuard] 当前对话估算请求体已达 $($m.estKB) KB / $($cfg.proxyLimitKB) KB（$($m.pct)%，距代理上限仅剩约 ${remKB} KB），已锁定禁止继续读取文件。请立刻告知用户发送 /compact 压缩上下文后再继续。"
  }
  @{
    decision = "deny"
    reason   = $reason
  } | ConvertTo-Json -Compress
  exit 0
}

Write-Output '{"decision":"allow"}'
exit 0
