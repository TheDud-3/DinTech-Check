@echo off
title DinTech-Check - Verificar kit
cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0tests\Verificar-Kit.ps1"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0tests\Probar-Estado.ps1"
echo.
pause
