@echo off
setlocal
cd /d "%~dp0"
call "%~dp0RUN_EARTH_REGIONS.cmd" --on-foot --day-cycle %*
exit /b %errorlevel%
