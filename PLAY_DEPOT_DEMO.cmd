@echo off
cd /d "%~dp0"
python RUN_SIGNAL.py --depot --tour --graphics --name FABRIC-Depot
if errorlevel 1 pause
