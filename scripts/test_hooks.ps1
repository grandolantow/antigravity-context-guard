$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$pluginRoot = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$hooksDir   = Join-Path $pluginRoot "hooks"
$tempDir    = Join-Path ([System.IO.Path]::GetTempPath()) ("agy_ctx_guard_test_" + [Guid]::NewGuid().ToString("N").Substring(0, 8))
New-Item -ItemType Directory -Force -Path $tempDir | Out-Null

$passed = 0
$failed = 0

function Assert-Test([string]$Name, [bool]$Condition, [string]$Detail = "") {
  if ($Condition) {
    $script:passed++
    Write-Host "[PASS] $Name" -ForegroundColor Green
  } else {
    $script:failed++
    Write-Host "[FAIL] $Name :: $Detail" -ForegroundColor Red
  }
}

function Invoke-HookScript([string]$ScriptRelPath, [string]$JsonInput, [hashtable]$ExtraEnv = @{}) {
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = "powershell.exe"
  $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -File $ScriptRelPath"
  $psi.WorkingDirectory = $pluginRoot
  $psi.RedirectStandardInput  = $true
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError  = $true
  $psi.UseShellExecute = $false
  $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
  $psi.StandardErrorEncoding  = [System.Text.Encoding]::UTF8
  $psi.EnvironmentVariables["CONTEXTLOCK_NO_TOAST"] = "1"
  $psi.EnvironmentVariables["PLUGIN_DATA"] = $tempDir
  foreach ($k in $ExtraEnv.Keys) {
    $psi.EnvironmentVariables[$k] = [string]$ExtraEnv[$k]
  }

  $proc = [System.Diagnostics.Process]::Start($psi)
  $sw = New-Object System.IO.StreamWriter($proc.StandardInput.BaseStream, (New-Object System.Text.UTF8Encoding($false)))
  $sw.Write($JsonInput)
  $sw.Close()

  $out = $proc.StandardOutput.ReadToEnd()
  $err = $proc.StandardError.ReadToEnd()
  $proc.WaitForExit()
  return [PSCustomObject]@{ ExitCode = $proc.ExitCode; StdOut = $out.Trim(); StdErr = $err.Trim() }
}

function New-FakeTranscript([string]$Path, [int]$PayloadKB, [int]$Tokens = 50000) {
  # Subtract ~55 KB base overhead so total estKB lands near PayloadKB
  $bodyBytes = [math]::Max(1024, ($PayloadKB - 56) * 1024)
  $filler = "a" * $bodyBytes
  $lines = @(
    (@{ type = "USER_INPUT"; step_index = 0; content = $filler } | ConvertTo-Json -Compress),
    (@{ type = "PLANNER_RESPONSE"; step_index = 1; content = "ok"; input_tokens = $Tokens; cache_read_tokens = 0; output_tokens = 20 } | ConvertTo-Json -Compress)
  )
  [System.IO.File]::WriteAllLines($Path, $lines, (New-Object System.Text.UTF8Encoding($false)))
}

