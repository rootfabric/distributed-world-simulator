@echo off
setlocal
cd /d "%~dp0"
call "%~dp0RUN_EARTH_REGIONS.cmd" --on-foot %*
exit /b %errorlevel%
