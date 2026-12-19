@echo off
cd /d "%~dp0"
python RUN_SIGNAL.py %*
if errorlevel 1 pause
