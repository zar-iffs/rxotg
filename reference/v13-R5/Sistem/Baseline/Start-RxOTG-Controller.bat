@echo off
setlocal
title RxOTG - Launcher

set "CONTROLLER=%~dp0RxOTG-Controller.ps1"

if not exist "%CONTROLLER%" (
    echo.
    echo ================================================
    echo  FAIL RxOTG-Controller.ps1 TIDAK DITEMUI
    echo ================================================
    echo.
    echo Pastikan kedua-dua fail berada dalam folder RxOTG yang sama.
    echo.
    pause
    exit /b 1
)

powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%CONTROLLER%"
set "RESULT=%ERRORLEVEL%"

if not "%RESULT%"=="0" (
    echo.
    echo RxOTG Controller tamat dengan kod %RESULT%.
    echo.
    pause
)

exit /b %RESULT%
