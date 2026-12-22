[CmdletBinding()]
param([switch]$Test)
$ErrorActionPreference = "Stop"
$godot = "C:\Godot\godot\bin\godot.windows.editor.double.x86_64.console.exe"
if ((& $godot --version) -notmatch "4\.7\.1\.stable\.double\.custom_build\.a13da4feb") {
    throw "Expected Godot 4.7.1 Double a13da4feb"
}
$dir = Join-Path $PSScriptRoot "artifacts/runtime/earth-flight"
New-Item -ItemType Directory -Force -Path $dir | Out-Null
$previous = $env:BREAKPOINT_RUNTIME_DISABLED
try {
    $env:BREAKPOINT_RUNTIME_DISABLED = "1"
    $needsImport = !(Test-Path (Join-Path $PSScriptRoot ".godot/uid_cache.bin"))
    foreach ($asset in Get-ChildItem -Path (Join-Path $PSScriptRoot "assets/earth_flight/*.jpg")) {
        $path = Join-Path $PSScriptRoot ".godot/imported/$($asset.Name)-*.ctex"
        $imported = Get-Item -Path $path -ErrorAction SilentlyContinue
        $settings = Get-Item -LiteralPath "$($asset.FullName).import"
        # Godot writes .import just after the compressed texture.
        if (!$imported -or $imported.LastWriteTime -lt $asset.LastWriteTime -or $imported.LastWriteTime.AddSeconds(2) -lt $settings.LastWriteTime) {
            $needsImport = $true
        }
    }
    if ($needsImport) {
        & $godot --headless --editor --path $PSScriptRoot --log-file (Join-Path $dir "import.log") --import
        if ($LASTEXITCODE) { throw "Godot import failed ($LASTEXITCODE)" }
    }
    if ($Test) {
        & $godot --headless --path $PSScriptRoot --log-file (Join-Path $dir "test.log") --script res://tests/research/earth_flight/test_flight.gd
    } else {
        & $godot --path $PSScriptRoot --log-file (Join-Path $dir "flight.log") res://scenes/research/earth_flight/earth.tscn
    }
    if ($LASTEXITCODE) { throw "Godot failed ($LASTEXITCODE)" }
} finally {
    $env:BREAKPOINT_RUNTIME_DISABLED = $previous
}
