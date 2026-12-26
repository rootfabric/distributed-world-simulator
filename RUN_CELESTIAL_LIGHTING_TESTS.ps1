# Focused verification suite for CelestialEnvironment and lighting stands.
# Uses canonical double-precision Godot 4.7.1 console binary. Logs go to artifacts/.

$ErrorActionPreference = "Stop"
$ProjectDir = $PSScriptRoot
$GodotBin = if ($env:GODOT_BIN) { $env:GODOT_BIN } else { "C:\Godot\godot\bin\godot.windows.editor.double.x86_64.console.exe" }
$LogDir = Join-Path $ProjectDir "artifacts\celestial-lighting\tests"

if (-not (Test-Path $GodotBin)) {
    throw "Godot double binary not found: $GodotBin"
}

New-Item -ItemType Directory -Force -Path $LogDir | Out-Null
$previousBreakpoint = $env:BREAKPOINT_RUNTIME_DISABLED

try {
    $env:BREAKPOINT_RUNTIME_DISABLED = "1"

    # Fresh worktree import rule: make sure script class cache and .godot exist.
    if (-not (Test-Path (Join-Path $ProjectDir ".godot\global_script_class_cache.cfg"))) {
        & $GodotBin --headless --editor --path $ProjectDir --log-file (Join-Path $LogDir "import.log") --import | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "Godot import failed: $LASTEXITCODE" }
    }

    $tests = @(
        "res://tests/unit/test_celestial_environment.gd",
        "res://tests/unit/test_earth_sky_clock.gd",
        "res://tests/unit/test_simulation_clock.gd",
        "res://tests/unit/test_reference_frame_graph.gd",
        "res://tests/unit/test_celestial_motion.gd",
        "res://tests/research/earth_flight/test_earth_movement_chart.gd",
        "res://tests/runtime/test_lunar_surface_lock.gd",
        "res://tests/runtime/test_moon_items.gd",
        "res://tests/runtime/test_moon_speed.gd",
        "res://tests/unit/test_atmosphere_layer.gd",
        "res://tests/integration/test_unified_planetary_runtime.gd",
        "res://tests/integration/test_earth_lighting_runtime.gd",
        "res://tests/world/test_surface_climate.gd",
        "res://tests/research/earth_flight/test_earth_mvp_terrain.gd",
        "res://tests/research/earth_flight/test_earth_mvp_camera.gd",
        "res://tests/research/earth_flight/test_earth_lattice.gd",
        "res://tests/research/earth_flight/test_cover_travel_lock.gd",
        "res://tests/research/surface_cave/test_celestial_lighting_stand.gd",
        "res://tests/world/test_moon_celestial_view_transform.gd",
        "res://tests/research/surface_cave/regional.gd"
    )

    $failures = @()
    $perTestTimeoutMs = 180000
    foreach ($test in $tests) {
        $name = [IO.Path]::GetFileNameWithoutExtension($test)
        $log = Join-Path $LogDir "$name.log"
        if (Test-Path $log) { Remove-Item $log -Force }

        # Run via ProcessStartInfo (no redirected pipe deadlock) with a hard
        # per-test timeout: GDScript compile errors can prevent a SceneTree
        # script from reaching quit(), leaving exit code/timeout ambiguous.
        $psi = [System.Diagnostics.ProcessStartInfo]::new()
        $psi.FileName = $GodotBin
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $false
        $psi.RedirectStandardError = $false
        $psi.CreateNoWindow = $true
        # Use .Arguments (string) instead of .ArgumentList so the script runs on
        # both Windows PowerShell 5.1 (.NET Framework) and PowerShell 7+.
        $quotedArgs = @()
        foreach ($arg in @("--headless", "--path", $ProjectDir, "--log-file", $log, "--script", $test)) {
            $quotedArgs += '"' + ([string]$arg).Replace('"', '\"') + '"'
        }
        $psi.Arguments = [string]::Join(" ", $quotedArgs)
        $proc = [System.Diagnostics.Process]::Start($psi)
        $exited = $proc.WaitForExit($perTestTimeoutMs)
        $timedOut = $false
        if (-not $exited) {
            $timedOut = $true
            try { $proc.Kill() } catch {}
            $proc.WaitForExit(10000) | Out-Null
        }
        $code = if ($exited) { $proc.ExitCode } else { -999 }
        $proc.Dispose()

        $scriptErrors = if (Test-Path $log) { @(Select-String -Path $log -Pattern "SCRIPT ERROR" -SimpleMatch) } else { @("missing log") }
        $ok = ($code -eq 0 -and -not $timedOut -and $scriptErrors.Count -eq 0)
        if ($ok) {
            Write-Host "PASS $name" -ForegroundColor Green
        } else {
            Write-Host "FAIL $name (exit=$code, timed_out=$timedOut, script_errors=$($scriptErrors.Count))" -ForegroundColor Red
            if (Test-Path $log) { Get-Content $log -Tail 30 }
            $failures += $test
        }
    }

    if ($failures.Count -gt 0) {
        Write-Host "CELESTIAL_LIGHTING_TESTS: FAIL ($($failures.Count) failed)" -ForegroundColor Red
        exit 1
    }
    Write-Host "CELESTIAL_LIGHTING_TESTS: PASS ($($tests.Count)/$($tests.Count))" -ForegroundColor Green
    exit 0
}
finally {
    if ($null -eq $previousBreakpoint) {
        Remove-Item Env:\BREAKPOINT_RUNTIME_DISABLED -ErrorAction SilentlyContinue
    } else {
        $env:BREAKPOINT_RUNTIME_DISABLED = $previousBreakpoint
    }
}
