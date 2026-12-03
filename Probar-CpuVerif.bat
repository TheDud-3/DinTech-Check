@echo off
title DinTech-Check - Probar verificador de CPU
cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Probar-CpuVerif.ps1"
echo.
pause
