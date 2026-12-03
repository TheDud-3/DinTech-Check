# Diagnostico-PawnIO.ps1 - Averigua por qué PawnIO no entrega datos de la CPU o no se puede desinstalar.
# No instala ni quita nada: solo mira y, si el driver está detenido, intenta arrancarlo (sc start).
# Compatible con Windows PowerShell 5.0 o superior. Guardar siempre como UTF-8 con BOM.
param([string]$Root = $PSScriptRoot)

$ErrorActionPreference = 'Continue'
if (-not $Root) { $Root = (Get-Location).Path }
. (Join-Path $Root 'lib\Common.ps1')
. (Join-Path $Root 'lib\Etapa1.ps1')
. (Join-Path $Root 'lib\Etapa1b.ps1')
. (Join-Path $Root 'lib\Driver.ps1')

$dir = Join-Path (Join-Path $Root 'Reportes') ('diagnostico_pawnio_' + (Get-Date -Format 'yyyy-MM-dd_HHmm'))
New-Item -ItemType Directory -Path $dir -Force | Out-Null
$script:Ctx.Root = $Root
$script:Ctx.LogsDir = $dir

# Cargar LibreHardwareMonitor para ver también cómo ve el driver esa librería
$dll = Get-ChildItem -Path (Join-Path $Root 'tools\common') -Recurse -Filter 'LibreHardwareMonitorLib.dll' -ErrorAction SilentlyContinue | Select-Object -First 1
if ($dll) {
    foreach ($f in @(Get-ChildItem -Path (Split-Path -Path $dll.FullName -Parent) -Filter '*.dll' -ErrorAction SilentlyContinue)) {
        try { [void][System.Reflection.Assembly]::LoadFrom($f.FullName) } catch { }
    }
}

Write-Host ''
Write-Host 'Diagnóstico de PawnIO (solo mira, no instala ni quita nada)...' -ForegroundColor Cyan
$r = Get-PawnioDiagnostico -IntentarArrancar $true
Write-Host ''
Get-Content -Path (Join-Path $dir 'pawnio_diagnostico.txt') | ForEach-Object { Write-Host $_ }
Write-Host ''
Write-Host ('Guardado en: {0}\pawnio_diagnostico.txt' -f $dir) -ForegroundColor Green
Write-Host 'Pasale ese archivo a Claude.' -ForegroundColor Green
Write-Host ''
Read-Host 'Enter para cerrar'
