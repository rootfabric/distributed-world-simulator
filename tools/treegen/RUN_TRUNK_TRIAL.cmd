@echo off
setlocal
cd /d "%~dp0\..\.."
if not defined GODOT_BIN set "GODOT_BIN=C:\Godot\godot\bin\godot.windows.editor.double.x86_64.console.exe"
if not exist "%GODOT_BIN%" (
  echo Set GODOT_BIN to the Godot double editor executable.
  pause
  exit /b 1
)
"%GODOT_BIN%" --version
if not exist ".godot\global_script_class_cache.cfg" (
  "%GODOT_BIN%" --headless --editor --path . --import
  if errorlevel 1 exit /b 1
)
"%GODOT_BIN%" --path . --rendering-driver opengl3 --windowed --resolution 1280x720 --script res://tools/treegen/trunk_trial.gd
if errorlevel 1 pause
