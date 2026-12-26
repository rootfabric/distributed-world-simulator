@echo off
setlocal
cd /d "%~dp0"
call RUN_EARTH_MVP.cmd --regional --planet %*
exit /b %errorlevel%
