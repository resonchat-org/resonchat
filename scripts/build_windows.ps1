# Copyright (C) 2026 ResonChat contributors.
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# Build the Windows x86_64 installer and self-extracting EXE from one Flutter release tree.
#
# Usage (from repo root, on Windows):
#   .\scripts\build_windows.ps1              # flutter build + setup.exe + portable.exe
#   .\scripts\build_windows.ps1 -SkipBuild   # pack an existing Release tree
#   .\scripts\build_windows.ps1 -PortableOnly # skip Inno Setup
#
# Requires: Visual Studio C++ desktop toolchain, NSIS 3, Inno Setup 6 (unless -PortableOnly).
#
# Output:
#   app/build/windows/installer/resonchat-<version>-x86_64-setup.exe
#   app/build/windows/installer/resonchat-<version>-x86_64-portable.exe

[CmdletBinding()]
param(
  [switch]$SkipBuild,
  [string]$Version = "",
  [switch]$PortableOnly
)

$ErrorActionPreference = "Stop"

$Here = Split-Path -Parent $MyInvocation.MyCommand.Path
$App = (Resolve-Path (Join-Path $Here "..\app")).Path
Set-Location $App

function Get-AppVersion {
  param([string]$Fallback)
  if ($Fallback) { return $Fallback }
  if ($env:RESONCHAT_BUILD_NAME) { return $env:RESONCHAT_BUILD_NAME.Trim() }
  $line = Get-Content -Path (Join-Path $App "pubspec.yaml") |
    Where-Object { $_ -match '^version:\s*' } |
    Select-Object -First 1
  if (-not $line) { throw "could not read version from pubspec.yaml" }
  $v = ($line -replace '^version:\s*', '' -replace '\+.*$', '').Trim()
  if (-not $v) { throw "empty version in pubspec.yaml" }
  return $v
}

function Find-PackagingTool {
  param([string]$Folder, [string]$Executable)
  foreach ($Root in @(${env:ProgramFiles(x86)}, $env:ProgramFiles)) {
    $Path = Join-Path $Root "$Folder\$Executable"
    if (Test-Path -LiteralPath $Path -PathType Leaf) { return $Path }
  }
  return (Get-Command $Executable -CommandType Application -ErrorAction Stop).Source
}

$Ver = Get-AppVersion -Fallback $Version
$ReleaseDir = Join-Path $App "build\windows\x64\runner\Release"
$Iss = Join-Path $App "windows\packaging\resonchat.iss"
$InstallerDir = Join-Path $App "build\windows\installer"
$SetupExe = Join-Path $InstallerDir "resonchat-$Ver-x86_64-setup.exe"

if (-not $SkipBuild) {
  python tool/generate_emoji.py
  if ($LASTEXITCODE -ne 0) {
    throw "Emoji catalogue generation failed with exit $LASTEXITCODE"
  }
  Write-Host "==> flutter build windows --release"
  flutter config --enable-windows-desktop | Out-Null
  $FlutterArgs = @("build", "windows", "--release")
  if ($env:RESONCHAT_BUILD_NAME) {
    $FlutterArgs += "--build-name=$($env:RESONCHAT_BUILD_NAME)"
  }
  if ($env:RESONCHAT_BUILD_NUMBER) {
    $FlutterArgs += "--build-number=$($env:RESONCHAT_BUILD_NUMBER)"
  }
  & flutter @FlutterArgs
  if ($LASTEXITCODE -ne 0) {
    throw "flutter build windows failed with exit $LASTEXITCODE"
  }
}

if (-not (Test-Path (Join-Path $ReleaseDir "resonchat.exe"))) {
  throw "missing $ReleaseDir\resonchat.exe — run without -SkipBuild first"
}
New-Item -ItemType Directory -Force -Path $InstallerDir | Out-Null
$PortableExe = Join-Path $InstallerDir "resonchat-$Ver-x86_64-portable.exe"
$Nsi = Join-Path $App "windows\packaging\portable.nsi"
$MakeNsis = Find-PackagingTool "NSIS" "makensis.exe"

Write-Host "==> NSIS → $PortableExe"
& $MakeNsis /INPUTCHARSET UTF8 "/DRELEASE_DIR=$ReleaseDir" "/DOUTPUT_EXE=$PortableExe" $Nsi
if ($LASTEXITCODE -ne 0) { throw "NSIS failed with exit $LASTEXITCODE" }
if (-not (Test-Path $PortableExe)) { throw "portable package not produced: $PortableExe" }
if ($PortableOnly) { return }

if (-not (Test-Path $Iss)) { throw "missing Inno script: $Iss" }

$iscc = Find-PackagingTool "Inno Setup 6" "ISCC.exe"

Write-Host "==> Inno Setup → $SetupExe"
& $iscc $Iss "/DMyAppVersion=$Ver"
if ($LASTEXITCODE -ne 0) { throw "ISCC failed with exit $LASTEXITCODE" }
if (-not (Test-Path $SetupExe)) { throw "installer not produced: $SetupExe" }

Write-Host "done."
Write-Host "  setup: $SetupExe"
Write-Host "  portable: $PortableExe"
