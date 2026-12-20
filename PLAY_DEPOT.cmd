@echo off
cd /d "%~dp0"
python RUN_SIGNAL.py --depot --manual %*
if errorlevel 1 pause
