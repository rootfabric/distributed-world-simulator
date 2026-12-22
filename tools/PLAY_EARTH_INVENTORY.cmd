@echo off
setlocal
cd /d "%~dp0.."
set "PYTHONPATH=%CD%\tools"
set "BREAKPOINT_RUNTIME_DISABLED=1"
python -c "import earth_mvp as e, subprocess; e.preflight(e.GODOT); raise SystemExit(subprocess.call([e.GODOT, '--path', str(e.ROOT), 'res://scenes/labs/character/earth_inventory_lab.tscn']))"
if errorlevel 1 (
  pause
  exit /b 1
)
