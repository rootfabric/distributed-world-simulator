@echo off
cd /d "%~dp0"
python RUN_SIGNAL.py --workshop --tour --graphics %*
if errorlevel 1 pause
