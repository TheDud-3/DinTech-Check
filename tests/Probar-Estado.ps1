# Probar-Estado.ps1 - prueba del estado compartido (lib\Estado.ps1). Sale con codigo 1 si algo falla.
# Compatible con Windows PowerShell 5.0 o superior. Guardar como UTF-8 con BOM.
$raiz = Split-Path -Parent $PSScriptRoot
. (Join-Path $raiz 'lib\Estado.ps1')
$script:fallas = 0
function Afirmar { param([string]$Nombre, [bool]$Cond, [string]$Detalle = '')
    if ($Cond) { Write-Host ('  OK    ' + $Nombre) -ForegroundColor Green }
    else { Write-Host ('  FALLA ' + $Nombre + ' ' + $Detalle) -ForegroundColor Red; $script:fallas++ }
}

Write-Host 'Estado compartido' -ForegroundColor Cyan
$e = New-EstadoCompartido -MaxLog 50 -MaxMuestras 100
Afirmar 'estado inicial inactivo' ($e.Estado -eq 'inactivo' -and $e.Porcentaje -eq 0 -and -not $e.Cancelar)

Set-EstadoFase $e -Etapa 'Estres' -Fase 'CPU' -Porcentaje 130 -Estado 'corriendo'
Afirmar 'porcentaje limitado a 100' ($e.Porcentaje -eq 100)
Set-EstadoFase $e -Porcentaje -5
Afirmar 'porcentaje limitado a 0' ($e.Porcentaje -eq 0)
Afirmar 'corriendo guarda el inicio' ($null -ne $e.Inicio -and $e.Fase -eq 'CPU' -and $e.Etapa -eq 'Estres')

for ($i = 1; $i -le 80; $i++) { Add-EstadoLog $e ('linea ' + $i) }
Afirmar 'el log no pasa el tope (50)' ($e.Log.Count -eq 50)
Afirmar 'el log conserva las ultimas lineas' ($e.Log[$e.Log.Count - 1].Texto -eq 'linea 80' -and $e.Log[0].Texto -eq 'linea 31')
$s = Get-EstadoInstantanea $e -DesdeLog 75
Afirmar 'consulta incremental del log' (@($s.LogNuevo).Count -eq 5 -and $s.UltimoLog -eq 80)

for ($i = 1; $i -le 250; $i++) { Add-EstadoMuestra $e @{ T = $i } }
Afirmar 'las muestras no pasan el tope (100)' ($e.Muestras.Count -le 100 -and $e.Muestras.Count -gt 0)
$s = Get-EstadoInstantanea $e
Afirmar 'la ultima muestra es la mas reciente' ($s.UltimaMuestra.T -eq 250)

Add-EstadoResultado $e (New-Object psobject -Property @{ Id = 'x'; Estado = 'OK' })
$s = Get-EstadoInstantanea $e -ConResultados
Afirmar 'resultados en la instantanea' ($s.CantResultados -eq 1 -and @($s.Resultados).Count -eq 1)

Afirmar 'cancelar apagado' (-not (Test-EstadoCancelado $e))
Request-EstadoCancelar $e
Afirmar 'cancelar pedido' (Test-EstadoCancelado $e)
Afirmar 'Test-EstadoCancelado con $null no falla' (-not (Test-EstadoCancelado $null))
Set-EstadoFase $e -Estado 'cancelado'
Afirmar 'estado final guarda el fin' ($null -ne $e.Fin -and $e.Estado -eq 'cancelado')
$json = $null
try { $json = (Get-EstadoInstantanea $e | ConvertTo-Json -Depth 4) } catch { }
Afirmar 'la instantanea se convierte a JSON' ([bool]$json)

Write-Host 'Varios hilos escribiendo a la vez' -ForegroundColor Cyan
$e2 = New-EstadoCompartido -MaxLog 100000
$ruta = Join-Path $raiz 'lib\Estado.ps1'
$rs = @()
for ($h = 1; $h -le 4; $h++) {
    $r = [runspacefactory]::CreateRunspace(); $r.Open()
    $r.SessionStateProxy.SetVariable('e2', $e2); $r.SessionStateProxy.SetVariable('ruta', $ruta); $r.SessionStateProxy.SetVariable('h', $h)
    $p = [powershell]::Create(); $p.Runspace = $r
    [void]$p.AddScript('. $ruta; for ($i = 1; $i -le 300; $i++) { Add-EstadoLog $e2 ("h$h-$i") }')
    $rs += @{ P = $p; R = $r; A = $p.BeginInvoke() }
}
foreach ($x in $rs) { [void]$x.P.EndInvoke($x.A); $x.P.Dispose(); $x.R.Close() }
$ids = @($e2.Log | ForEach-Object { $_.Id })
Afirmar '1200 lineas de 4 hilos, sin perder ninguna' ($e2.Log.Count -eq 1200)
Afirmar 'los Id son unicos y correlativos' ((@($ids | Sort-Object -Unique).Count -eq 1200) -and ($e2.LogSeq -eq 1200))

if ($script:fallas -gt 0) { Write-Host ('{0} prueba(s) fallaron' -f $script:fallas) -ForegroundColor Red; exit 1 }
Write-Host 'Todo bien' -ForegroundColor Green
exit 0
