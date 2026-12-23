@echo off
setlocal
cd /d "%~dp0"
set "DWS_EARTH_WORKSHOP=1"
call RUN_EARTH_MVP.cmd --on-foot
exit /b %errorlevel%
