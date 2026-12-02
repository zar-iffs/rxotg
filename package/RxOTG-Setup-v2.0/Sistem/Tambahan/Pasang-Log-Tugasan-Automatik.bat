@echo off
title RxOTG - pasang log tugasan automatik
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0RxOTG-TaskLog.ps1" -Folder "%~dp0." -Install
pause
