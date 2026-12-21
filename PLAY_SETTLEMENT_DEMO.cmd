@echo off
cd /d "%~dp0"
python RUN_SIGNAL.py --settlement --tour --graphics --name FABRIC-Settlement
if errorlevel 1 pause
