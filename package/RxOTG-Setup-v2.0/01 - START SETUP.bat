@echo off
setlocal
title RxOTG 2.0 - Persediaan
set "SETUP=%~dp0Sistem\Launch-Setup.ps1"

if not exist "%SETUP%" (
    echo Fail sistem tidak ditemui. Klik kanan ZIP, pilih Extract All, kemudian buka START SETUP dari folder yang diekstrak.
    pause
    exit /b 1
)

set "POWERSHELL=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if not exist "%POWERSHELL%" (
    echo Windows PowerShell tidak ditemui. Setup memerlukan Windows PowerShell 5.1.
    pause
    exit /b 1
)
echo Membuka RxOTG Setup...
"%POWERSHELL%" -NoLogo -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Minimized -File "%SETUP%"
set "RESULT=%ERRORLEVEL%"
if not "%RESULT%"=="0" (
    "%POWERSHELL%" -NoLogo -NoProfile -WindowStyle Normal -Command "exit 0"
    pause
)
exit /b %RESULT%
