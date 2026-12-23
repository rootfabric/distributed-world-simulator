@echo off
cd /d "%~dp0"
if not defined BLENDER_BIN set "BLENDER_BIN=C:\Program Files\Blender Foundation\Blender 5.3\blender.exe"
set "MODEL=%~f1"
if not defined MODEL set "MODEL=tools\research\fabric_blender\Guard.blend"
"%BLENDER_BIN%" "%MODEL%" -P tools\research\fabric_blender\assembly.py
if errorlevel 1 pause
