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
if not exist "artifacts\cave" mkdir "artifacts\cave"
if not exist ".godot\global_script_class_cache.cfg" (
  echo First launch. Importing the Godot project...
  "%GODOT_BIN%" --headless --path . --log-file "%CD%\artifacts\cave\import.log" --import
  if errorlevel 1 goto failure
)
"%GODOT_BIN%" --path . --log-file "%CD%\artifacts\cave\regional.log" res://scenes/research/surface_cave/earth_regional.tscn %*
if errorlevel 1 goto failure
exit /b 0

:failure
echo Launch failed. See artifacts\cave for details.
pause
exit /b 1
