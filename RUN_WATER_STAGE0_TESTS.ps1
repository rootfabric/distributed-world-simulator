# Stage 0 water core acceptance tests launcher (canonical double-precision Godot, headless).
# Writes logs and JSON report OUTSIDE git to artifacts/water-r1-stage0.
[CmdletBinding()]
param(
    [string]$ArtifactsDir = "C:\distributed-world-simulator\artifacts\water-r1-stage0"
)
$ErrorActionPreference = "Stop"
$Root = $PSScriptRoot
$GodotBin = "C:\Godot\godot\bin\godot.windows.editor.double.x86_64.console.exe"
if (-not (Test-Path $GodotBin)) {
    Write-Error "Godot console double binary not found: $GodotBin"
    exit 2
}

$LogDir = Join-Path $ArtifactsDir "logs"
$ReportDir = Join-Path $ArtifactsDir "reports"
New-Item -ItemType Directory -Force -Path $LogDir, $ReportDir | Out-Null
$GodotLog = Join-Path $LogDir "test_water_stage0.godot.log"
$StdOutLog = Join-Path $LogDir "test_water_stage0.stdout.log"
$StdErrLog = Join-Path $LogDir "test_water_stage0.stderr.log"
$ReportJson = Join-Path $ReportDir "stage0_tests.json"

foreach ($p in @($GodotLog, $StdOutLog, $StdErrLog, $ReportJson)) {
    if (Test-Path $p) { Remove-Item $p -Force -ErrorAction SilentlyContinue }
}

Write-Host "=== WATER STAGE 0 TESTS ===" -ForegroundColor Cyan
Write-Host "Worktree: $Root"
$version = & $GodotBin --version
Write-Host "Godot version: $version"

$prevEnv = $env:BREAKPOINT_RUNTIME_DISABLED
$exitCode = 1
try {
    $env:BREAKPOINT_RUNTIME_DISABLED = "1"
    $argList = @(
        "--headless",
        "--path", $Root,
        "--log-file", $GodotLog,
        "--script", "res://tests/research/water/test_water_stage0.gd",
        "--", "--report=$ReportJson"
    )
    $proc = Start-Process -FilePath $GodotBin -ArgumentList $argList -WorkingDirectory $Root -PassThru -RedirectStandardOutput $StdOutLog -RedirectStandardError $StdErrLog
    $finished = $proc.WaitForExit(480000)
    if (-not $finished) {
        Write-Host "TIMEOUT after 480s — stopping only test process PID $($proc.Id)" -ForegroundColor Red
        Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
        $exitCode = 124
    } else {
        $proc.Refresh()
        $exitCode = [int]$proc.ExitCode
    }
}
finally {
    if ($null -eq $prevEnv) { Remove-Item Env:\BREAKPOINT_RUNTIME_DISABLED -ErrorAction SilentlyContinue }
    else { $env:BREAKPOINT_RUNTIME_DISABLED = $prevEnv }
}

$outText = if (Test-Path $StdOutLog) { Get-Content $StdOutLog -Raw } else { "" }
$errText = if (Test-Path $StdErrLog) { Get-Content $StdErrLog -Raw } else { "" }
$godotLogText = if (Test-Path $GodotLog) { Get-Content $GodotLog -Raw } else { "" }
$allLogText = "$outText`n$errText`n$godotLogText"

Write-Host $outText

$hasScriptError = ($allLogText -match "SCRIPT ERROR") -or ($allLogText -match "Parse Error")
$hasPassMarker = $outText.Contains("WATER_STAGE0_TESTS: PASS")

$reportOk = $false
if (Test-Path $ReportJson) {
    try {
        $json = Get-Content $ReportJson -Raw | ConvertFrom-Json
        $reportOk = [bool]$json.all_pass -and ([int]$json.failed -eq 0) -and ([int]$json.passed -ge 13)
    } catch {
        $reportOk = $false
    }
}

# Evidence sink static guard check (optional python helper).
$sinkViolations = 0
$pythonExe = Get-Command python -ErrorAction SilentlyContinue
if ($pythonExe) {
    $guardScript = Join-Path $Root "scripts\harness\evidence_sink_guard.py"
    $testFile = Join-Path $Root "tests\research\water\test_water_stage0.gd"
    $pyCode = "import sys; sys.path.insert(0, r'$($Root)\scripts\harness'); import evidence_sink_guard as g; from pathlib import Path; p = Path(r'$testFile'); v = g.find_optional_evidence_sink_violations(str(p), p.read_text(encoding='utf-8')); print(len(v))"
    $gOut = & python -c $pyCode 2>$null
    if ($gOut -match '^\d+$') { $sinkViolations = [int]$Matches[0] }
}

$pass = ($exitCode -eq 0) -and (-not $hasScriptError) -and $hasPassMarker -and $reportOk -and ($sinkViolations -eq 0)

Write-Host "Exit code: $exitCode · SCRIPT ERROR/Parse Error in log: $hasScriptError · PASS marker: $hasPassMarker · JSON all_pass: $reportOk · sink guard violations: $sinkViolations"
Write-Host "Logs: $GodotLog"
Write-Host "Report: $ReportJson"
if ($pass) {
    Write-Host "RUN_WATER_STAGE0_TESTS: PASS" -ForegroundColor Green
    exit 0
} else {
    Write-Host "RUN_WATER_STAGE0_TESTS: FAIL" -ForegroundColor Red
    if ($errText) { Write-Host "Stderr tail:"; Get-Content $StdErrLog -Tail 30 }
    exit 1
}
