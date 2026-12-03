@echo off
title DinTech-Check - Resumen para el cliente
cd /d "%~dp0"
if "%~1"=="" (
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Resumen-Cliente.ps1"
) else (
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Resumen-Cliente.ps1" -Carpeta "%~1"
)
echo.
pause
