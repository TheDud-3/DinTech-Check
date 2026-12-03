@echo off
setlocal EnableExtensions
title DinTech-Check
cd /d "%~dp0"

rem --- 1. Pedir permisos de administrador si hacen falta ---
net session >nul 2>&1
if not "%errorlevel%"=="0" (
    echo Solicitando permisos de administrador...
    powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)

rem --- 2. Elegir Windows PowerShell de 64 bits si el sistema es de 64 bits ---
set "PSEXE=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if defined PROCESSOR_ARCHITEW6432 set "PSEXE=%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe"

if not exist "%PSEXE%" goto :sinpowershell

rem --- 3. Version de PowerShell disponible ---
set "PSMAJOR="
for /f %%v in ('call "%PSEXE%" -NoProfile -ExecutionPolicy Bypass -Command "$PSVersionTable.PSVersion.Major"') do set "PSMAJOR=%%v"
if not defined PSMAJOR goto :sinpowershell
if %PSMAJOR% LSS 5 goto :minimo

rem --- 4. Programa principal (revision previa + menu) ---
"%PSEXE%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0Principal.ps1" -Root "%~dp0."
goto :fin

:minimo
echo.
echo PowerShell %PSMAJOR% detectado: version demasiado vieja para el script completo.
echo Se guarda informacion basica con herramientas de cmd.
if not exist "%~dp0Reportes" mkdir "%~dp0Reportes"
systeminfo > "%~dp0Reportes\systeminfo_%COMPUTERNAME%.txt"
echo Guardado en Reportes\systeminfo_%COMPUTERNAME%.txt
goto :fin

:sinpowershell
echo.
echo No se encontro Windows PowerShell utilizable en este equipo.
echo Se guarda informacion basica con herramientas de cmd.
if not exist "%~dp0Reportes" mkdir "%~dp0Reportes"
systeminfo > "%~dp0Reportes\systeminfo_%COMPUTERNAME%.txt"
echo Guardado en Reportes\systeminfo_%COMPUTERNAME%.txt

:fin
echo.
pause
endlocal
