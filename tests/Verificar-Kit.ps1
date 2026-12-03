# Verificar-Kit.ps1 - corre los chequeos de las reglas de diseno del kit. Sale con codigo 1 si hay algun hallazgo.
# Uso: powershell -File tests\Verificar-Kit.ps1 [-Raiz carpeta]    (tambien lo corre GitHub Actions)
# Compatible con Windows PowerShell 5.0 o superior. Guardar como UTF-8 con BOM.
param([string]$Raiz = '')
if (-not $Raiz) { $Raiz = Split-Path -Parent $PSScriptRoot }
$Raiz = (Resolve-Path -LiteralPath $Raiz).Path.TrimEnd('\', '/')
. (Join-Path $PSScriptRoot 'KitChecks.ps1')

Write-Host ('Verificando el kit en {0} (PowerShell {1})' -f $Raiz, $PSVersionTable.PSVersion) -ForegroundColor Cyan
$todo = @()
$todo += @(Test-FormatoArchivo $Raiz)
$todo += @(Test-SintaxisPowerShell $Raiz)
$todo += @(Test-VariablesPorMayuscula $Raiz)
$nArch = @(Get-ArchivosKit $Raiz | Where-Object { $_.Extension -in '.ps1', '.bat' }).Count
if ($todo.Count -eq 0) {
    Write-Host ('Todo bien: {0} archivos .ps1/.bat revisados.' -f $nArch) -ForegroundColor Green
    exit 0
}
foreach ($h in $todo) { Write-Host ('[{0}] {1}: {2}' -f $h.Regla, $h.Archivo, $h.Detalle) -ForegroundColor Yellow }
Write-Host ('{0} hallazgo(s) en {1} archivos.' -f $todo.Count, $nArch) -ForegroundColor Red
exit 1
