# Wrapper forwarding to repository root launcher.
$Root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
& (Join-Path $Root "RUN_WATER_STAGE0_TESTS.ps1") @args
exit $LASTEXITCODE
