@echo off
cd /d "%~dp0"
python RUN_SIGNAL.py --workshop --manual %*
if errorlevel 1 pause
