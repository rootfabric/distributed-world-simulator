@echo off
setlocal
cd /d "%~dp0"
set "GODOT_BIN=C:\Godot\godot\bin\godot.windows.editor.double.x86_64.console.exe"
set "BREAKPOINT_RUNTIME_DISABLED=1"
if not exist "%GODOT_BIN%" (
  echo Godot 4.7.1 Double is required. See docs\GODOT_LOCAL_TESTING_RU.md
  exit /b 1
)
if not exist "artifacts\cave-stand" mkdir "artifacts\cave-stand"
if not exist ".godot\global_script_class_cache.cfg" (
  echo First launch. Importing the Godot project...
  "%GODOT_BIN%" --headless --editor --path . --log-file "%CD%\artifacts\cave-stand\import.log" --import
  if errorlevel 1 exit /b 1
)
"%GODOT_BIN%" --headless --path . --log-file "%CD%\artifacts\cave-stand\test_generator.log" --script res://tests/research/caves/test_cave_generator.gd
if errorlevel 1 exit /b 1
"%GODOT_BIN%" --headless --path . --log-file "%CD%\artifacts\cave-stand\test_biome_port.log" --script res://tests/research/caves/test_biome_cave_port.gd
exit /b %errorlevel%
