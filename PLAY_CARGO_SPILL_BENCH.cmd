@echo off
cd /d "%~dp0"
if not defined GODOT_BIN set "GODOT_BIN=C:\Godot\godot\bin\godot.windows.editor.double.x86_64.console.exe"
set "BREAKPOINT_RUNTIME_DISABLED=1"
"%GODOT_BIN%" --headless --fixed-fps 60 --path . --quit-after 80000 --script res://tests/research/fabric_planet/cargo_spill_test.gd
set "RESULT=%ERRORLEVEL%"
pause
exit /b %RESULT%
