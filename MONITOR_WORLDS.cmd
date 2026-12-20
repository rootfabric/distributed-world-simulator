@echo off
cd /d "%~dp0"
python RUN_DASHBOARD.py --open %*
if errorlevel 1 pause
