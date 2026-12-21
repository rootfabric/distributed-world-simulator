@echo off
cd /d "%~dp0"
python RUN_SIGNAL.py --bricks --manual --name FABRIC-Bricks
if errorlevel 1 pause
