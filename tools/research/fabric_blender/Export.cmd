@echo off
cd /d "%~dp0"
if not defined BLENDER_BIN set "BLENDER_BIN=C:\Program Files\Blender Foundation\Blender 5.3\blender.exe"
"%BLENDER_BIN%" --background Lyra_GT.blend --python-exit-code 1 --python lyra.py -- --export-only
if errorlevel 1 pause
