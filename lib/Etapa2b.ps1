# Etapa2b.ps1 - Pruebas de estrés: fases (CPU, GPU, CPU+GPU, disco) y orquestador
# Compatible con Windows PowerShell 5.0 o superior. Guardar siempre como UTF-8 con BOM.

# Paso 10: verificador de CPU propio (complemento de Prime95)
if ($PSScriptRoot -and (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'CpuTest.ps1'))) { . (Join-Path $PSScriptRoot 'CpuTest.ps1') }

function Invoke-ComplementoCpu {
    # Corre el verificador de CPU propio cuando Prime95 no deja verificaciones. Nunca rompe la fase.
    param([string]$S, [int]$Min, [string]$Motivo)
    if (-not (Get-Command Invoke-VerificadorCpu -ErrorAction SilentlyContinue)) { return @() }
    if ($script:Ctx.Estres.Corte) { return @() }
    try { return @(Invoke-VerificadorCpu -S $S -Seg (Get-SegVerificador -Min $Min) -Motivo $Motivo) }
    catch { return @(New-Check $S 'cpuv.error' 'Verificador de CPU propio' 'NA' ('No se pudo correr el verificador: ' + $_.Exception.Message)) }
}

function Get-Herramienta {
    param([string]$Nombre)
    $p = $null
    if ($script:Ctx.Env -and $script:Ctx.Env.Herramientas) { $p = $script:Ctx.Env.Herramientas.$Nombre }
    if ($p -and (Test-Path -LiteralPath $p)) { return [string]$p }
    return $null
}

function Set-EstadoEstres {
    # Deja una marca en disco: si el equipo se apaga o reinicia durante la prueba, se detecta al volver a abrir el programa.
    param([string]$Fase)
    try {
        $o = [ordered]@{ Equipo = $env:COMPUTERNAME; Inicio = $script:Ctx.Estres.Inicio.ToString('yyyy-MM-dd HH:mm:ss'); Fase = $Fase }
        $o | ConvertTo-Json | Out-File -FilePath (Join-Path $script:Ctx.RunDir 'estres_en_curso.json') -Encoding UTF8
    } catch { }
}

function Clear-EstadoEstres {
    try { Remove-Item -Path (Join-Path $script:Ctx.RunDir 'estres_en_curso.json') -Force -ErrorAction SilentlyContinue } catch { }
}

function Test-ConCargador {
    $bat = @(Get-CimSafe -ClassName 'Win32_Battery')
    if ($bat.Count -eq 0) { return $true }
    $st = [int]$bat[0].BatteryStatus
    return ($st -notin 1, 4, 5)
}

function Enable-PruebaEnergia {
    # Mantiene la PC despierta con SetThreadExecutionState (sistema y pantalla). NO cambia el plan de energía:
    # el estado vale solo para este hilo, así que Windows lo libera solo si el script se cae.
    $st = $script:Ctx.Estres
    $st.PlanOriginal = $null
    $ok = $false
    try {
        Add-Type -Namespace DinTech -Name Power -MemberDefinition '[System.Runtime.InteropServices.DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint esFlags);' -ErrorAction Stop
    } catch { }
    try { $prev = [DinTech.Power]::SetThreadExecutionState([uint32]2147483651); $ok = ($prev -ne 0) } catch { $ok = $false }   # ES_CONTINUOUS | ES_SYSTEM_REQUIRED | ES_DISPLAY_REQUIRED
    $plan = ''
    try { $plan = ((& powercfg.exe /getactivescheme) -join ' ') } catch { }
    if ($ok) { Write-Log 'INFO' ('PC mantenida despierta con SetThreadExecutionState. Plan de energía sin cambios: ' + $plan) }
    else { Write-Log 'WARN' 'No se pudo mantener la PC despierta (SetThreadExecutionState). Evitá que se suspenda durante la prueba.' }
}

function Restore-PruebaEnergia {
    $st = $script:Ctx.Estres
    try { [void][DinTech.Power]::SetThreadExecutionState([uint32]2147483648) } catch { }   # ES_CONTINUOUS solo: vuelve al comportamiento normal
    try { if ($st.PlanOriginal) { & powercfg.exe /setactive $st.PlanOriginal 2>&1 | Out-Null } } catch { }
}

# ---------------------------------------------------------------------------------- Prime95
function Start-Prime95 {
    param([string]$Dir, [int]$MinFft, [int]$MaxFft)
    $exe = Get-Herramienta 'Prime95'
    if (-not $exe) { return $null }
    New-Item -ItemType Directory -Path $Dir -Force | Out-Null
    $hilos = [Environment]::ProcessorCount
    $cfg = @('V24OptionsConverted=1', 'StressTester=1', 'UsePrimenet=0', "MinTortureFFT=$MinFft", "MaxTortureFFT=$MaxFft",
             'TortureMem=0', 'TortureTime=1', "TortureThreads=$hilos", 'TortureHyperthreading=1')
    Set-Content -Path (Join-Path $Dir 'prime.txt') -Value $cfg -Encoding ASCII
    try {
        $pr = Start-Process -FilePath $exe -ArgumentList ('-t -W"{0}"' -f $Dir) -WorkingDirectory $Dir -PassThru
        try { [void]$pr.Handle } catch { }
        return $pr
    } catch { return $null }
}

