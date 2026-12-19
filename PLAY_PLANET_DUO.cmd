@echo off
cd /d "%~dp0"
python RUN_PLANET_DUO.py %*
if errorlevel 1 pause
