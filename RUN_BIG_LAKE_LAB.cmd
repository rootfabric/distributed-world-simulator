@echo off
setlocal
rem Interactive big lake lab launcher (double-precision Godot, gl_compatibility / opengl3).
set "ROOT=%~dp0"
if "%ROOT:~-1%"=="\" set "ROOT=%ROOT:~0,-1%"
set "GODOT_BIN=C:\Godot\godot\bin\godot.windows.editor.double.x86_64.exe"
set "ART_DIR=C:\distributed-world-simulator\artifacts\water-r1-stage0"
if not exist "%ART_DIR%\logs" mkdir "%ART_DIR%\logs"
set "BREAKPOINT_RUNTIME_DISABLED=1"
cd /d "%ROOT%"
start "DWS Big Lake Lab" "%GODOT_BIN%" --path "%ROOT%" --rendering-method gl_compatibility --rendering-driver opengl3 --resolution 1440x900 --position 40,30 --log-file "%ART_DIR%\logs\big_lake_lab_manual.log" "res://scenes/research/water/big_lake_lab.tscn"