@echo off
cd /d "%~dp0"
python RUN_SIGNAL.py --builder %*
if errorlevel 1 pause
