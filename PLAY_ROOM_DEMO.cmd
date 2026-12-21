@echo off
cd /d "%~dp0"
python RUN_SIGNAL.py --room --tour --graphics --name FABRIC-Room
if errorlevel 1 pause
