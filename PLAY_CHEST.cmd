@echo off
cd /d "%~dp0"
python RUN_SIGNAL.py --chest --manual %*
if errorlevel 1 pause
