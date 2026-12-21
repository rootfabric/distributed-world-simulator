@echo off
cd /d "%~dp0"
python RUN_SIGNAL.py --bricks --tour --graphics --name FABRIC-Bricks
if errorlevel 1 pause
