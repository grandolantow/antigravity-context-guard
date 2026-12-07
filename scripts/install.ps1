param(
  [string]$TargetDir = (Join-Path $env:USERPROFILE ".gemini\config\plugins\antigravity-context-guard"),
  [switch]$Force
)

$ErrorActionPreference = "Stop"
$sourceRoot = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)

Write-Host "Installing antigravity-context-guard..." -ForegroundColor Cyan
Write-Host "  Source: $sourceRoot"
Write-Host "  Target: $TargetDir"

New-Item -ItemType Directory -Force -Path $TargetDir | Out-Null

# Preserve existing user config.json and hooks\state if upgrading
$backupConfig = $null
$existingConfigPath = Join-Path $TargetDir "config.json"
if ((Test-Path $existingConfigPath) -and -not $Force) {
  $backupConfig = Get-Content $existingConfigPath -Raw -Encoding UTF8
}

$copyItems = @(
  "plugin.json",
  "hooks.json",
  "config.example.json",
  "LICENSE",
  "README.md",
  "README.zh-CN.md",
  "assets",
  "hooks",
  "skills",
  "scripts"
)

foreach ($item in $copyItems) {
  $src = Join-Path $sourceRoot $item
  $dst = Join-Path $TargetDir $item
  if (-not (Test-Path $src)) { continue }

  if (Test-Path $src -PathType Container) {
    New-Item -ItemType Directory -Force -Path $dst | Out-Null
    Get-ChildItem -Path $src -Force | Where-Object { $_.Name -ne "state" } | ForEach-Object {
      Copy-Item -Path $_.FullName -Destination $dst -Recurse -Force
    }
  } else {
    Copy-Item -Path $src -Destination $dst -Force
  }
}

if ($null -ne $backupConfig) {
  [System.IO.File]::WriteAllText($existingConfigPath, $backupConfig, (New-Object System.Text.UTF8Encoding($false)))
  Write-Host "  Preserved existing config.json" -ForegroundColor Yellow
}

Write-Host ""
Write-Host "Installed successfully!" -ForegroundColor Green
Write-Host "Next steps:"
Write-Host "  1. Open Antigravity -> Customizations -> Plugins to verify 'Context Guard (Anti-403)' is enabled."
Write-Host "  2. (Optional) Copy config.example.json to config.json inside the plugin folder to tune limits."
Write-Host "  3. Run self-tests: powershell -NoProfile -ExecutionPolicy Bypass -File `"$TargetDir\scripts\test_hooks.ps1`""
