@echo off
cd /d "%~dp0"
title AI Job Search Tool
where python >nul 2>nul
if errorlevel 1 goto nopython
python -c "import sys; raise SystemExit(0 if sys.version_info >= (3, 9) else 1)" >nul 2>nul
if errorlevel 1 goto oldpython
echo ============================================
echo   AI Job Search Tool
echo ============================================
echo   URL  : http://127.0.0.1:8000
echo   Usage: keep this window open while using
echo   Stop : press Ctrl+C
echo   First time? read the newcomer guide (markdown, in this folder)
echo ============================================
echo.
python app.py
echo.
echo [i] Server stopped. Press any key to close this window.
pause >nul
exit /b 0

:nopython
echo [ERROR] Python not found in PATH.
echo         Install Python 3.9 or newer from https://www.python.org/downloads/
echo         and tick "Add Python to PATH" during setup.
echo.
pause
exit /b 1

:oldpython
echo [ERROR] Your Python is too old (this tool needs 3.9 or newer).
echo         Check the version: python --version
echo         Download: https://www.python.org/downloads/
echo.
pause
exit /b 1
