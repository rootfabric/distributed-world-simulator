@echo off
cd /d "%~dp0"
python RUN_PLANET_DUO.py --regions 4 %*
if errorlevel 1 pause
