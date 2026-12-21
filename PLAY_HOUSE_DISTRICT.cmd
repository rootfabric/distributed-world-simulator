@echo off
cd /d "%~dp0"
if not defined GODOT_BIN set "GODOT_BIN=C:\Godot\godot\bin\godot.windows.editor.double.x86_64.console.exe"
"%GODOT_BIN%" --path . --rendering-driver opengl3 --resolution 1180x760 res://scripts/research/fabric_planet/house_district.tscn
if errorlevel 1 pause
