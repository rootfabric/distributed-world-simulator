@echo off
cd /d "%~dp0"
python RUN_SIGNAL.py --room --manual --name FABRIC-Room
if errorlevel 1 pause
