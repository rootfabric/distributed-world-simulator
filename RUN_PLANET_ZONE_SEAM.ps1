# Planet-zone seam scenario (r1): universe server + Earth surface patch server.
# Two graphical clients observe the player crossing the patch boundary four
# times with items placed on both sides of the seam.
#
# Usage:
#   .\RUN_PLANET_ZONE_SEAM.ps1                              # fast run
#   .\RUN_PLANET_ZONE_SEAM.ps1 -Observe -StepMs 800         # watchable windows
#
# Requires Godot 4.7.1.stable.double.custom_build.a13da4feb at $env:GODOT_BIN
# (default C:\Godot\godot\bin\godot.windows.editor.double.x86_64.console.exe).

param(
    [string]$GodotPath = "",
    [switch]$Observe,
    [ValidateRange(100, 5000)]
    [int]$StepMs = 800
)

$ErrorActionPreference = "Stop"
$Root = $PSScriptRoot
$ExpectedVersion = "4.7.1.stable.double.custom_build.a13da4feb"

if ([string]::IsNullOrWhiteSpace($GodotPath)) {
    if (-not [string]::IsNullOrWhiteSpace($env:GODOT_BIN)) { $GodotPath = $env:GODOT_BIN }
    elseif (-not [string]::IsNullOrWhiteSpace($env:GODOT)) { $GodotPath = $env:GODOT }
    else { $GodotPath = "C:\Godot\godot\bin\godot.windows.editor.double.x86_64.console.exe" }
}
if (-not (Test-Path $GodotPath)) {
    Write-Output "PZ_SEAM_GODOT_NOT_FOUND: $GodotPath"
    exit 2
}
$ActualVersion = (& $GodotPath --version | Select-Object -First 1).Trim()
if ($ActualVersion -ne $ExpectedVersion) {
    Write-Output "PZ_SEAM_GODOT_VERSION_MISMATCH: expected=$ExpectedVersion actual=$ActualVersion"
    exit 3
}
$TestedHead = git -C $Root rev-parse HEAD
if (-not $TestedHead) {
    Write-Output "PZ_SEAM_GIT_HEAD_UNAVAILABLE"
    exit 4
}
Write-Output "PZ_SEAM_GODOT_VERSION=$ActualVersion"
Write-Output "PZ_SEAM_TESTED_HEAD=$TestedHead"
Write-Output "PZ_SEAM_OBSERVE=$($Observe.IsPresent) STEP_MS=$StepMs"

$env:BREAKPOINT_RUNTIME_DISABLED = "1"
if ($Observe) { $env:DWS_PZ_STEP_MS = $StepMs.ToString() } else { $env:DWS_PZ_STEP_MS = "0" }

& $GodotPath --headless --path $Root --script res://tests/runtime/test_planet_zone_seam_processes.gd
$ExitCode = $LASTEXITCODE

Remove-Item Env:DWS_PZ_STEP_MS -ErrorAction SilentlyContinue
if ($ExitCode -ne 0) {
    Write-Output "PZ_SEAM_FAIL head=$TestedHead"
    exit $ExitCode
}
Write-Output "PZ_SEAM_PASS head=$TestedHead godot=$ActualVersion"
Write-Output "PZ_SEAM_ARTIFACTS=$Root\artifacts\test-results"
exit 0
