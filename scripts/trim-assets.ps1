<#
.SYNOPSIS
  Strip non-target-platform adb/scrcpy binaries from a Flutter build bundle.

.DESCRIPTION
  pubspec.yaml declares "assets/" recursively, so the linux and macOS adb/scrcpy
  binaries are bundled into every build - including the Windows one, where they
  are never used. For the Windows bundle that is ~80 MB raw / ~30 MB zipped.

  This script keeps only the target platform's folder under
  <ReleaseDir>\data\flutter_assets\assets\exec and deletes the rest. It touches
  build output only: the repo, pubspec.yaml and the other platforms' builds are
  untouched, and flutter run / flutter build still work as before.

  The deletion is in-place, so a bundle is one-platform afterwards. To ship a
  full cross-platform bundle again either rebuild, or have release.ps1 skip this
  step with -KeepAllPlatforms.

.PARAMETER Platform
  Target platform to KEEP: win | linux | mac-aarch64 | mac-x86_64.

.PARAMETER ReleaseDir
  Build output directory. Default: <repo>\build\windows\x64\runner\Release
  macOS callers should pass their own bundle path, e.g.
    "build\macos\Build\Products\Release\adb_tools.app\Contents\Frameworks\
     App.framework\Versions\A\Resources\flutter_assets"

.EXAMPLE
  ./scripts/trim-assets.ps1 -Platform win

.EXAMPLE
  ./scripts/trim-assets.ps1 -Platform mac-aarch64 -ReleaseDir "D:\tmp\flutter_assets"
#>

param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('win', 'linux', 'mac-aarch64', 'mac-x86_64')]
    [string]$Platform,

    [string]$ReleaseDir
)

$ErrorActionPreference = 'Stop'

function Get-DirSizeMB {
    param([string]$p)
    $sum = (Get-ChildItem $p -Recurse -File | Measure-Object Length -Sum).Sum
    if (-not $sum) { return 0 }
    return [math]::Round($sum / 1MB, 1)
}

if (-not $ReleaseDir) {
    $repoRoot   = Resolve-Path (Join-Path $PSScriptRoot '..')
    $ReleaseDir = Join-Path $repoRoot 'build\windows\x64\runner\Release'
}

$execDir = Join-Path $ReleaseDir 'data\flutter_assets\assets\exec'
if (-not (Test-Path $execDir)) {
    throw "exec dir not found: $execDir (build the app first, or pass -ReleaseDir)"
}

# Validate the keep-target BEFORE deleting anything.
$keepDir = Join-Path $execDir $Platform
if (-not (Test-Path $keepDir)) {
    $have = (Get-ChildItem $execDir -Directory | ForEach-Object { $_.Name }) -join ', '
    throw "target platform '$Platform' not found in $execDir (available: $have)"
}

$keptMB = Get-DirSizeMB $keepDir
$removed = @()
$removedMB = 0

foreach ($d in Get-ChildItem $execDir -Directory) {
    if ($d.Name -eq $Platform) { continue }
    $mb = Get-DirSizeMB $d.FullName
    Remove-Item $d.FullName -Recurse -Force
    $removed += "$($d.Name) ($mb MB)"
    $removedMB += $mb
}

if ($removed.Count -eq 0) {
    Write-Host "    exec: only $Platform present, nothing to trim" -ForegroundColor Green
} else {
    $removedText = $removed -join ', '
    $line = "    exec: kept $Platform ($keptMB MB), removed $($removed.Count) dir(s) - $removedText - $([math]::Round($removedMB,1)) MB total"
    Write-Host $line -ForegroundColor Green
}