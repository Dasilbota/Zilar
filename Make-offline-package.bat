@echo off
setlocal
title Zilar offline package
cd /d "%~dp0"
echo ================================================
echo   Zilar - offline package (needs internet once)
echo ================================================
echo.
if not exist "scripts\make-offline.ps1" goto missing
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\make-offline.ps1" %*
if errorlevel 1 goto failed
echo.
pause
exit /b 0

:missing
echo ERROR: scripts\make-offline.ps1 was not found next to this file.
echo.
pause
exit /b 1

:failed
echo.
echo It failed. Take a screenshot of this window and send it to me.
echo.
pause
exit /b 1
