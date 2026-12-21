@echo off
cd /d "%~dp0"
python RUN_SIGNAL.py --house --manual --name FABRIC-House
if errorlevel 1 pause
