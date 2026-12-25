@echo off
setlocal
cd /d "%~dp0"
set "GODOT_BIN=C:\Godot\godot\bin\godot.windows.editor.double.x86_64.console.exe"
set "BREAKPOINT_RUNTIME_DISABLED=1"
if not exist "%GODOT_BIN%" (
  echo Godot 4.7.1 Double is required. See docs\GODOT_LOCAL_TESTING_RU.md
  pause
  exit /b 1
)
if not exist "artifacts\cave-stand" mkdir "artifacts\cave-stand"
if not exist ".godot\global_script_class_cache.cfg" (
  echo First launch. Importing the Godot project...
  "%GODOT_BIN%" --headless --editor --path . --log-file "%CD%\artifacts\cave-stand\import.log" --import
  if errorlevel 1 goto failure
)
"%GODOT_BIN%" --path . --resolution 1600x1000 --log-file "%CD%\artifacts\cave-stand\stand.log" res://scenes/research/caves/cave_lab.tscn %*
if errorlevel 1 goto failure
exit /b 0

:failure
echo Launch failed. See artifacts\cave-stand\stand.log for details.
pause
exit /b 1