function Read-Prime95Results {
    param([string]$Dir, [datetime]$Desde = [datetime]'2000-01-01')
    $o = @{ Existe = $false; Errores = @(); Aprobadas = 0; Donde = '' }
    $exe = Get-Herramienta 'Prime95'
    $cand = @((Join-Path $Dir 'results.txt'))
    if ($exe) { $cand += (Join-Path (Split-Path -Path $exe -Parent) 'results.txt') }
    # Evidencia para diagnosticar: qué archivos dejó Prime95
    try {
        $lista = @()
        foreach ($d in @($Dir, $(if ($exe) { Split-Path -Path $exe -Parent }))) {
            if ($d -and (Test-Path -LiteralPath $d)) { $lista += @(Get-ChildItem -Path $d -File -ErrorAction SilentlyContinue | ForEach-Object { '{0} | {1} | {2} bytes' -f $_.FullName, $_.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'), $_.Length }) }
        }
        Set-Content -Path (Join-Path $script:Ctx.LogsDir ('prime95_archivos_' + (Split-Path -Path $Dir -Leaf) + '.txt')) -Value $lista -Encoding UTF8
    } catch { }
    foreach ($f in $cand) {
        if (-not (Test-Path -LiteralPath $f)) { continue }
        if ((Get-Item -LiteralPath $f).LastWriteTime -lt $Desde.AddMinutes(-1)) { continue }
        $lineas = @(Get-Content -Path $f -ErrorAction SilentlyContinue)
        $o.Existe = $true
        $o.Donde = $f
        $o.Errores = @($lineas | Where-Object { $_ -match 'ERROR|FATAL|Hardware failure|Possible hardware|mismatch|Rounding was' })
        $o.Aprobadas = @($lineas | Where-Object { $_ -match 'passed' }).Count
        break
    }
    return $o
}

# ---------------------------------------------------------------------------------- FurMark
function Get-ResolucionNativa {
    $v = @(Get-CimSafe -ClassName 'Win32_VideoController' | Where-Object { $_.CurrentHorizontalResolution -and $_.CurrentVerticalResolution -and ([string]$_.Name -notmatch 'IDDCX|Virtual|Remote|Parsec|Citrix') })
    if ($v.Count -gt 0) { return @{ W = [int]$v[0].CurrentHorizontalResolution; H = [int]$v[0].CurrentVerticalResolution } }
    return @{ W = 1920; H = 1080 }
}

function Start-FurMark {
    # Prueba de humo: ventana de 1280x720 (más liviana). Resto de los modos: pantalla completa a resolución nativa con MSAA.
    param([string]$Dir, [int]$Seg)
    $exe = Get-Herramienta 'FurMark 2'
    if (-not $exe) { return $null }
    New-Item -ItemType Directory -Path $Dir -Force | Out-Null
    $liviana = ($script:Ctx.Estres.Modo -and $script:Ctx.Estres.Modo.Id -eq 'Prueba')
    if ($liviana) {
        $a = ('--demo furmark-gl --width 1280 --height 720 --max-time {0} --log-gpu-data --export-dir "{1}" --no-score-box' -f $Seg, $Dir)
    } else {
        $res = Get-ResolucionNativa
        $a = ('--demo furmark-gl --width {0} --height {1} --fullscreen --msaa {2} --max-time {3} --log-gpu-data --export-dir "{4}" --no-score-box' -f $res.W, $res.H, $script:GpuMsaa, $Seg, $Dir)
    }
    if ($script:Ctx.Env -and $script:Ctx.Env.Energia -and $script:Ctx.Env.Energia.TieneBateria) { $a += ' --hpgfx 1' }
    try {
        $pr = Start-Process -FilePath $exe -ArgumentList $a -WorkingDirectory (Split-Path -Path $exe -Parent) -PassThru
        try { [void]$pr.Handle } catch { }
        return $pr
    } catch { return $null }
}

function Read-FurmarkCsv {
    # El nombre de las columnas del CSV de FurMark no está documentado: se busca por palabras clave.
    param([string]$Dir)
    $o = $null
    try {
        $f = @(Get-ChildItem -Path $Dir -Filter '*.csv' -Recurse -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1)
        if ($f.Count -eq 0) { return $null }
        $rows = @(Import-Csv -Path $f[0].FullName -ErrorAction Stop)
        if ($rows.Count -eq 0) { return $null }
        $cols = @($rows[0].PSObject.Properties | ForEach-Object { $_.Name })
        $cT = $cols | Where-Object { $_ -match 'temp' } | Select-Object -First 1
        $cL = $cols | Where-Object { $_ -match 'usage|load|util' } | Select-Object -First 1
        $cC = $cols | Where-Object { $_ -match 'clock|freq' } | Select-Object -First 1
        $cP = $cols | Where-Object { $_ -match 'power|watt' } | Select-Object -First 1
        $o = @{ Archivo = $f[0].Name; TempMax = $null; TempAvg = $null; CargaAvg = $null; RelojAvg = $null; PotenciaMax = $null; Filas = $rows.Count }
        if ($cT) { $v = @($rows | ForEach-Object { ConvertTo-Num $_.$cT } | Where-Object { $_ -ne $null }); if ($v.Count -gt 0) { $o.TempMax = ($v | Measure-Object -Maximum).Maximum; $o.TempAvg = ($v | Measure-Object -Average).Average } }
        if ($cL) { $v = @($rows | ForEach-Object { ConvertTo-Num $_.$cL } | Where-Object { $_ -ne $null }); if ($v.Count -gt 0) { $o.CargaAvg = ($v | Measure-Object -Average).Average } }
        if ($cC) { $v = @($rows | ForEach-Object { ConvertTo-Num $_.$cC } | Where-Object { $_ -ne $null }); if ($v.Count -gt 0) { $o.RelojAvg = ($v | Measure-Object -Average).Average } }
        if ($cP) { $v = @($rows | ForEach-Object { ConvertTo-Num $_.$cP } | Where-Object { $_ -ne $null }); if ($v.Count -gt 0) { $o.PotenciaMax = ($v | Measure-Object -Maximum).Maximum } }
    } catch { return $null }
    return $o
}

# ---------------------------------------------------------------------------------- Resultados honestos y confirmación
function Get-ConfirmSeg {
    # Duración de la pasada corta de confirmación (60 a 120 s).
    param([int]$Dur)
    $n = 90
    if ($Dur -le 60) { $n = 60 }
    $n = [int]($n * (Get-Escala))
    if ($n -lt 10) { $n = 10 }
    return $n
}

function Resolve-GpuIntentar {
    # $true si hay que probar la GPU. Con GPU solo integrada FurMark es opcional: se pregunta una sola vez («intentar»).
    $st = $script:Ctx.Estres
    if ($st.GpuIntentar -ne $null) { return [bool]$st.GpuIntentar }
    if (-not $st.GpuInfo) { $st.GpuInfo = Get-GpuInfo }
    $r = $true
    if ($st.GpuInfo.Clase -eq 'integrada' -and -not $script:Ctx.Auto -and (Get-Command -Name 'Read-SiNo' -ErrorAction SilentlyContinue)) {
        Write-Host ''
        $r = Read-SiNo ('Este equipo solo tiene GPU integrada ({0}). FurMark es opcional y puede no arrancar. Intentarlo?' -f $st.GpuInfo.Texto) $true
    }
    $st.GpuIntentar = $r
    return $r
}

function Get-ResultadoPrime95 {
    # Evalúa una pasada de Prime95 sin falsa tranquilidad. Devuelve @{ Estado; Detalle; Extra; ErrorReal }.
    param($W, $R, [bool]$Gpu, [string]$TxtError, [string]$TxtOk)
    $o = @{ Estado = 'OK'; Detalle = ''; Extra = @(); ErrorReal = $false; SinVerificar = $false }
    $minReal = [math]::Round($W.SegReales / 60, 1)
    if ($W.PorTemperatura) {
        $o.Estado = 'FAIL'; $o.Detalle = $W.Motivo
        return $o
    }
    if ($W.PorCierre) {
        $cz = @($W.CerroSolo | Where-Object { $_.Nombre -eq 'Prime95' } | Select-Object -First 1)
        $seg = [int]$W.SegReales
        $cod = $null
        if ($cz.Count -gt 0) { $seg = [int]$cz[0].Seg; $cod = $cz[0].Codigo }
        $cl = Get-ClasifCierre -Nombre 'Prime95' -Desde $W.Inicio -Hasta $W.Inicio.AddSeconds($seg) -Codigo $cod -Gpu $Gpu
        if ($cl.Fallo) {
            $o.Estado = 'FAIL'; $o.ErrorReal = $true
            $o.Detalle = ('Prime95 se cerró solo a los {0} s y Windows registró evidencia del problema.' -f $seg)
            $o.Extra = @($cl.Evidencia)
        } else {
            $o.Estado = 'NA'
            $o.SinVerificar = $true
            $o.Detalle = ('Prime95 se cerró solo a los {0} s, sin errores de hardware en el registro de Windows ni código de falla: no se puede atribuir a la CPU. La CPU no quedó probada.' -f $seg)
            if (-not $cl.EventosLegibles) { $o.Extra = @('No se pudo leer el registro de eventos para corroborar.') }
        }
        return $o
    }
    if ($R.Errores.Count -gt 0) {
        $o.Estado = 'FAIL'; $o.ErrorReal = $true
        $o.Detalle = ($TxtError -f $R.Errores.Count)
        $o.Extra = @(Format-Lista $R.Errores 8)
        return $o
    }
    if (-not $R.Existe -or $R.Aprobadas -eq 0) {
        $nota = ' results.txt no tiene ninguna verificación aprobada.'
        if (-not $R.Existe) { $nota = ' Prime95 no dejó results.txt en esta corrida (en pruebas cortas puede no llegar a completar una verificación); la carga de CPU sí se midió.' }
        $o.Estado = 'INFO'
        $o.SinVerificar = $true
        if ($minReal -ge 15) { $o.Estado = 'WARN' }
        $o.Detalle = ('{0} min sin errores informados, pero SIN VERIFICAR: Prime95 no registró ninguna verificación completa.{1}' -f $minReal, $nota)
        return $o
    }
    $o.Detalle = ($TxtOk -f $minReal, $R.Aprobadas)
    return $o
}

function Get-ResultadoCierreFurMark {
    # FurMark se cerró antes de tiempo: FAIL solo con evidencia corroborante; si no, NA (la GPU no quedó probada).
    param($W, $Exit, [int]$Dur, [string]$Clase)
    $o = @{ Estado = 'NA'; Detalle = ''; Extra = @(); ErrorReal = $false }
    $cz = @($W.CerroSolo | Where-Object { $_.Nombre -eq 'FurMark' } | Select-Object -First 1)
    $seg = [int]$W.SegReales
    $cod = $Exit
    if ($cz.Count -gt 0) { $seg = [int]$cz[0].Seg; if ($cz[0].Codigo -ne $null) { $cod = $cz[0].Codigo } }
    $cl = Get-ClasifCierre -Nombre 'FurMark' -Desde $W.Inicio -Hasta $W.Inicio.AddSeconds($seg) -Codigo $cod -Gpu $true
    if ($cl.Fallo) {
        $o.Estado = 'FAIL'; $o.ErrorReal = $true
        $o.Detalle = ('FurMark se cerró solo a los {0} s de {1} s previstos y Windows registró evidencia (cuelgue o falla del controlador de video).' -f $seg, $Dur)
        $o.Extra = @($cl.Evidencia)
        return $o
    }
    if ($Clase -eq 'integrada' -and $seg -lt 15) {
        $o.Detalle = ('FurMark no pudo iniciar en GPU integrada (se cerró a los {0} s, sin errores de video en el registro). La GPU no se probó; no es una falla de hardware.' -f $seg)
    } else {
        $o.Detalle = ('FurMark se cerró solo a los {0} s de {1} s previstos, sin errores de video ni de hardware en el registro y sin código de falla de Windows: no se puede atribuir a la GPU (puede ser la herramienta, el controlador o OpenGL/Vulkan). La GPU no quedó probada.' -f $seg, $Dur)
    }
    $o.Extra = @('FurMark necesita OpenGL 3.2 o Vulkan 1.1, el controlador de video del fabricante y Visual C++ 2015-2022.')
    if ($cl.Codigo) { $o.Extra += ('Código de salida de FurMark: {0}' -f $cl.Codigo) }
    if (-not $cl.EventosLegibles) { $o.Extra += 'No se pudo leer el registro de eventos para corroborar.' }
    return $o
}

function Invoke-PasadaCorta {
    # Repite una pasada corta (60 a 120 s) de las mismas herramientas para confirmar un error real.
    # Tipo: CPU, RAM, GPU o COMBO. Devuelve @{ Repite; Pudo; Detalle }.
    param([string]$Tipo, [int]$Seg, [int]$MinFft = 4, [int]$MaxFft = 8192)
    $st = $script:Ctx.Estres
    $res = @{ Repite = $false; Pudo = $true; Detalle = @() }
    $usaCpu = ($Tipo -ne 'GPU')
    $usaGpu = ($Tipo -eq 'GPU' -or $Tipo -eq 'COMBO')
    $dirP = Join-Path $st.DirEstres ('confirmacion_' + $Tipo.ToLower() + '_prime95')
    $dirF = Join-Path $st.DirEstres ('confirmacion_' + $Tipo.ToLower() + '_furmark')
    $desde = Get-Date
    $pc = $null; $pg = $null
    $procs = @()
    $w = $null
    Set-EstadoEstres ('Confirmación ' + $Tipo)
    try {
        if ($usaCpu) {
            $pc = Start-Prime95 -Dir $dirP -MinFft $MinFft -MaxFft $MaxFft
            if ($pc) { $procs += @{ Nombre = 'Prime95'; Proc = $pc; Persistente = $true; SalidaPropia = $false } }
        }
        if ($usaGpu) {
            if ($pc) { Start-Sleep -Seconds 2 }
            $pg = Start-FurMark -Dir $dirF -Seg $Seg
            if ($pg) { $procs += @{ Nombre = 'FurMark'; Proc = $pg; Persistente = $false; SalidaPropia = $true } }
        }
        if ($procs.Count -eq 0) { $res.Pudo = $false; return $res }
        $w = Watch-Fase -Fase ($Tipo + '-confirm') -DuracionSeg $Seg -Procesos $procs -UsaCpu $usaCpu -UsaGpu $usaGpu -SeguirSiTerminaPropia ($Tipo -eq 'COMBO') -Capturas $false
    } finally { Stop-Proc $pc; Stop-Proc $pg }
    Start-Sleep -Milliseconds 500
    if ($usaCpu) {
        $r = Read-Prime95Results -Dir $dirP -Desde $desde
        if ($r.Errores.Count -gt 0) {
            $res.Repite = $true
            $res.Detalle += ('Prime95 informó {0} error(es) de cálculo en la pasada de confirmación' -f $r.Errores.Count)
            $res.Detalle += @(Format-Lista $r.Errores 4)
        }
    }
    if ($w) {
        foreach ($cz in @($w.CerroSolo)) {
            $cl = Get-ClasifCierre -Nombre $cz.Nombre -Desde $w.Inicio -Hasta $w.Inicio.AddSeconds([int]$cz.Seg) -Codigo $cz.Codigo -Gpu ($cz.Nombre -eq 'FurMark')
            if ($cl.Fallo) {
                $res.Repite = $true
                $res.Detalle += ('{0} se cerró solo a los {1} s en la confirmación, con evidencia:' -f $cz.Nombre, $cz.Seg)
                $res.Detalle += @($cl.Evidencia)
            }
        }
    }
    return $res
}

function New-CheckConConfirmacion {
    # Si hay un error real: repite una pasada corta antes de dar FALLA. Si se repite, FALLA confirmada; si no, REVISAR.
    param([string]$S, [string]$Id, [string]$Titulo, $Ev, [string]$Tipo, [int]$Dur, [int]$MinFft = 4, [int]$MaxFft = 8192)
    if (-not $Ev.ErrorReal) { return (New-Check $S $Id $Titulo $Ev.Estado $Ev.Detalle @($Ev.Extra)) }
    $seg = Get-ConfirmSeg $Dur
    Write-Host ("      Se detectó un error: se repite una pasada corta de {0} s para confirmarlo..." -f $seg) -ForegroundColor Yellow
    $cf = Invoke-PasadaCorta -Tipo $Tipo -Seg $seg -MinFft $MinFft -MaxFft $MaxFft
    $extra = @($Ev.Extra)
    if (-not $cf.Pudo) {
        return (New-Check $S $Id $Titulo 'REVISAR' ($Ev.Detalle + ' No se pudo repetir la prueba para confirmarlo: repetirla a mano antes de dar la falla.') $extra)
    }
    if ($cf.Repite) {
        $extra += ('Confirmación ({0} s):' -f $seg)
        $extra += @($cf.Detalle)
        return (New-Check $S $Id $Titulo 'FAIL' ($Ev.Detalle + (' CONFIRMADO: se repitió en la pasada de confirmación de {0} s.' -f $seg)) $extra)
    }
    return (New-Check $S $Id $Titulo 'REVISAR' ($Ev.Detalle + (' No se repitió en la pasada de confirmación de {0} s: posible falso positivo. Repetir la prueba en modo Extendido antes de dar la falla.' -f $seg)) $extra)
}

# ---------------------------------------------------------------------------------- Fase CPU
function Invoke-FaseCpu {
    param([int]$Min)
    $S = 'Estrés: CPU y RAM (Prime95)'
    $c = @()
    if (-not (Get-Herramienta 'Prime95')) {
        $c += New-Check $S 'cpu.herr' 'Prime95' 'NA' 'Prime95 no está en tools. Ejecutar Preparar-Herramientas.bat.'
        $c += @(Invoke-ComplementoCpu -S $S -Min $Min -Motivo ': Prime95 no está disponible')
        return $c
    }
    $dur = [int]($Min * 60 * (Get-Escala))
    if ($dur -lt 10) { $dur = 10 }
    $dir = Join-Path $script:Ctx.Estres.DirEstres 'cpu_prime95'
    Write-Host ''
    Write-Host ("=== FASE CPU y RAM: {0} min (Prime95, mezcla de tamaños) ===" -f $Min) -ForegroundColor Cyan
    Set-EstadoEstres 'CPU'
    $desde = Get-Date
    $p = Start-Prime95 -Dir $dir -MinFft 4 -MaxFft 8192
    if (-not $p) {
        $c += New-Check $S 'cpu.inicio' 'Prime95' 'NA' 'No se pudo iniciar Prime95: la CPU no se probó.'
        $c += @(Invoke-ComplementoCpu -S $S -Min $Min -Motivo ': Prime95 no pudo iniciar')
        return $c
    }
    try {
        $w = Watch-Fase -Fase 'CPU' -DuracionSeg $dur -Procesos @(@{ Nombre = 'Prime95'; Proc = $p; Persistente = $true; SalidaPropia = $false }) -UsaCpu $true -UsaGpu $false
    } finally { Stop-Proc $p }
    Start-Sleep -Milliseconds 500
    $r = Read-Prime95Results -Dir $dir -Desde $desde
    $ev = Get-ResultadoPrime95 -W $w -R $r -Gpu $false -TxtError 'Prime95 informó {0} error(es) de cálculo: CPU, RAM o fuente inestable.' -TxtOk '{0} min sin errores de cálculo ({1} verificaciones aprobadas).'
    $c += New-CheckConConfirmacion -S $S -Id 'cpu.resultado' -Titulo 'Resultado de Prime95' -Ev $ev -Tipo 'CPU' -Dur $dur -MinFft 4 -MaxFft 8192
    $noProbada = ($w.PorCierre -and $ev.Estado -eq 'NA')
    if (-not $noProbada) {
        if ($w.CargaBaja) {
            $c += New-Check $S 'cpu.carga' 'Carga real de la CPU' 'WARN' ("La CPU promedió {0}% durante la prueba: Prime95 puede no haber arrancado bien (¿cuadro de diálogo abierto?). Ver capturas." -f $w.CargaPromedio)
        } elseif ($w.CargaPromedio -ne $null) {
            $c += New-Check $S 'cpu.carga' 'Carga real de la CPU' 'OK' ("Promedio {0}% durante la prueba" -f $w.CargaPromedio)
        }
        $c += @(New-ChecksTermicos -Fase 'CPU' -Seccion $S -UsaCpu $true -UsaGpu $false)
    }
    if ($ev.SinVerificar -and -not $w.PorTemperatura) {
        # Paso 10: Prime95 no dejó verificaciones -> el verificador propio completa la prueba de CPU
        $c += @(Invoke-ComplementoCpu -S $S -Min $Min -Motivo ': Prime95 no dejó verificaciones')
    }
    $c += New-CheckEventos -Seccion $S -Id 'cpu.eventos' -Desde $desde
    return $c
}

# ---------------------------------------------------------------------------------- Fase GPU
function Invoke-FaseGpu {
    param([int]$Min)
    $S = 'Estrés: GPU (FurMark)'
    $c = @()
    $exe = Get-Herramienta 'FurMark 2'
    if (-not $exe) {
        return @(New-Check $S 'gpu.herr' 'FurMark' 'NA' 'FurMark no está en tools. Ejecutar Preparar-Herramientas.bat.')
    }
    if (-not (Resolve-GpuIntentar)) {
        return @(New-Check $S 'gpu.omitida' 'FurMark' 'NA' 'GPU integrada: FurMark es opcional y se omitió a pedido. La GPU no se probó.')
    }
    $clase = [string]$script:Ctx.Estres.GpuInfo.Clase
    $dur = [int]($Min * 60 * (Get-Escala))
    if ($dur -lt 10) { $dur = 10 }
    $dir = Join-Path $script:Ctx.Estres.DirEstres 'gpu_furmark'
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    Write-Host ''
    Write-Host ("=== FASE GPU: {0} min (FurMark) ===" -f $Min) -ForegroundColor Cyan
    [void](Invoke-ToolCapture -Exe $exe -Arguments '--gpuinfo' -OutFile (Join-Path $script:Ctx.LogsDir 'furmark_gpuinfo.txt') -TimeoutSec 40)
    Set-EstadoEstres 'GPU'
    $desde = Get-Date
    $p = Start-FurMark -Dir $dir -Seg $dur
    if (-not $p) { return @(New-Check $S 'gpu.inicio' 'FurMark' 'NA' 'No se pudo iniciar FurMark: la GPU no se probó.') }
    $exit = $null
    try {
        $w = Watch-Fase -Fase 'GPU' -DuracionSeg $dur -Procesos @(@{ Nombre = 'FurMark'; Proc = $p; Persistente = $false; SalidaPropia = $true }) -UsaCpu $false -UsaGpu $true
        try { if ($p.HasExited) { $exit = $p.ExitCode } } catch { }
    } finally { Stop-Proc $p }
    $csv = Read-FurmarkCsv -Dir $dir
    $minReal = [math]::Round($w.SegReales / 60, 1)
    $cerro = ((@($w.CerroSolo | Where-Object { $_.Nombre -eq 'FurMark' }).Count -gt 0) -or (-not $w.Abortada -and $w.SegReales -lt ($dur - 8)))
    $cargoGpu = $true

    if ($w.PorTemperatura) {
        $c += New-Check $S 'gpu.resultado' 'Resultado de FurMark' 'FAIL' $w.Motivo
    } elseif ($cerro) {
        $rc = Get-ResultadoCierreFurMark -W $w -Exit $exit -Dur $dur -Clase $clase
        $c += New-CheckConConfirmacion -S $S -Id 'gpu.resultado' -Titulo 'Resultado de FurMark' -Ev $rc -Tipo 'GPU' -Dur $dur
        $cargoGpu = $rc.ErrorReal
    } else {
        $uso = Get-UsoGpu -Fase 'GPU' -GpuCsv $csv
        if ($uso.Prom -ne $null) {
            if ($uso.NoCargo) {
                $c += New-Check $S 'gpu.resultado' 'Resultado de FurMark' 'NA' ("FurMark corrió {0} min pero no cargó la GPU (uso 3D promedio {1}%): no cuenta como prueba de la GPU." -f $minReal, $uso.Prom)
                $cargoGpu = $false
            } else {
                $c += New-Check $S 'gpu.resultado' 'Resultado de FurMark' 'OK' ("Completó {0} min sin cierres inesperados" -f $minReal)
            }
            $estU = 'OK'
            if ($uso.NoCargo) { $estU = 'NA' }
            $c += New-Check $S 'gpu.uso' 'Uso 3D de la GPU durante la prueba' $estU ("Promedio {0}% (fuente: {1}; menos de 20% = la herramienta no cargó la placa)" -f $uso.Prom, $uso.Fuente)
        } else {
            $c += New-Check $S 'gpu.resultado' 'Resultado de FurMark' 'OK' ("Completó {0} min sin cierres inesperados (sin contador de uso de la GPU para verificar la carga)" -f $minReal)
        }
    }
    if ($cargoGpu) {
        if ($csv) {
            $ex = @()
            if ($csv.TempMax -ne $null) { $ex += ("Temperatura máxima: {0} °C" -f [math]::Round($csv.TempMax, 0)) }
            if ($csv.CargaAvg -ne $null) { $ex += ("Carga promedio: {0}%" -f [math]::Round($csv.CargaAvg, 0)) }
            if ($csv.RelojAvg -ne $null) { $ex += ("Reloj promedio: {0}" -f [math]::Round($csv.RelojAvg, 0)) }
            if ($csv.PotenciaMax -ne $null) { $ex += ("Potencia máxima: {0}" -f [math]::Round($csv.PotenciaMax, 0)) }
            $c += New-Check $S 'gpu.registro' 'Registro de la GPU (FurMark)' 'INFO' ("{0} muestras en {1}" -f $csv.Filas, $csv.Archivo) $ex
        }
        $c += @(New-ChecksTermicos -Fase 'GPU' -Seccion $S -UsaCpu $false -UsaGpu $true -GpuCsv $csv)
    } else {
        $c += New-Check $S 'term.gpu.GPU' 'Temperatura de GPU' 'NA' 'La GPU no estuvo bajo carga real: la temperatura no corresponde a la prueba.'
    }
    $c += New-CheckEventos -Seccion $S -Id 'gpu.eventos' -Desde $desde
    return $c
}

# ---------------------------------------------------------------------------------- Fase CPU+GPU
function Invoke-FaseCombo {
    param([int]$Min)
    $S = 'Estrés: CPU + GPU juntas'
    $c = @()
    if (-not (Get-Herramienta 'Prime95')) {
        return @(New-Check $S 'combo.herr' 'CPU + GPU' 'NA' 'Prime95 no está en tools. Ejecutar Preparar-Herramientas.bat.')
    }
    $hayFur = [bool](Get-Herramienta 'FurMark 2')
    $queGpu = $false
    if ($hayFur) { $queGpu = Resolve-GpuIntentar }
    $clase = ''
    if ($script:Ctx.Estres.GpuInfo) { $clase = [string]$script:Ctx.Estres.GpuInfo.Clase }
    $dur = [int]($Min * 60 * (Get-Escala))
    if ($dur -lt 10) { $dur = 10 }
    $dirC = Join-Path $script:Ctx.Estres.DirEstres 'combo_prime95'
    $dirG = Join-Path $script:Ctx.Estres.DirEstres 'combo_furmark'
    Write-Host ''
    Write-Host ("=== FASE CPU + GPU JUNTAS: {0} min (el peor caso térmico) ===" -f $Min) -ForegroundColor Cyan
    if (-not $queGpu) { Write-Host '      La GPU no se va a probar en esta fase: corre solo la CPU.' -ForegroundColor Yellow }
    Set-EstadoEstres 'CPU+GPU'
    $desde = Get-Date
    $pc = Start-Prime95 -Dir $dirC -MinFft 32 -MaxFft 1024
    $pg = $null
    if ($queGpu -and $pc) {
        Start-Sleep -Seconds 2
        $pg = Start-FurMark -Dir $dirG -Seg $dur
    }
    if (-not $pc) {
        Stop-Proc $pg
        return @(New-Check $S 'combo.inicio' 'CPU + GPU' 'NA' 'No se pudo iniciar Prime95: la fase no se probó.')
    }
    $procs = @(@{ Nombre = 'Prime95'; Proc = $pc; Persistente = $true; SalidaPropia = $false })
    if ($pg) { $procs += @{ Nombre = 'FurMark'; Proc = $pg; Persistente = $false; SalidaPropia = $true } }
    $exitG = $null
    try {
        $w = Watch-Fase -Fase 'CPU+GPU' -DuracionSeg $dur -Procesos $procs -UsaCpu $true -UsaGpu ($pg -ne $null) -SeguirSiTerminaPropia $true
        if ($pg) { try { if ($pg.HasExited) { $exitG = $pg.ExitCode } } catch { } }
    } finally { Stop-Proc $pc; Stop-Proc $pg }
    Start-Sleep -Milliseconds 500
    $r = Read-Prime95Results -Dir $dirC -Desde $desde
    $csv = $null
    if ($pg) { $csv = Read-FurmarkCsv -Dir $dirG }
    $cerroG = ($pg -ne $null -and (@($w.CerroSolo | Where-Object { $_.Nombre -eq 'FurMark' }).Count -gt 0))

    # GPU: resultado propio (nunca FAIL sin evidencia; si no corrió, NA y la fase queda como prueba de CPU)
    $gpuReal = $false
    if (-not $queGpu) {
        $c += New-Check $S 'combo.gpu' 'GPU en la fase combinada' 'NA' 'La GPU no se probó en esta fase (FurMark ausente u omitido a pedido): la fase corrió solo con la CPU.'
    } elseif (-not $pg) {
        $c += New-Check $S 'combo.gpu' 'GPU en la fase combinada' 'NA' 'No se pudo iniciar FurMark: la fase corrió solo con la CPU y la GPU no se probó.'
    } elseif ($cerroG) {
        $rc = Get-ResultadoCierreFurMark -W $w -Exit $exitG -Dur $dur -Clase $clase
        $c += New-CheckConConfirmacion -S $S -Id 'combo.gpu' -Titulo 'GPU en la fase combinada' -Ev $rc -Tipo 'GPU' -Dur $dur
        if (-not $rc.ErrorReal) { $c[$c.Count - 1].Detalle += ' El resto de la fase siguió solo con la CPU.' }
    } else {
        $uso = Get-UsoGpu -Fase 'CPU+GPU' -GpuCsv $csv
        if ($uso.NoCargo) {
            $c += New-Check $S 'combo.gpu' 'GPU en la fase combinada' 'NA' ("FurMark corrió pero no cargó la GPU (uso 3D promedio {0}%): no cuenta como prueba de la GPU." -f $uso.Prom)
        } else {
            $gpuReal = $true
            if ($uso.Prom -ne $null) { $c += New-Check $S 'combo.gpu' 'Uso 3D de la GPU durante la fase' 'OK' ("Promedio {0}% (fuente: {1})" -f $uso.Prom, $uso.Fuente) }
        }
    }

    # CPU (Prime95) en la fase combinada
    $tipoConf = 'CPU'
    $titulo = 'Resultado de la CPU en la fase combinada'
    $txtOk = '{0} min con la CPU al máximo, sin errores de cálculo ({1} verificaciones aprobadas). La GPU no quedó probada: ver su resultado.'
    $txtErr = 'Prime95 informó {0} error(es) de cálculo bajo carga: revisar fuente y refrigeración.'
    if ($gpuReal) {
        $tipoConf = 'COMBO'
        $titulo = 'Resultado de CPU + GPU'
        $txtOk = '{0} min con CPU y GPU al máximo, sin errores ni cierres ({1} verificaciones aprobadas)'
        $txtErr = 'Prime95 informó {0} error(es) de cálculo bajo carga combinada: revisar fuente y refrigeración.'
    }
    $ev = Get-ResultadoPrime95 -W $w -R $r -Gpu $gpuReal -TxtError $txtErr -TxtOk $txtOk
    $c += New-CheckConConfirmacion -S $S -Id 'combo.resultado' -Titulo $titulo -Ev $ev -Tipo $tipoConf -Dur $dur -MinFft 32 -MaxFft 1024
    $noProbada = ($w.PorCierre -and $ev.Estado -eq 'NA')
    if (-not $noProbada) {
        if ($w.CargaBaja) {
            $c += New-Check $S 'combo.carga' 'Carga real de la CPU' 'WARN' ("La CPU promedió {0}%: Prime95 puede no haber arrancado bien. Ver capturas." -f $w.CargaPromedio)
        }
        $c += @(New-ChecksTermicos -Fase 'CPU+GPU' -Seccion $S -UsaCpu $true -UsaGpu $gpuReal -GpuCsv $csv)
    }
    $c += New-CheckEventos -Seccion $S -Id 'combo.eventos' -Desde $desde
    return $c
}

# ---------------------------------------------------------------------------------- Fase RAM
function Invoke-FaseRam {
    # Prime95 con FFT grandes: exige mucho a la memoria. Es una buena prueba dentro de Windows,
    # pero MemTest86 (reiniciando desde pendrive) es más completa para descartar la RAM.
    param([int]$Min)
    $S = 'RAM en Windows (Prime95, FFT grandes)'
    $c = @()
    if (-not (Get-Herramienta 'Prime95')) {
        return @(New-Check $S 'ram.herr' 'Prime95' 'NA' 'Prime95 no está en tools. Ejecutar Preparar-Herramientas.bat.')
    }
    $dur = [int]($Min * 60 * (Get-Escala))
    if ($dur -lt 10) { $dur = 10 }
    $dir = Join-Path $script:Ctx.Estres.DirEstres 'ram_prime95'
    Write-Host ''
    Write-Host ("=== FASE RAM: {0} min (Prime95, FFT grandes) ===" -f $Min) -ForegroundColor Cyan
    Set-EstadoEstres 'RAM'
    $desde = Get-Date
    $p = Start-Prime95 -Dir $dir -MinFft 2048 -MaxFft 8192
    if (-not $p) { return @(New-Check $S 'ram.inicio' 'Prime95' 'NA' 'No se pudo iniciar Prime95: la RAM no se probó.') }
    try {
        $w = Watch-Fase -Fase 'RAM' -DuracionSeg $dur -Procesos @(@{ Nombre = 'Prime95'; Proc = $p; Persistente = $true; SalidaPropia = $false }) -UsaCpu $true -UsaGpu $false
    } finally { Stop-Proc $p }
    Start-Sleep -Milliseconds 500
    $r = Read-Prime95Results -Dir $dir -Desde $desde
    $ev = Get-ResultadoPrime95 -W $w -R $r -Gpu $false -TxtError 'Prime95 informó {0} error(es) de cálculo con la memoria exigida: RAM, controlador de memoria o fuente inestable. Confirmar con MemTest86.' -TxtOk '{0} min sin errores ({1} verificaciones aprobadas). Para descartar la RAM del todo conviene MemTest86.'
    $c += New-CheckConConfirmacion -S $S -Id 'ram.resultado' -Titulo 'Resultado de la prueba de RAM' -Ev $ev -Tipo 'RAM' -Dur $dur -MinFft 2048 -MaxFft 8192
    $noProbada = ($w.PorCierre -and $ev.Estado -eq 'NA')
    if (-not $noProbada) {
        if ($w.CargaBaja) { $c += New-Check $S 'ram.carga' 'Carga real de la CPU' 'WARN' ("La CPU promedió {0}%: Prime95 puede no haber arrancado bien. Ver capturas." -f $w.CargaPromedio) }
        $c += @(New-ChecksTermicos -Fase 'RAM' -Seccion $S -UsaCpu $true -UsaGpu $false)
    }
    $c += New-CheckEventos -Seccion $S -Id 'ram.eventos' -Desde $desde
    return $c
}

# ---------------------------------------------------------------------------------- Fase disco
function Read-DiskSpdTotal {
    param([string]$Text)
    $o = @{ MiBs = $null; Iops = $null; Lat = $null }
    $i = $Text.IndexOf('Total IO')
    if ($i -lt 0) { return $o }
    $sub = $Text.Substring($i)
    foreach ($l in ($sub -split "`n")) {
        if ($l -match '^\s*total:') {
            $f = ($l -replace '^\s*total:', '') -split '\|'
            if ($f.Count -ge 4) {
                $o.MiBs = ConvertTo-Num $f[2]
                $o.Iops = ConvertTo-Num $f[3]
                if ($f.Count -ge 5) { $o.Lat = ConvertTo-Num $f[4] }
            }
            break
        }
    }
    return $o
}

function Invoke-FaseDisco {
    param([int]$Seg)
    $S = 'Estrés: disco (DiskSpd)'
    $c = @()
    $exe = Get-Herramienta 'DiskSpd'
    if (-not $exe) { return @(New-Check $S 'disco.herr' 'DiskSpd' 'NA' 'DiskSpd no está en tools. Ejecutar Preparar-Herramientas.bat.') }
    $total = [int]($Seg * (Get-Escala))
    if ($total -lt 9) { $total = 9 }
    $each = [int][math]::Floor($total / 3)
    $drive = $env:SystemDrive
    if (-not $drive) { $drive = 'C:' }
    $vol = @(Get-CimSafe -ClassName 'Win32_LogicalDisk' -Filter ("DeviceID='{0}'" -f $drive))
    if ($vol.Count -gt 0 -and $vol[0].FreeSpace -lt 3GB) {
        # Si el disco del sistema no tiene lugar, se usa el disco fijo con más espacio libre
        $alt = @(Get-CimSafe -ClassName 'Win32_LogicalDisk' -Filter 'DriveType=3' | Where-Object { $_.FreeSpace -ge 3GB } | Sort-Object FreeSpace -Descending)
        if ($alt.Count -gt 0) {
            Write-Host ("      {0} no tiene lugar (menos de 3 GB libres): se prueba {1} en su lugar." -f $drive, $alt[0].DeviceID) -ForegroundColor Yellow
            $drive = [string]$alt[0].DeviceID
        } else {
            return @(New-Check $S 'disco.espacio' 'Espacio para la prueba' 'WARN' ("{0} tiene menos de 3 GB libres y no hay otro disco con lugar: no se puede crear el archivo de prueba." -f $drive))
        }
    }
    $dir = Join-Path ($drive + '\') 'DinTech-Check-test'
    $file = Join-Path $dir 'testfile.dat'
    Write-Host ''
    Write-Host ("=== FASE DISCO: {0} (DiskSpd, archivo de prueba de 1 GB) ===" -f $drive) -ForegroundColor Cyan
    Set-EstadoEstres 'Disco'
    $desde = Get-Date
    $t0 = Get-Date
    $tests = @(
        @{ N = 'Lectura secuencial (bloques de 1 MB)';  A = '-b1M -w0 -t1 -o4' },
        @{ N = 'Escritura secuencial (bloques de 1 MB)'; A = '-b1M -w100 -t1 -o4' },
        @{ N = 'Aleatorio 4 KB (70% lectura / 30% escritura)'; A = '-b4K -r -w30 -t4 -o8' }
    )
    $tipo = ''
    try { $tipo = [string]((Get-Partition -DriveLetter ($drive.TrimEnd(':')) -ErrorAction Stop | Get-Disk -ErrorAction Stop | Get-PhysicalDisk -ErrorAction Stop).MediaType) } catch { $tipo = '' }
    try {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $n = 0
        foreach ($t in $tests) {
            $n++
            Write-Host ("      {0} ({1} s)..." -f $t.N, $each) -ForegroundColor DarkGray
            $args2 = '-c1G -d{0} {1} -Sh -L "{2}"' -f $each, $t.A, $file
            $r = Invoke-ToolCapture -Exe $exe -Arguments $args2 -OutFile (Join-Path $script:Ctx.LogsDir ("diskspd_{0}.txt" -f $n)) -TimeoutSec ($each + 120)
            $tot = Read-DiskSpdTotal -Text $r.Text
            if ($r.TimedOut) {
                $c += New-Check $S ("disco.t$n") $t.N 'FAIL' 'La prueba se colgó y se canceló.'
            } elseif ($r.ExitCode -ne 0 -or $tot.MiBs -eq $null) {
                $c += New-Check $S ("disco.t$n") $t.N 'FAIL' ("DiskSpd terminó con error (código {0}). Ver logs\diskspd_{1}.txt" -f $r.ExitCode, $n)
            } else {
                $est = 'OK'
                $esSeq = ($n -le 2)
                $minimo = $null
                if ($esSeq) {
                    if ($tipo -eq 'HDD') { $minimo = 30 } elseif ($tipo -eq 'SSD') { $minimo = 100 }
                }
                if ($minimo -and $tot.MiBs -lt $minimo) { $est = 'WARN' }
                $det = "{0} MiB/s, {1} operaciones por segundo" -f [math]::Round($tot.MiBs, 1), [math]::Round($tot.Iops, 0)
                if ($tot.Lat -ne $null) { $det += (", latencia promedio {0} ms" -f [math]::Round($tot.Lat, 2)) }
                if ($est -eq 'WARN') { $det += (" (por debajo de lo esperable para un {0})" -f $tipo) }
                $c += New-Check $S ("disco.t$n") $t.N $est $det
            }
        }
    } finally {
        try { Remove-Item -Path $dir -Recurse -Force -ErrorAction SilentlyContinue } catch { }
    }
    [void]$script:Ctx.Estres.Fases.Add(@{ Nombre = 'Disco'; Ini = [math]::Round(($t0 - $script:Ctx.Estres.Inicio).TotalSeconds); Fin = [math]::Round(((Get-Date) - $script:Ctx.Estres.Inicio).TotalSeconds) })
    if ($tipo) { $c += New-Check $S 'disco.tipo' 'Tipo de disco probado' 'INFO' ("{0} ({1})" -f $drive, $tipo) }
    $c += New-CheckEventos -Seccion $S -Id 'disco.eventos' -Desde $desde
    return $c
}

# =====================================================================================================
# ORQUESTADOR
# =====================================================================================================
function Invoke-Etapa2 {
    param($Modo, [string[]]$Fases = @('CPU', 'GPU', 'COMBO', 'DISCO'), [switch]$SinDriver)

    $dirEstres = Join-Path $script:Ctx.RunDir 'estres'
    $dirCap = Join-Path $script:Ctx.RunDir 'capturas'
    New-Item -ItemType Directory -Path $dirEstres -Force | Out-Null
    New-Item -ItemType Directory -Path $dirCap -Force | Out-Null
    $script:Ctx.Estres = @{
        Inicio = (Get-Date); Muestras = (New-Object System.Collections.ArrayList); Fases = (New-Object System.Collections.ArrayList)
        Capturas = (New-Object System.Collections.ArrayList); Sensores = $null; PlanOriginal = $null; Corte = $false; Modo = $Modo
        GpuIntentar = $null; GpuInfo = $null
        CsvSensores = (Join-Path $dirEstres 'sensores.csv'); DirEstres = $dirEstres; DirCapturas = $dirCap
    }
    $checks = @()
    $S0 = 'Resumen de la prueba'

    if (-not (Test-ConCargador)) {
        $checks += New-Check $S0 'e2.energia' 'Alimentación' 'FAIL' 'La notebook está funcionando a batería. Conectá el cargador y volvé a correr la prueba.'
        return @{ Checks = $checks; Graficos = @(); Imagenes = @() }
    }

    Enable-PruebaEnergia
    try {
        if ($SinDriver) { $script:Ctx.Estres.PawnioEstado = 'omitido' } else { $script:Ctx.Estres.PawnioEstado = Initialize-Pawnio }
        $txtDrv = switch ($script:Ctx.Estres.PawnioEstado) {
            'ya'          { 'PawnIO ya estaba instalado en esta PC' }
            'instalado'   { 'PawnIO se instaló para esta prueba' }
            'nosoportado' { 'PawnIO no funciona en este Windows (hace falta 10 1809 o superior de 64 bits)' }
            'sinsetup'    { 'falta el instalador de PawnIO en tools' }
            'rechazado'   { 'PawnIO no se instaló (rechazado o config.json = nunca)' }
            'reiniciar'   { 'PawnIO pide reiniciar la PC' }
            'omitido'     { 'no hace falta en esta prueba' }
            default       { 'no se pudo instalar PawnIO' }
        }
        $estDrv = 'INFO'
        if ($script:Ctx.Estres.PawnioEstado -notin @('ya', 'instalado', 'omitido')) { $estDrv = 'WARN' }
        if (-not $SinDriver) { $checks += New-Check $S0 'e2.driver' 'Driver de sensores (PawnIO)' $estDrv $txtDrv }
        Write-Host ''
        if ($SinDriver) {
            $script:Ctx.Estres.Sensores = New-Object psobject -Property @{ Computer = $null; Disponible = $false; Motivo = 'Sensores no usados en esta prueba.'; CpuTemp = $false; GpuTemp = $false; PawnIO = $false }
        } else {
            Write-Host 'Iniciando sensores...' -ForegroundColor Gray
            $script:Ctx.Estres.Sensores = Start-Sensores
        }
        $sens = $script:Ctx.Estres.Sensores
        $txtS = 'Solo carga y rendimiento de CPU por Windows (sin temperaturas)'
        if ($sens.Disponible -and $sens.CpuTemp -and $sens.GpuTemp) { $txtS = 'Temperaturas de CPU y GPU' }
        elseif ($sens.Disponible -and $sens.CpuTemp) { $txtS = 'Temperatura de CPU (la GPU informa su temperatura por FurMark)' }
        elseif ($sens.Disponible -and $sens.GpuTemp) { $txtS = 'Temperatura de GPU (sin temperatura de CPU)' }
        if (-not $sens.CpuTemp -and $sens.Acpi) { $txtS += ' | CPU: temperatura ACPI aproximada como respaldo' }
        $est = 'INFO'
        if ((-not $sens.Disponible -or -not $sens.CpuTemp) -and -not $SinDriver) { $est = 'WARN' }
        $detS = $txtS
        if ($sens.Motivo) { $detS += '. ' + $sens.Motivo }
        $checks += New-Check $S0 'e2.sensores' 'Sensores disponibles' $est $detS
        Write-Log $est ('Sensores: ' + $txtS)
        if ((-not $sens.Disponible -or -not $sens.CpuTemp) -and -not $SinDriver) {
            if ($sens.Acpi) { Write-Host '      ATENCIÓN: no hay sensor de CPU; se usa la temperatura ACPI (aproximada) y el corte por calor puede no actuar. Vigilá el equipo.' -ForegroundColor Yellow }
            else { Write-Host '      ATENCIÓN: sin temperatura de CPU no hay corte automático por calor. Vigilá el equipo y cortá con Ctrl+C si se calienta demasiado.' -ForegroundColor Yellow }
        }
        $checks += New-Check $S0 'e2.modo' 'Modo de prueba' 'INFO' ("{0}. Límites: CPU aviso {1} °C / corte {2} °C; GPU (temperatura general) aviso {3} °C / corte {4} °C; GPU punto caliente (hotspot) aviso {5} °C / corte {6} °C." -f $Modo.Nombre, $script:LimitesTemp.CpuAviso, $script:LimitesTemp.CpuCorte, $script:LimitesTemp.GpuAviso, $script:LimitesTemp.GpuCorte, $script:LimitesTemp.GpuHotAviso, $script:LimitesTemp.GpuHotCorte)

        $script:Ctx.Estres.GpuInfo = Get-GpuInfo
        if (@($Fases) -contains 'GPU' -or @($Fases) -contains 'COMBO' -or @($Fases) -contains 'GPUPROPIA') {
            $checks += New-Check $S0 'e2.gpu' 'GPU detectada' 'INFO' $script:Ctx.Estres.GpuInfo.Texto
        }

        $plan = @(
            @{ K = 'CPU';   N = 'CPU y RAM (Prime95)'; F = { Invoke-FaseCpu -Min $Modo.CpuMin } },
            @{ K = 'GPU';   N = 'GPU (FurMark)';       F = { Invoke-FaseGpu -Min $Modo.GpuMin } },
            @{ K = 'GPUPROPIA'; N = 'Prueba de GPU y VRAM'; F = { Invoke-FaseGpuPropia -Min ([math]::Min($Modo.GpuMin, 10)) } },
            @{ K = 'COMBO'; N = 'CPU + GPU juntas';    F = { Invoke-FaseCombo -Min $Modo.ComboMin } },
            @{ K = 'RAM';   N = 'RAM (Prime95)';       F = { Invoke-FaseRam -Min $Modo.RamMin } },
            @{ K = 'DISCO'; N = 'Disco (DiskSpd)';     F = { Invoke-FaseDisco -Seg $Modo.DiscoSeg } }
        )
        foreach ($ph in $plan) {
            if ($Fases -notcontains $ph.K) { continue }
            if ($ph.K -eq 'DISCO' -and $Modo.DiscoSeg -le 0) { continue }
            if ($ph.K -eq 'RAM' -and (-not $Modo.RamMin -or $Modo.RamMin -le 0)) { continue }
            if ($script:Ctx.Estres.Corte) {
                $checks += New-Check $S0 ('e2.omitida.' + $ph.K) ('Fase omitida: ' + $ph.N) 'NA' 'Se omitió porque una fase anterior se cortó por temperatura.'
                continue
            }
            $checks += @(& $ph.F)
        }
        if ($script:Ctx.Estres.Corte) {
            $checks += New-Check $S0 'e2.corte' 'Prueba cortada por seguridad' 'FAIL' 'Se superó el límite de temperatura y se cortó la prueba. No seguir exigiendo el equipo hasta revisar la refrigeración (disipador, pasta térmica, ventiladores, flujo de aire).'
        }
    } finally {
        Stop-Sensores $script:Ctx.Estres.Sensores
        Remove-PawnioPropio
        Restore-PruebaEnergia
        Clear-EstadoEstres
    }

    # Gráficos
    $graf = @()
    $g = New-SvgChart -Titulo 'Temperaturas' -Unidad '°C' -Series @(@{ Nombre = 'CPU'; Color = '#d9480f'; Prop = 'CpuTemp' }, @{ Nombre = 'CPU (ACPI, aprox.)'; Color = '#e8a33d'; Prop = 'CpuTempAcpi' }, @{ Nombre = 'GPU'; Color = '#1971c2'; Prop = 'GpuTemp' }, @{ Nombre = 'GPU hotspot'; Color = '#9c36b5'; Prop = 'GpuTempHot' })
    if ($g) { $graf += @{ Titulo = 'Temperaturas durante las pruebas'; Svg = $g } }
    $hayClock = (@($script:Ctx.Estres.Muestras | Where-Object { $_.CpuClock -ne $null }).Count -ge 3)
    if ($hayClock) { $g = New-SvgChart -Titulo 'Frecuencia de CPU' -Unidad 'MHz' -Series @(@{ Nombre = 'CPU (MHz)'; Color = '#2f9e44'; Prop = 'CpuClock' }, @{ Nombre = 'GPU (MHz)'; Color = '#7048e8'; Prop = 'GpuClock' }) }
    else { $g = New-SvgChart -Titulo 'Rendimiento de CPU' -Unidad '% del rendimiento base' -Series @(@{ Nombre = 'CPU (%)'; Color = '#2f9e44'; Prop = 'CpuPerfPct' }) }
    if ($g) { $graf += @{ Titulo = 'Frecuencia / rendimiento durante las pruebas'; Svg = $g } }
    $g = New-SvgChart -Titulo 'Carga' -Unidad '%' -Series @(@{ Nombre = 'CPU (Windows)'; Color = '#d9480f'; Prop = 'CpuLoadWmi' }, @{ Nombre = 'GPU'; Color = '#1971c2'; Prop = 'GpuLoad' })
    if ($g) { $graf += @{ Titulo = 'Carga durante las pruebas'; Svg = $g } }

    $img = @()
    foreach ($cp in $script:Ctx.Estres.Capturas) {
        $rel = $cp.Archivo
        if ($rel.StartsWith($script:Ctx.RunDir)) { $rel = $rel.Substring($script:Ctx.RunDir.Length).TrimStart('\', '/') }
        $img += @{ Titulo = $cp.Titulo; Archivo = $rel }
    }
    return @{ Checks = $checks; Graficos = $graf; Imagenes = $img }
}
