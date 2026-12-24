@echo off
setlocal
cd /d "%~dp0"
call "%~dp0RUN_EARTH_MVP.cmd" --regional %*
exit /b %errorlevel%
