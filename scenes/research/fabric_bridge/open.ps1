param([ValidateSet("Solo", "Host", "Join")][string]$Mode = "Solo")
$ErrorActionPreference = "Stop"
$Project = (Resolve-Path (Join-Path $PSScriptRoot "..\..\..")).Path
$GodotBin = "C:\Godot\godot\bin\godot.windows.editor.double.x86_64.console.exe"
$GodotGui = "C:\Godot\godot\bin\godot.windows.editor.double.x86_64.exe"
$LogDir = Join-Path $Project "artifacts\bridge"
New-Item -ItemType Directory -Force -Path $LogDir | Out-Null
if ((& $GodotBin --version) -notmatch '4\.7\.1\.stable\.double\.custom_build\.a13da4feb') {
    throw "Expected the Playtest R1 Godot Double build"
}
$Previous = $env:BREAKPOINT_RUNTIME_DISABLED
try {
    $env:BREAKPOINT_RUNTIME_DISABLED = "1"
    if (-not (Test-Path -LiteralPath (Join-Path $Project ".godot\global_script_class_cache.cfg"))) {
        & $GodotBin --headless --path $Project --log-file (Join-Path $LogDir "manual-import.log") --import
        if ($LASTEXITCODE) { throw "Godot import failed" }
    }
    $Scene = "res://scenes/research/fabric_bridge/bridge.tscn"
    $Role = "--bridge-" + $Mode.ToLowerInvariant()
    & $GodotGui --path $Project --log-file (Join-Path $LogDir "manual-$Mode.log") $Scene -- $Role
} finally {
    $env:BREAKPOINT_RUNTIME_DISABLED = $Previous
}
