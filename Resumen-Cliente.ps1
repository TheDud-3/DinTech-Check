# Resumen-Cliente.ps1 - Paso 9: arma el resumen de una página para el cliente (HTML + PDF experimental)
# de una corrida ya hecha, y permite cargar el n.º de orden y las notas del técnico.
# Compatible con Windows PowerShell 5.0 o superior. Guardar siempre como UTF-8 con BOM.
param([string]$Carpeta = '')

$raiz = $PSScriptRoot
. (Join-Path $raiz 'lib\Reporte.ps1')
$rep = Join-Path $raiz 'Reportes'

Write-Host ''
Write-Host '=== DinTech-Check: resumen para el cliente ===' -ForegroundColor Cyan

if (-not $Carpeta) {
    $sug = ''
    if (Test-Path -LiteralPath $rep) {
        $ult = Get-ChildItem -LiteralPath $rep -Recurse -Filter 'resultados*.json' -File -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if ($ult) { $sug = $ult.DirectoryName }
    }
    if ($sug) { Write-Host ('Última corrida: ' + $sug) -ForegroundColor Gray }
    $resp = Read-Host 'Carpeta de la corrida (Enter = la última)'
    $resp = ([string]$resp).Trim().Trim('"')
    if ($resp) { $Carpeta = $resp } else { $Carpeta = $sug }
}
$Carpeta = ([string]$Carpeta).Trim().Trim('"')
if (-not $Carpeta -or -not (Test-Path -LiteralPath $Carpeta)) {
    Write-Host 'No encontré la carpeta de la corrida. Pasala como argumento o arrastrala sobre Resumen-Cliente.bat.' -ForegroundColor Yellow
    return
}
if (@(Get-ChildItem -LiteralPath $Carpeta -Filter 'resultados*.json' -File -ErrorAction SilentlyContinue).Count -eq 0) {
    Write-Host 'Esa carpeta no tiene resultados*.json: no es una corrida del kit.' -ForegroundColor Yellow
    return
}

# Orden y notas (Enter = dejar como está)
$dat = Get-DatosCorrida $Carpeta
$on = Get-OrdenNotas -Carpeta $Carpeta -Meta $dat.Meta
Write-Host ''
Write-Host ('N.º de orden actual: ' + $(if ($on.Orden) { $on.Orden } else { '(vacío)' })) -ForegroundColor Gray
$o = Read-Host 'N.º de orden (Enter = dejar)'
Write-Host ('Notas actuales: ' + $(if ($on.Notas) { $on.Notas } else { '(vacías)' })) -ForegroundColor Gray
$n = Read-Host 'Notas del técnico (Enter = dejar)'
if (([string]$o).Trim()) { $on.Orden = ([string]$o).Trim() }
if (([string]$n).Trim()) { $on.Notas = ([string]$n).Trim() }
if ($on.Orden -or $on.Notas) {
    $obj = [ordered]@{ Orden = $on.Orden; Notas = $on.Notas }
    $utf8bom = New-Object System.Text.UTF8Encoding($true)
    [System.IO.File]::WriteAllText((Join-Path $Carpeta 'orden_notas.json'), ($obj | ConvertTo-Json), $utf8bom)
}

Write-Host ''
Write-Host 'Generando resumen, historial y PDF (Edge, experimental)...' -ForegroundColor Gray
$res = Update-PaqueteCliente -CarpetaCorrida $Carpeta -Pdf
if (-not $res) { Write-Host 'No se pudo generar: la corrida no tiene pruebas guardadas.' -ForegroundColor Yellow; return }

Write-Host ('Resumen:   ' + $res.Resumen) -ForegroundColor Green
if ($res.Historial) { Write-Host ('Historial: ' + $res.Historial) -ForegroundColor Green }
if ($res.Pdf) {
    if ($res.Pdf.Ok) { Write-Host ('PDF:       ' + $res.Pdf.Ruta) -ForegroundColor Green }
    else { Write-Host ('PDF:       no generado. ' + $res.Pdf.Nota) -ForegroundColor Yellow }
    if ($res.Pdf.Ok) { Write-Host ('           ' + $res.Pdf.Nota) -ForegroundColor Gray }
}
Write-Host 'Revisalo antes de mandarlo: el resumen es automático y la decisión de entregar es tuya.' -ForegroundColor Gray
try { Start-Process -FilePath 'explorer.exe' -ArgumentList ('"' + $res.Resumen + '"') } catch { }
