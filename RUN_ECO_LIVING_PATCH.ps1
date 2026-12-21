# Godot Double LAB. Never starts the game or joins a network session.
param(
    [ValidateSet("Play","Grove","Wide","Forest","Succession","Mosaic","Strata","Canopy","Landscape","District","Basin","Watershed","Alluvium","Morph","CanopyBuild","LandscapeBuild","DistrictBuild","BasinBuild","WatershedBuild","AlluviumBuild","Checks","Series","Scene")][string]$Mode = "Play",
    [string]$GodotPath = ""
)
$ErrorActionPreference = "Stop"
$binary = if ($GodotPath) { $GodotPath } elseif ($env:DWS_GODOT_DOUBLE_BIN) {
    $env:DWS_GODOT_DOUBLE_BIN
} else { "C:\Godot\godot\bin\godot.windows.editor.double.x86_64.console.exe" }
if (-not (Test-Path -LiteralPath $binary -PathType Leaf)) { throw "Godot Double not found ($binary)" }
$binary = (Resolve-Path -LiteralPath $binary).Path
$version = & $binary --version
if ($LASTEXITCODE -ne 0 -or "$version" -notmatch '\.double\.') { throw "Godot Double required ($version)" }
$logs = Join-Path $PSScriptRoot "artifacts\living"
New-Item -ItemType Directory -Path $logs -Force | Out-Null
$oldBridge = $env:BREAKPOINT_RUNTIME_DISABLED
try {
    $env:BREAKPOINT_RUNTIME_DISABLED = "1"
    if (-not (Test-Path -LiteralPath (Join-Path $PSScriptRoot ".godot\global_script_class_cache.cfg"))) {
        & $binary --headless --editor --path $PSScriptRoot --import --log-file (Join-Path $logs "import.log")
        if ($LASTEXITCODE -ne 0) { throw "Godot import failed" }
    }
    if ($Mode -in "Canopy","CanopyBuild","Landscape","LandscapeBuild","District","Basin","Watershed","Alluvium","DistrictBuild","BasinBuild","WatershedBuild","AlluviumBuild") {
        $kernel = if ($Mode -like "Alluvium*") { "alluvium" } elseif ($Mode -like "Watershed*") { "watershed" } elseif ($Mode -like "Basin*") { "basin" } elseif ($Mode -like "District*") { "district" } elseif ($Mode -like "Landscape*") { "landscape" } else { "canopy" }
        $source = Join-Path $PSScriptRoot "scripts\research\ecology\v2\living_patch\$kernel.cpp"
        $output = Join-Path $logs "$kernel.exe"
        if ($Mode -in "CanopyBuild","LandscapeBuild","DistrictBuild","BasinBuild","WatershedBuild","AlluviumBuild" -or -not (Test-Path -LiteralPath $output) -or
            (Get-Item -LiteralPath $output).LastWriteTimeUtc -lt (Get-Item -LiteralPath $source).LastWriteTimeUtc) {
            $locator = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
            $install = & $locator -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
            if (-not $install) { throw "Visual Studio C++ x64 tools required to build $kernel." }
            $vc = Join-Path $install 'VC\Auxiliary\Build\vcvars64.bat'
            Push-Location -LiteralPath $PSScriptRoot
            try {
                & cmd.exe /d /c "call `"$vc`" >nul && cl /nologo /EHsc /O2 /std:c++17 /Foartifacts\living\$kernel.obj /Feartifacts\living\$kernel.exe scripts\research\ecology\v2\living_patch\$kernel.cpp"
                if ($LASTEXITCODE -ne 0) { throw "$kernel build failed" }
            } finally { Pop-Location }
        }
        if ($Mode -in "CanopyBuild","LandscapeBuild","DistrictBuild","BasinBuild","WatershedBuild","AlluviumBuild") { return }
    }
    if ($Mode -in "Play","Grove","Wide","Forest","Succession","Mosaic","Strata","Canopy","Landscape","District","Basin","Watershed","Alluvium","Morph") {
        $scene = if ($Mode -eq "Morph") { "eco_morph" } elseif ($Mode -eq "Alluvium") { "eco_alluvium" } elseif ($Mode -eq "Watershed") { "eco_watershed" } elseif ($Mode -eq "Basin") { "eco_basin" } elseif ($Mode -eq "District") { "eco_district" } elseif ($Mode -eq "Landscape") { "eco_landscape" } elseif ($Mode -eq "Canopy") { "eco_canopy" } elseif ($Mode -eq "Strata") { "eco_strata" } elseif ($Mode -eq "Mosaic") { "eco_mosaic" } elseif ($Mode -eq "Succession") { "eco_woodland" } elseif ($Mode -eq "Forest") { "eco_grove_forest" } elseif ($Mode -eq "Wide") { "eco_grove_wide" } elseif ($Mode -eq "Grove") { "eco_living_grove" } else { "eco_living_patch" }
        & $binary --path $PSScriptRoot --log-file (Join-Path $logs "play.log") "res://scenes/labs/ecology/$scene.tscn"
    } else {
        $test = $Mode.ToLowerInvariant()
        [string[]]$options = if ($Mode -eq "Scene") { @("--resolution","1440x810","--max-fps","60") } else { @("--headless") }
        $log = Join-Path $logs "$test.log"
        & $binary @options --path $PSScriptRoot --log-file $log --script "res://validation/ecology/living_patch/$test.gd"
        if ($LASTEXITCODE -ne 0 -or (Select-String -LiteralPath $log -Pattern 'SCRIPT ERROR:|^ERROR:' -Quiet) -or
            -not (Select-String -LiteralPath $log -Pattern 'LIVING_(CHECKS checks=\d+ failed=0|SCENE PASS|SERIES PASS)' -Quiet)) {
            throw "Validation failed ($log)"
        }
    }
    if ($LASTEXITCODE -ne 0) { throw "Godot exit code $LASTEXITCODE" }
} finally {
    $env:BREAKPOINT_RUNTIME_DISABLED = $oldBridge
}
