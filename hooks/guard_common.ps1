function Get-GuardConfig {
  param(
    [string]$HookDir
  )

  $pluginRoot = if ($HookDir) { Split-Path -Parent $HookDir } else { "" }

  $cfg = [ordered]@{
    proxyLimitKB           = 1024
    redlineKB              = 780
    warnKB                 = 680
    milestonesKB           = @(250, 500, 680)
    mediaLimitKB           = 250
    enableToast            = $true
    enableModelWarningCard = $true
    toastCooldownSeconds   = 20
    language               = "zh"
    baseOverheadBytes      = 56320
    perStepOverheadBytes   = 614
    hiddenThinkBytesPerTok = 4.0
    mediaWireFactor        = 0.22
    stateDir               = ""
  }

  $candidates = @()
  if ($pluginRoot) {
    $candidates += (Join-Path $pluginRoot "config.json")
  }
  if ($env:PLUGIN_DATA) {
    $candidates += (Join-Path $env:PLUGIN_DATA "config.json")
  }

  foreach ($cPath in $candidates) {
    if ($cPath -and (Test-Path $cPath)) {
      try {
        $ov = Get-Content $cPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($null -ne $ov.proxyLimitKB)           { $cfg.proxyLimitKB           = [double]$ov.proxyLimitKB }
        if ($null -ne $ov.redlineKB)              { $cfg.redlineKB              = [double]$ov.redlineKB }
        if ($null -ne $ov.warnKB)                 { $cfg.warnKB                 = [double]$ov.warnKB }
        if ($null -ne $ov.milestonesKB)           { $cfg.milestonesKB           = @($ov.milestonesKB | ForEach-Object { [int]$_ } | Sort-Object) }
        if ($null -ne $ov.mediaLimitKB)           { $cfg.mediaLimitKB           = [double]$ov.mediaLimitKB }
        if ($null -ne $ov.enableToast)            { $cfg.enableToast            = [bool]$ov.enableToast }
        if ($null -ne $ov.enableModelWarningCard) { $cfg.enableModelWarningCard = [bool]$ov.enableModelWarningCard }
        if ($null -ne $ov.toastCooldownSeconds)   { $cfg.toastCooldownSeconds   = [int]$ov.toastCooldownSeconds }
        if ($ov.language)                         { $cfg.language               = ([string]$ov.language).ToLower() }
        if ($null -ne $ov.baseOverheadBytes)      { $cfg.baseOverheadBytes      = [long]$ov.baseOverheadBytes }
        if ($null -ne $ov.perStepOverheadBytes)   { $cfg.perStepOverheadBytes   = [long]$ov.perStepOverheadBytes }
        if ($null -ne $ov.hiddenThinkBytesPerTok) { $cfg.hiddenThinkBytesPerTok = [double]$ov.hiddenThinkBytesPerTok }
        if ($null -ne $ov.mediaWireFactor)        { $cfg.mediaWireFactor        = [double]$ov.mediaWireFactor }
      } catch {}
    }
  }

  if ($env:CONTEXTLOCK_NO_TOAST -eq "1") {
    $cfg.enableToast = $false
  }

  if ($env:PLUGIN_DATA) {
    $cfg.stateDir = Join-Path $env:PLUGIN_DATA "state"
  } elseif ($HookDir) {
    $cfg.stateDir = Join-Path $HookDir "state"
  }

  return [PSCustomObject]$cfg
}