try {
  # 1. Verify UTF-8 BOM on all hook PowerShell scripts
  foreach ($f in (Get-ChildItem $hooksDir -Filter "*.ps1")) {
    $b = [System.IO.File]::ReadAllBytes($f.FullName)
    $hasBom = ($b.Length -ge 3 -and $b[0] -eq 239 -and $b[1] -eq 187 -and $b[2] -eq 191)
    Assert-Test "UTF-8 BOM check: $($f.Name)" $hasBom "Missing UTF-8 BOM (EF BB BF)"
  }

  # 2. Verify plugin.json and hooks.json parse cleanly
  $pj = Get-Content (Join-Path $pluginRoot "plugin.json") -Raw -Encoding UTF8 | ConvertFrom-Json
  $hj = Get-Content (Join-Path $pluginRoot "hooks.json") -Raw -Encoding UTF8 | ConvertFrom-Json
  Assert-Test "plugin.json valid manifest" ($pj.name -eq "antigravity-context-guard" -and $pj.logo -eq "assets/logo.svg")
  Assert-Test "hooks.json valid definitions" ($null -ne $hj.'file-guard' -and $null -ne $hj.'context-lock')

  $cid = "unit-test-suite"

  # 3. Tier 250 KB info notice
  $t250 = Join-Path $tempDir "t250.jsonl"
  New-FakeTranscript -Path $t250 -PayloadKB 270 -Tokens 60000
  $inp = @{ conversationId = $cid; hookEventName = "PostInvocation"; transcriptPath = $t250; lastUserInput = "hi" } | ConvertTo-Json -Compress
  $res = Invoke-HookScript -ScriptRelPath ".\hooks\context_lock.ps1" -JsonInput $inp
  $obj = $res.StdOut | ConvertFrom-Json
  Assert-Test "ContextLock 250 KB milestone" ($res.ExitCode -eq 0 -and $obj.injectSteps.Count -eq 1 -and $obj.injectSteps[0].errorMessage.userMessage -match "🔵") $res.StdOut

  # 4. Tier 500 KB midpoint notice
  $t500 = Join-Path $tempDir "t500.jsonl"
  New-FakeTranscript -Path $t500 -PayloadKB 520 -Tokens 110000
  $inp = @{ conversationId = $cid; hookEventName = "PostInvocation"; transcriptPath = $t500; lastUserInput = "hi" } | ConvertTo-Json -Compress
  $res = Invoke-HookScript -ScriptRelPath ".\hooks\context_lock.ps1" -JsonInput $inp
  $obj = $res.StdOut | ConvertFrom-Json
  Assert-Test "ContextLock 500 KB milestone" ($res.ExitCode -eq 0 -and $obj.injectSteps.Count -eq 1 -and $obj.injectSteps[0].errorMessage.userMessage -match "🟡") $res.StdOut

  # 5. Tier 680 KB warning + model WARNING callout
  $t680 = Join-Path $tempDir "t680.jsonl"
  New-FakeTranscript -Path $t680 -PayloadKB 700 -Tokens 150000
  $inp = @{ conversationId = $cid; hookEventName = "PostInvocation"; transcriptPath = $t680; lastUserInput = "hi" } | ConvertTo-Json -Compress
  $res = Invoke-HookScript -ScriptRelPath ".\hooks\context_lock.ps1" -JsonInput $inp
  $obj = $res.StdOut | ConvertFrom-Json
  Assert-Test "ContextLock 680 KB warning + model card" ($res.ExitCode -eq 0 -and $obj.injectSteps.Count -eq 2 -and $obj.injectSteps[0].errorMessage.userMessage -match "🟠" -and $obj.injectSteps[1].systemMessage.systemMessage -match "\[!WARNING\]") $res.StdOut

  # 6. Tier 780 KB hard brake
  $t780 = Join-Path $tempDir "t780.jsonl"
  New-FakeTranscript -Path $t780 -PayloadKB 810 -Tokens 180000
  $inp = @{ conversationId = $cid; hookEventName = "PreInvocation"; transcriptPath = $t780; lastUserInput = "continue" } | ConvertTo-Json -Compress
  $res = Invoke-HookScript -ScriptRelPath ".\hooks\context_lock.ps1" -JsonInput $inp
  $obj = $res.StdOut | ConvertFrom-Json
  Assert-Test "ContextLock 780 KB hard brake" ($res.ExitCode -eq 0 -and $obj.terminationBehavior -eq "terminate" -and $obj.injectSteps[0].errorMessage.userMessage -match "🔴") $res.StdOut

  # 7. /compact bypass at >= 780 KB
  $inp = @{ conversationId = $cid; hookEventName = "PreInvocation"; transcriptPath = $t780; lastUserInput = "/compact" } | ConvertTo-Json -Compress
  $res = Invoke-HookScript -ScriptRelPath ".\hooks\context_lock.ps1" -JsonInput $inp
  Assert-Test "ContextLock allows /compact at redline" ($res.ExitCode -eq 0 -and $res.StdOut -eq "{}") $res.StdOut

  # 8. FileGuard blocks > 250 KB media file
  $bigPdf = Join-Path $tempDir "sample.pdf"
  [System.IO.File]::WriteAllBytes($bigPdf, (New-Object byte[] 300000))
  $inp = @{ conversationId = $cid; hookEventName = "PreToolUse"; transcriptPath = $t250; toolCall = @{ name = "read_file"; args = @{ Path = $bigPdf } } } | ConvertTo-Json -Depth 5 -Compress
  $res = Invoke-HookScript -ScriptRelPath ".\hooks\file_guard.ps1" -JsonInput $inp
  $obj = $res.StdOut | ConvertFrom-Json
  Assert-Test "FileGuard denies >250KB media file" ($res.ExitCode -eq 0 -and $obj.decision -eq "deny") $res.StdOut

  # 9. FileGuard blocks text read at redline
  $smallTxt = Join-Path $tempDir "small.txt"
  [System.IO.File]::WriteAllText($smallTxt, "hello")
  $inp = @{ conversationId = $cid; hookEventName = "PreToolUse"; transcriptPath = $t780; toolCall = @{ name = "read_file"; args = @{ Path = $smallTxt } } } | ConvertTo-Json -Depth 5 -Compress
  $res = Invoke-HookScript -ScriptRelPath ".\hooks\file_guard.ps1" -JsonInput $inp
  $obj = $res.StdOut | ConvertFrom-Json
  Assert-Test "FileGuard denies read at redline" ($res.ExitCode -eq 0 -and $obj.decision -eq "deny") $res.StdOut

  # 10. Custom config.json override (English + custom redline 900 KB)
  $cfgOv = @{ redlineKB = 900; warnKB = 800; milestonesKB = @(300, 600, 800); language = "en" } | ConvertTo-Json -Compress
  [System.IO.File]::WriteAllText((Join-Path $tempDir "config.json"), $cfgOv, (New-Object System.Text.UTF8Encoding($false)))
  $inp = @{ conversationId = "unit-test-en"; hookEventName = "PostInvocation"; transcriptPath = $t780; lastUserInput = "hi" } | ConvertTo-Json -Compress
  $res = Invoke-HookScript -ScriptRelPath ".\hooks\context_lock.ps1" -JsonInput $inp
  $obj = $res.StdOut | ConvertFrom-Json
  Assert-Test "Custom config.json override (EN + 900KB redline)" ($res.ExitCode -eq 0 -and $null -eq $obj.terminationBehavior -and $obj.injectSteps[0].errorMessage.userMessage -match "ContextLock Warning") $res.StdOut

  Write-Host ""
  Write-Host "Summary: $passed passed, $failed failed." -ForegroundColor $(if ($failed -eq 0) { "Green" } else { "Red" })
  if ($failed -gt 0) { exit 1 }
} finally {
  Remove-Item -Recurse -Force -ErrorAction SilentlyContinue $tempDir
}
