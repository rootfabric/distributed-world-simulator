@echo off
cd /d "%~dp0"
python RUN_SIGNAL.py --house --tour --graphics --name FABRIC-House
if errorlevel 1 pause