function Get-GuardMetrics {
  param(
    [string]$TranscriptPath,
    [string]$ConversationId,
    [object]$Config = $null
  )

  if ($null -eq $Config) {
    $Config = Get-GuardConfig -HookDir ""
  }

  $fullPath = $TranscriptPath
  if ($fullPath -and ($fullPath -match 'transcript\.jsonl$')) {
    $cand = $fullPath -replace 'transcript\.jsonl$', 'transcript_full.jsonl'
    if (Test-Path $cand) { $fullPath = $cand }
  }
  if ((-not $fullPath -or -not (Test-Path $fullPath)) -and $ConversationId) {
    foreach ($flavor in @("antigravity", "antigravity-cli", "antigravity-ide")) {
      $fb = Join-Path $env:USERPROFILE ".gemini\$flavor\brain\$ConversationId\.system_generated\logs\transcript_full.jsonl"
      if (Test-Path $fb) { $fullPath = $fb; break }
    }
  }

  $activeTextBytes = [long]0
  $activeSteps = 0
  $planRawBytes = [long]0
  $sumOutTok = [long]0
  $mediaBytes = [long]0
  $latestTok = [long]0
  $compactCount = 0
  $resetIdx = -1
  $resetIsCheckpoint = $false
  $resetStepIdx = -1

  if ($fullPath -and (Test-Path $fullPath)) {
    $lines = [System.IO.File]::ReadAllLines($fullPath, [System.Text.Encoding]::UTF8)
    $parsed = New-Object System.Collections.Generic.List[object]
    $lastPlanTok = [long]0

    for ($i = 0; $i -lt $lines.Length; $i++) {
      $line = $lines[$i]
      if (-not $line) { $parsed.Add($null); continue }
      $o = $null
      try { $o = $line | ConvertFrom-Json } catch { $parsed.Add($null); continue }
      $parsed.Add($o)

      $t = [string]$o.type
      # Only trust real runtime compaction step types (never raw USER_INPUT text)
      if ($t -match 'COMPACT|CHECKPOINT') {
        $compactCount++
        $resetIdx = $i
        $resetIsCheckpoint = $true
        $resetStepIdx = if ($null -ne $o.step_index) { [int]$o.step_index } else { -1 }
        $lastPlanTok = 0
        $latestTok = 0
        continue
      }

      if ($t -eq 'PLANNER_RESPONSE') {
        $inT = if ($o.input_tokens) { [long]$o.input_tokens } else { 0 }
        $caT = if ($o.cache_read_tokens) { [long]$o.cache_read_tokens } else { 0 }
        $tot = $inT + $caT
        if ($tot -gt 0) {
          # Ground-truth detection: sudden >= 35% and >= 20K token drop indicates actual compaction
          if ($lastPlanTok -ge 40000 -and $tot -le ($lastPlanTok * 0.65) -and ($lastPlanTok - $tot) -ge 20000) {
            $compactCount++
            $resetIdx = $i - 1
            $resetIsCheckpoint = $false
            $resetStepIdx = if ($null -ne $o.step_index) { [int]$o.step_index } else { -1 }
          }
          $lastPlanTok = $tot
          $latestTok = $tot
        }
      }
    }

    # Only count media files from the active (post-compact) epoch
    $mDir = Join-Path (Split-Path -Parent $fullPath) "media"
    if (Test-Path $mDir) {
      foreach ($mf in (Get-ChildItem $mDir -File -ErrorAction SilentlyContinue)) {
        if ($resetStepIdx -ge 0 -and $mf.Name -match '^step_(\d+)_') {
          if ([int]$Matches[1] -lt $resetStepIdx) { continue }
        }
        $mediaBytes += [long]$mf.Length
      }
    }

    # Include the CHECKPOINT step's own summary text in the active epoch
    $startIdx = if ($resetIdx -lt 0) { 0 } elseif ($resetIsCheckpoint) { $resetIdx } else { $resetIdx + 1 }

    for ($i = $startIdx; $i -lt $parsed.Count; $i++) {
      $o = $parsed[$i]
      if ($null -eq $o) { continue }
      $activeSteps++

      $stepRawBytes = [long]0
      if ($o.content) {
        $s = [string]$o.content
        $rawLen = [System.Text.Encoding]::UTF8.GetByteCount($s)
        $stepRawBytes += $rawLen
        # Account for JSON string escaping overhead (newlines, quotes, backslashes, <, >, &)
        $escLen = [System.Text.Encoding]::UTF8.GetByteCount(($s | ConvertTo-Json -Compress))
        $activeTextBytes += $escLen
      }
      if ($o.tool_calls) {
        $tcJson = $o.tool_calls | ConvertTo-Json -Compress -Depth 8
        $tcLen = [System.Text.Encoding]::UTF8.GetByteCount($tcJson)
        $stepRawBytes += $tcLen
        $activeTextBytes += $tcLen
      }

      if ([string]$o.type -eq 'PLANNER_RESPONSE') {
        $planRawBytes += $stepRawBytes
        if ($o.output_tokens) {
          $sumOutTok += [long]$o.output_tokens
        }
      }
    }
  }

  # Empirically calibrated payload model for corporate HTTP proxy upload caps (default 1 MB):
  # - Base overhead: ~55 KB (system prompt + tool schemas + top-level JSON envelope)
  # - Per-step framing: ~0.6 KB/step (role/parts/metadata JSON wrappers)
  # - Hidden reasoning payload: reasoning models re-send thoughts + thoughtSignature
  #   (~4.0 B per hidden output token beyond visible reply/tool_calls text)
  # - Media wire factor: ~0.22 of raw local media attachment size
  $baseBytes = [long]$Config.baseOverheadBytes
  $stepOverheadBytes = [long]($activeSteps * [long]$Config.perStepOverheadBytes)
  $visPlanTok = [long][math]::Floor($planRawBytes / 3.5)
  $hiddenThinkTok = [long][math]::Max(0, $sumOutTok - $visPlanTok)
  $hiddenThinkBytes = [long][math]::Round($hiddenThinkTok * [double]$Config.hiddenThinkBytesPerTok)
  $mediaWireBytes = [long][math]::Round($mediaBytes * [double]$Config.mediaWireFactor)

  $proxyLimitBytes = [double]($Config.proxyLimitKB * 1024.0)
  if ($proxyLimitBytes -le 0) { $proxyLimitBytes = 1048576.0 }

  $estBytes = $baseBytes + $activeTextBytes + $stepOverheadBytes + $hiddenThinkBytes + $mediaWireBytes
  $estKB = [math]::Round($estBytes / 1024.0, 1)
  $pct = [math]::Round(($estBytes / $proxyLimitBytes) * 100.0, 0)

  return [PSCustomObject]@{
    fullPath          = $fullPath
    activeSteps       = $activeSteps
    activeTextBytes   = $activeTextBytes
    stepOverheadBytes = $stepOverheadBytes
    hiddenThinkTok    = $hiddenThinkTok
    hiddenThinkBytes  = $hiddenThinkBytes
    mediaBytes        = $mediaBytes
    mediaWireBytes    = $mediaWireBytes
    estBytes          = $estBytes
    estKB             = $estKB
    pct               = $pct
    latestTok         = $latestTok
    compactCount      = $compactCount
    resetIdx          = $resetIdx
  }
}
