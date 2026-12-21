@echo off
setlocal
cd /d "%~dp0"
python -u tools\earth_mvp.py %*
if errorlevel 1 (
  echo Earth MVP launch failed. See artifacts.
  pause
  exit /b 1
)

