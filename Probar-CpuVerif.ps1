# Probar-CpuVerif.ps1 - Paso 10: prueba suelta del verificador de CPU propio (sin correr todo el kit).
# Compila el verificador, corre 4 casos y guarda todo en Probar-CpuVerif_resultado.txt para pasarlo de vuelta.
# Compatible con Windows PowerShell 5.0 o superior. Guardar siempre como UTF-8 con BOM.
$raiz = $PSScriptRoot
. (Join-Path $raiz 'lib\CpuTest.ps1')
$dir = Join-Path $raiz 'Reportes\_prueba_cpuverif'
New-Item -ItemType Directory -Path $dir -Force | Out-Null
$sal = New-Object System.Collections.ArrayList
function Dec { param([string]$T, [string]$C = 'Gray') Write-Host $T -ForegroundColor $C; [void]$sal.Add($T) }

Dec ('=== Prueba del verificador de CPU propio ({0}) ===' -f (Get-Date -Format 'yyyy-MM-dd HH:mm'))
Dec ('PowerShell {0} | {1} procesadores logicos' -f $PSVersionTable.PSVersion, [Environment]::ProcessorCount)
$t0 = Get-Date
$ini = Initialize-CpuVerif -Dir $dir
Dec ('Compilacion: {0} ({1} s) {2}' -f $(if ($ini.Ok) { 'OK' } else { 'FALLO' }), [math]::Round(((Get-Date) - $t0).TotalSeconds, 1), $ini.Nota) $(if ($ini.Ok) { 'Green' } else { 'Red' })
if (-not $ini.Ok) { Set-Content -Path (Join-Path $raiz 'Probar-CpuVerif_resultado.txt') -Value $sal -Encoding UTF8; return }

function Caso {
    param([string]$Nombre, [string]$Args2, [int]$Seg, $Esperado)
    $d = Join-Path $dir ($Nombre -replace '[^A-Za-z0-9]', '_')
    New-Item -ItemType Directory -Path $d -Force | Out-Null
    Dec ''
    Dec ('--- Caso: {0} (esperado: codigo {1}) ---' -f $Nombre, $Esperado) 'Cyan'
    $p = Start-Process -FilePath $ini.Exe -ArgumentList ('{0} --dir "{1}"' -f $Args2, $d) -WorkingDirectory $d -PassThru -WindowStyle Hidden
    try { [void]$p.Handle } catch { }
    [void]$p.WaitForExit(($Seg + 60) * 1000)
    $cod = $null
    try { if ($p.HasExited) { $cod = $p.ExitCode } else { $p.Kill() } } catch { }
    $est = Read-CpuVerifEstado $d
    $ev = Get-ResultadoVerificadorCpu -W $null -Est $est -Codigo $cod -Dir $d -Seg $Seg
    $ok = ($cod -eq $Esperado)
    Dec ('Codigo de salida: {0} -> {1}' -f $cod, $(if ($ok) { 'COINCIDE' } else { 'NO COINCIDE' })) $(if ($ok) { 'Green' } else { 'Red' })
    Dec ('Estado: {0} | {1}' -f $ev.Estado, $ev.Detalle)
    foreach ($x in @($ev.Extra)) { Dec ('   + ' + $x) }
    if ($est.Existe) { Dec ('estado.txt: ' + ((@('segundos', 'hilos', 'afinidad', 'iter_total', 'errores') | ForEach-Object { '{0}={1}' -f $_, $est[$_] }) -join ' | ')) }
}
Caso 'Autocomprobacion' '--soloautotest' 5 0
Caso 'Normal 20 s' '--seg 20' 20 0
Caso 'Error inyectado' '--seg 10 --inyectar' 10 2
Caso 'Argumento invalido' '--malo' 5 91

Dec ''
Dec '--- Clasificacion de como muere un proceso ---' 'Cyan'
foreach ($t in @(@(-1073741819, $true), @(-1073741819, $false), @(-1073741510, $true), @(-1073741515, $false), @(1, $true), @($null, $true))) {
    $r = Get-ClasifProceso -Nombre 'X' -Codigo $t[0] -Trabajo $t[1]
    Dec ('codigo {0} | trabajo={1} -> {2}/{3} {4}' -f $t[0], $t[1], $r.Estado, $r.Clase, $r.Codigo)
}
Dec 'Esperado: 0xC0000005+trabajo=FAIL/HARDWARE; sin trabajo=NA/NO_ARRANCO; 0xC000013A=NA; 0xC0000135 sin trabajo=NA; codigo 1 y sin codigo=NA/OTRA.'
Set-Content -Path (Join-Path $raiz 'Probar-CpuVerif_resultado.txt') -Value $sal -Encoding UTF8
Write-Host ''
Write-Host 'Listo. Pasame Probar-CpuVerif_resultado.txt.' -ForegroundColor Green
