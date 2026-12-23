@echo off
setlocal
title Install Zilar
cd /d "%~dp0"
echo ================================================
echo   Zilar - setup
echo ================================================
echo.
echo "%~dp0" | findstr /i /c:".zip" >nul
if not errorlevel 1 goto zipfolder
if not exist "scripts\setup.ps1" goto nosetup
if exist "%~dp0offline\wheels" (
  echo Offline folder found: nothing will be downloaded.
) else (
  echo This downloads Python and the libraries for this copy. Internet is required.
)
echo It can take several minutes. Do not close this window.
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\setup.ps1" %*
if errorlevel 1 goto failed
echo.
echo Building the Rust engine (first time: 15-30 minutes in total, Windows may ask permission)...
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\build-rust.ps1"
if errorlevel 1 echo WARNING: the Rust engine was not built. Zilar will use the slower Python engine. Send me a screenshot of the messages above.
echo.
echo ================================================
echo   Setup finished.
echo ================================================
echo.
echo Now, in Lightroom Classic:
echo   1. File ^> Plug-in Manager
echo   2. Click Add and choose this folder:
echo.
echo      %~dp0Zilar.lrplugin
echo.
echo   3. Use it from File ^> Plug-in Extras ^> Zilar
echo.
pause
exit /b 0

:zipfolder
echo ERROR: this folder is still inside the .zip file.
echo Extract the whole zip first ^(right-click ^> Extract All^) and run Install.bat from the extracted folder.
echo.
pause
exit /b 1

:nosetup
echo ERROR: scripts\setup.ps1 was not found next to this file.
echo Make sure you extracted the whole zip and did not move Install.bat elsewhere.
echo.
pause
exit /b 1

:failed
echo.
echo Setup failed. Take a screenshot of this window and send it to me.
echo.
pause
exit /b 1
