@echo off
setlocal EnableExtensions
title DinTech-Check - Preparar herramientas
cd /d "%~dp0"

set "PSEXE=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if defined PROCESSOR_ARCHITEW6432 set "PSEXE=%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe"
if not exist "%PSEXE%" goto :sinpowershell

"%PSEXE%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0Preparar-Herramientas.ps1" -Root "%~dp0." %*
goto :fin

:sinpowershell
echo No se encontro Windows PowerShell en este equipo.

:fin
echo.
pause
endlocal
