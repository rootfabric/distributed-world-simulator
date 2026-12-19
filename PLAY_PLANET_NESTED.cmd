@echo off
cd /d "%~dp0"
python RUN_PLANET_DUO.py --regions 3 %*
if errorlevel 1 pause
