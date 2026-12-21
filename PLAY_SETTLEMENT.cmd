@echo off
cd /d "%~dp0"
python RUN_SIGNAL.py --settlement --manual --name FABRIC-Settlement
if errorlevel 1 pause
