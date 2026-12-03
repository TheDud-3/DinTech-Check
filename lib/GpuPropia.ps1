# GpuPropia.ps1 - Paso 8 (v1.4): prueba de GPU propia (opcional) con estres.py de OpenSTD Test (MIT) y wgpu.
# Herramienta EXTERNA y OPCIONAL: Python portable + wgpu en tools\x64\GpuTest\python y el script en
# tools\common\GpuTest\estres.py (los baja Preparar-Herramientas con versión y hash fijos). Si falta algo o no arranca,
# el resultado es NA con el motivo: nunca rompe las demás pruebas. Solo se usa en GPU dedicadas (D3D12).
# Compatible con Windows PowerShell 5.0 o superior. Guardar siempre como UTF-8 con BOM.

$script:GpuPropiaApi = 'D3D12'
$script:GpuPropiaMB = 512            # MB de memoria de video a verificar (por defecto)
$script:GpuPropiaPyPrueba = $null    # solo para pruebas: otro python
$script:GpuPropiaScriptPrueba = $null

function Get-GpuPropiaRutas {
    $root = [string]$script:Ctx.Root
    $py = Join-Path $root 'tools\x64\GpuTest\python\python.exe'
    $sp = Join-Path $root 'tools\x64\GpuTest\python\Lib\site-packages\wgpu'
    $es = Join-Path $root 'tools\common\GpuTest\estres.py'
    if ($script:GpuPropiaPyPrueba) { $py = [string]$script:GpuPropiaPyPrueba; $sp = $py }
    if ($script:GpuPropiaScriptPrueba) { $es = [string]$script:GpuPropiaScriptPrueba }
    return @{ Python = $py; Script = $es; Wgpu = $sp; OkPython = (Test-Path -LiteralPath $py); OkScript = (Test-Path -LiteralPath $es); OkWgpu = (Test-Path -LiteralPath $sp) }
}

function Test-GpuPropiaDisponible {
    # @{ Ok; Motivo }. La herramienta es opcional: si falta algo se dice qué y cómo instalarla.
    $r = Get-GpuPropiaRutas
    if (-not $script:GpuPropiaPyPrueba) {
        if (-not [Environment]::Is64BitOperatingSystem) { return @{ Ok = $false; Motivo = 'La prueba de GPU y VRAM necesita Windows de 64 bits.' } }
        if ([Environment]::OSVersion.Version.Major -lt 10) { return @{ Ok = $false; Motivo = 'La prueba de GPU y VRAM usa Direct3D 12 y necesita Windows 10 o superior.' } }
    }
    $falta = @()
    if (-not $r.OkPython) { $falta += 'Python portable (tools\x64\GpuTest\python)' }
    if (-not $r.OkWgpu) { $falta += 'la librería wgpu' }
    if (-not $r.OkScript) { $falta += 'estres.py (tools\common\GpuTest)' }
    if ($falta.Count -gt 0) {
        return @{ Ok = $false; Motivo = ('La prueba de GPU y VRAM es opcional y no está instalada: falta ' + ($falta -join ', ') + '. Para instalarla, con internet, ejecutar Preparar-Herramientas.bat. La GPU no se probó con esta prueba.') }
    }
    return @{ Ok = $true; Motivo = '' }
}

function Start-GpuPy {
    # Lanza estres.py oculto, con la salida en archivos (una línea JSON por evento). Devuelve el proceso o $null.
    param([string[]]$Argumentos, [string]$Salida, [string]$Errores)
    $r = Get-GpuPropiaRutas
    $lista = @('-I', '-B', ('"{0}"' -f $r.Script)) + @($Argumentos)
    $u = $env:PYTHONUTF8; $e = $env:PYTHONIOENCODING
    $env:PYTHONUTF8 = '1'; $env:PYTHONIOENCODING = 'utf-8'
    try {
        if ($IsWindows -eq $false) {
            return (Start-Process -FilePath $r.Python -ArgumentList $lista -RedirectStandardOutput $Salida -RedirectStandardError $Errores -PassThru -ErrorAction Stop)
        }
        return (Start-Process -FilePath $r.Python -ArgumentList $lista -RedirectStandardOutput $Salida -RedirectStandardError $Errores -WindowStyle Hidden -PassThru -ErrorAction Stop)
    } catch {
        Write-Log 'WARN' ('No se pudo lanzar Python para la prueba de GPU y VRAM: ' + $_.Exception.Message)
        return $null
    } finally {
        $env:PYTHONUTF8 = $u; $env:PYTHONIOENCODING = $e
    }
}

function Read-GpuJson {
    # Lee las líneas JSON de la salida; ignora cualquier otra línea (avisos de la librería, etc.).
    param([string]$Ruta)
    $r = @()
    if (-not (Test-Path -LiteralPath $Ruta)) { return @() }
    foreach ($l in @(Get-Content -LiteralPath $Ruta -Encoding UTF8 -ErrorAction SilentlyContinue)) {
        $t = ([string]$l).Trim()
        if (-not $t.StartsWith('{')) { continue }
        try { $r += ($t | ConvertFrom-Json) } catch { }
    }
    return @($r)
}

function Get-AdaptadoresGpuPropia {
    # Pregunta a estres.py qué placas ve. @{ Ok; Lista; Error }
    $dir = $script:Ctx.LogsDir
    if (-not $dir) { $dir = [System.IO.Path]::GetTempPath() }
    $out = Join-Path $dir 'gpu_propia_adaptadores.jsonl'
    $err = Join-Path $dir 'gpu_propia_adaptadores.err.txt'
    Remove-Item -LiteralPath $out, $err -Force -ErrorAction SilentlyContinue
    $p = Start-GpuPy -Argumentos @('--listar') -Salida $out -Errores $err
    if (-not $p) { return @{ Ok = $false; Lista = @(); Error = 'no se pudo lanzar Python' } }
    $termino = $false
    try { $termino = $p.WaitForExit(120000) } catch { }
    if (-not $termino) { Stop-Proc $p; return @{ Ok = $false; Lista = @(); Error = 'Python no respondió en 2 minutos al listar las placas de video' } }
    $ev = @(Read-GpuJson $out)
    $ad = @($ev | Where-Object { $_.tipo -eq 'adaptadores' } | Select-Object -Last 1)
    if ($ad.Count -gt 0) { return @{ Ok = $true; Lista = @($ad[0].lista); Error = '' } }
    $er = @($ev | Where-Object { $_.tipo -eq 'error' } | Select-Object -Last 1)
    $txt = 'estres.py no devolvió la lista de placas'
    if ($er.Count -gt 0) { $txt = [string]$er[0].texto }
    return @{ Ok = $false; Lista = @(); Error = $txt }
}

function Get-ClasesGpuPropia {
    # Separa las placas de la API elegida en dedicadas, integradas y otras (software, desconocidas).
    # El índice es la posición dentro de las placas de esa API (así lo espera estres.py en --indice).
    param($Lista, $GpuInfo = $null)
    $ded = @(); $int = @(); $otras = @()
    $i = 0
    foreach ($a in @($Lista | Where-Object { [string]$_.api -eq $script:GpuPropiaApi })) {
        $nombre = [string]$a.nombre
        $tipo = [string]$a.tipo
        $clase = 'desconocida'
        if ($a.software -eq $true -or $tipo -match 'CPU') { $clase = 'software' }
        elseif ($tipo -match 'Discrete') { $clase = 'dedicada' }
        elseif ($tipo -match 'Integrated') { $clase = 'integrada' }
        elseif ($GpuInfo) {
            foreach ($w in @($GpuInfo.Adaptadores)) {
                $wn = [string]$w.Nombre
                if ($wn -and $nombre -and ($wn -eq $nombre -or $wn -like ('*' + $nombre + '*') -or $nombre -like ('*' + $wn + '*'))) { $clase = [string]$w.Clase; break }
            }
        }
        $o = New-Object psobject -Property @{ Indice = $i; Nombre = $nombre; Driver = [string]$a.driver; Tipo = $tipo; Clase = $clase }
        $i++
        if ($clase -eq 'dedicada') { $ded += $o } elseif ($clase -eq 'integrada') { $int += $o } else { $otras += $o }
    }
    return @{ Dedicadas = @($ded); Integradas = @($int); Otras = @($otras) }
}

function Get-VramTotalGpuPropia {
    # VRAM total de la placa en MB (del registro, vía la ficha del equipo); $null si no se sabe.
    param([string]$Nombre)
    try {
        if (-not (Get-Command -Name 'Get-VramPorAdaptador' -ErrorAction SilentlyContinue)) { return $null }
        $v = Get-VramPorAdaptador
        foreach ($k in @($v.Keys)) {
            if ([string]$k -eq $Nombre -or [string]$k -like ('*' + $Nombre + '*') -or $Nombre -like ('*' + [string]$k + '*')) { return [int][math]::Round([double]$v[$k] / 1048576.0) }
        }
    } catch { }
    return $null
}

function Get-EvaluacionGpuPropia {
    # Interpreta la salida de una pasada. Tipo: ok | datos (errores de verificación) | ejecucion (error en la carga) |
    # timeout (no terminó, sin otra evidencia) | corte (temperatura) | noinicio (no pudo arrancar) | sindatos
    param($Pasada)
    $ev = @($Pasada.Eventos)
    $r = @{ Tipo = ''; ErrVram = 0; ErrCalc = 0; ErrCpu = 0; Pases = 0; Bytes = 0; Despachos = 0; Muestras = 0; VramInicio = 0; Nombre = ''; Driver = ''; Texto = '' }
    $ini = @($ev | Where-Object { $_.tipo -eq 'inicio' } | Select-Object -Last 1)
    if ($ini.Count -gt 0) { $r.Nombre = [string]$ini[0].nombre; $r.Driver = [string]$ini[0].driver; $r.VramInicio = [long]$ini[0].vram }
    $fin = @($ev | Where-Object { $_.tipo -eq 'fin' } | Select-Object -Last 1)
    $pase = @($ev | Where-Object { $_.tipo -eq 'pase' } | Select-Object -Last 1)
    $tot = $null
    if ($fin.Count -gt 0) { $tot = $fin[0] } elseif ($pase.Count -gt 0) { $tot = $pase[0] }
    if ($tot) {
        $r.ErrVram = [long]$tot.errores_vram; $r.ErrCalc = [long]$tot.errores_calculo; $r.ErrCpu = [long]$tot.errores_cpu
        $r.Pases = [int]$tot.pases; $r.Bytes = [long]$tot.bytes_vram; $r.Despachos = [long]$tot.despachos; $r.Muestras = [long]$tot.muestras_cpu
    }
    $er = @($ev | Where-Object { $_.tipo -eq 'error' } | Select-Object -Last 1)
    if ($er.Count -gt 0 -and [string]$er[0].fase -eq 'inicio') {
        $r.Tipo = 'noinicio'; $r.Texto = [string]$er[0].texto; return $r
    }
    if ($Pasada.W -and $Pasada.W.PorTemperatura) {
        $r.Tipo = 'corte'; $r.Texto = [string]$Pasada.W.Motivo; return $r
    }
    if ($tot -and ($r.ErrVram + $r.ErrCalc + $r.ErrCpu) -gt 0) {
        $r.Tipo = 'datos'
        $r.Texto = ('Memoria de video: {0} palabra(s) de 32 bits con diferencias; cálculo: {1}; verificación en CPU: {2}.' -f $r.ErrVram, $r.ErrCalc, $r.ErrCpu)
        return $r
    }
    if ($er.Count -gt 0) { $r.Tipo = 'ejecucion'; $r.Texto = [string]$er[0].texto; return $r }
    if ($fin.Count -gt 0 -and $r.Pases -ge 1) { $r.Tipo = 'ok'; return $r }
    if ($fin.Count -gt 0) { $r.Tipo = 'sindatos'; $r.Texto = 'La prueba terminó sin completar ninguna pasada de verificación.'; return $r }
    $r.Tipo = 'timeout'
    $r.Texto = 'La prueba no terminó en el tiempo previsto y se cortó (sin resultado final).'
    return $r
}

function Invoke-PasadaGpuPropia {
    # Una pasada de estres.py vigilada (temperatura y cierres). Devuelve @{ Eventos; Salida; W; ExitCode; Pudo; Desde; Hasta }.
    param($Adap, [int]$Seg, [int]$MB, [string]$Etiqueta)
    $st = $script:Ctx.Estres
    $dir = $null
    if ($st -and $st.DirEstres) { $dir = Join-Path $st.DirEstres 'gpu_propia' } else { $dir = Join-Path ([System.IO.Path]::GetTempPath()) 'dintech_gpu_propia' }
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $out = Join-Path $dir ('gpu_{0}_{1}.jsonl' -f $Adap.Indice, $Etiqueta)
    $err = Join-Path $dir ('gpu_{0}_{1}.err.txt' -f $Adap.Indice, $Etiqueta)
    Remove-Item -LiteralPath $out, $err -Force -ErrorAction SilentlyContinue
    $args2 = @('--api', $script:GpuPropiaApi, '--indice', [string]$Adap.Indice, '--segundos', [string]$Seg, '--mb', [string]$MB)
    if ($env:DINTECH_GPU_SIMULAR -eq '1') { $args2 += '--simular-error' }
    $res = @{ Eventos = @(); Salida = $out; W = $null; ExitCode = $null; Pudo = $true; Desde = (Get-Date); Hasta = (Get-Date) }
    $p = Start-GpuPy -Argumentos $args2 -Salida $out -Errores $err
    if (-not $p) { $res.Pudo = $false; return $res }
    $fase = 'GPU-VRAM'
    if ($Etiqueta -ne 'principal') { $fase = 'GPU-VRAM-confirm' }
    try {
        $res.W = Watch-Fase -Fase $fase -DuracionSeg $Seg -Procesos @(@{ Nombre = 'Prueba de GPU y VRAM'; Proc = $p; Persistente = $false; SalidaPropia = $true }) -UsaCpu $false -UsaGpu $true -Capturas $false
        try { if (-not $p.HasExited) { [void]$p.WaitForExit(3000) } } catch { }
        try { if ($p.HasExited) { $res.ExitCode = $p.ExitCode } } catch { }
    } finally {
        Stop-Proc $p
    }
    $res.Hasta = Get-Date
    Start-Sleep -Milliseconds 400
    $res.Eventos = @(Read-GpuJson $out)
    return $res
}

function Get-TextoCoberturaGpu {
    param($Ev, $TotalMB, [int]$Seg)
    $mb = [int][math]::Round([double]$Ev.Bytes / 1048576.0)
    $t = ('Se verificaron {0} MB de memoria de video' -f $mb)
    if ($TotalMB -and $TotalMB -gt 0) { $t += (' de unos {0} MB de VRAM de la placa ({1} %)' -f $TotalMB, [math]::Round(100.0 * $mb / $TotalMB, 1)) }
    $t += ('; se escribieron patrones y se releyeron y compararon en {0} pasada(s) durante {1} s.' -f $Ev.Pases, $Seg)
    return $t
}

function Invoke-GpuPropiaUna {
    # Prueba una placa dedicada: pasada principal y, ante cualquier error, una pasada corta de confirmación.
    param($Adap, [int]$Min, [int]$MB, [string]$S)
    $dur = [int]($Min * 60 * (Get-Escala))
    if ($dur -lt 10) { $dur = 10 }
    $nombre = [string]$Adap.Nombre
    $titulo = ('Prueba de GPU y VRAM: {0}' -f $nombre)
    $id = ('gpup.{0}.resultado' -f $Adap.Indice)
    $total = Get-VramTotalGpuPropia -Nombre $nombre
    Write-Host ''
    Write-Host ('=== FASE GPU Y VRAM: {0} - {1} s, {2} MB de VRAM ===' -f $nombre, $dur, $MB) -ForegroundColor Cyan
    Write-Host '      Python + wgpu (Direct3D 12). Verifica la memoria de video escribiendo y releyendo patrones, y recalcula en CPU una muestra del cálculo.' -ForegroundColor Gray
    Set-EstadoEstres 'GPU y VRAM'
    $p1 = Invoke-PasadaGpuPropia -Adap $Adap -Seg $dur -MB $MB -Etiqueta 'principal'
    $checks = @()
    if (-not $p1.Pudo) {
        return @(New-Check $S $id $titulo 'NA' 'No se pudo lanzar Python para la prueba: la GPU no se probó con esta prueba.')
    }
    $e1 = Get-EvaluacionGpuPropia -Pasada $p1
    $extra = @()
    $extra += ('Placa: {0}{1}' -f $nombre, $(if ($e1.Driver) { ' - ' + $e1.Driver } else { '' }))
    $extra += ('Parámetros: API {0}, {1} s, {2} MB de VRAM pedidos.' -f $script:GpuPropiaApi, $dur, $MB)
    if ($e1.Pases -gt 0) { $extra += ('Pasada principal: {0} pasada(s), {1} despachos de cálculo, {2} muestras recalculadas en CPU, {3} MB verificados.' -f $e1.Pases, $e1.Despachos, $e1.Muestras, [int][math]::Round([double]$e1.Bytes / 1048576.0)) }
    $cob = ''
    $honesto = 'Un PASA no prueba toda la memoria de video: solo la parte verificada (la que el controlador asignó a esta prueba); el resto de la VRAM no se escribió ni se leyó.'

    switch ($e1.Tipo) {
        'noinicio' {
            $checks += New-Check $S $id $titulo 'NA' ('La prueba no pudo iniciar en esta placa ({0}). La GPU no se probó con esta prueba; no es una falla de hardware.' -f $e1.Texto) $extra
        }
        'corte' {
            $checks += New-Check $S $id $titulo 'NA' ('La prueba se cortó por seguridad antes de terminar: {0} No hay resultado de la memoria de video.' -f $e1.Texto) $extra
        }
        'ok' {
            $cob = Get-TextoCoberturaGpu -Ev $e1 -TotalMB $total -Seg $dur
            $checks += New-Check $S $id $titulo 'OK' ('PASA: sin diferencias en la memoria de video ni en el cálculo. ' + $cob + ' ' + $honesto) $extra
        }
        default {
            # datos | ejecucion | timeout | sindatos
            $evidencia = @()
            $hayEvidencia = $false
            if ($e1.Tipo -eq 'timeout' -or $e1.Tipo -eq 'sindatos') {
                # un timeout solo es error si Windows registró algo de video/hardware en la ventana de la prueba
                try {
                    $cl = Get-ClasifCierre -Nombre 'Prueba de GPU y VRAM' -Desde $p1.Desde -Hasta $p1.Hasta -Codigo $null -Gpu $true
                    if ($cl.Fallo) { $hayEvidencia = $true; $evidencia = @($cl.Evidencia) }
                } catch { }
                if (-not $hayEvidencia) {
                    $cob = ''
                    if ($e1.Pases -gt 0) { $cob = ' ' + (Get-TextoCoberturaGpu -Ev $e1 -TotalMB $total -Seg $dur) + ' (parcial)' }
                    $checks += New-Check $S $id $titulo 'REVISAR' ($e1.Texto + ' No hay otra evidencia (ni errores de verificación ni eventos de video o hardware de Windows): no se puede atribuir a la GPU. Repetir la prueba.' + $cob) $extra
                    break
                }
                $extra += 'Evidencia de Windows en la ventana de la prueba:'
                $extra += $evidencia
            }
            # hay un error: se repite una pasada corta para confirmarlo
            $seg2 = 60
            try { $seg2 = [int](Get-ConfirmSeg $dur) } catch { }
            if ($seg2 -lt 10) { $seg2 = 10 }
            Write-Host ('      Se detectó un error ({0}): se repite una pasada corta de {1} s para confirmarlo...' -f $e1.Tipo, $seg2) -ForegroundColor Yellow
            $p2 = Invoke-PasadaGpuPropia -Adap $Adap -Seg $seg2 -MB $MB -Etiqueta 'confirmacion'
            $detalle1 = $e1.Texto
            if ($e1.Tipo -eq 'ejecucion') { $detalle1 = ('Error durante la carga: ' + $e1.Texto) }
            if (-not $p2.Pudo) {
                $checks += New-Check $S $id $titulo 'REVISAR' ($detalle1 + ' No se pudo repetir la prueba para confirmarlo: repetirla a mano antes de dar la falla.') $extra
                break
            }
            $e2 = Get-EvaluacionGpuPropia -Pasada $p2
            $rep = $false
            if ($e2.Tipo -eq 'datos' -or $e2.Tipo -eq 'ejecucion') { $rep = $true }
            if ($e2.Tipo -eq 'timeout' -or $e2.Tipo -eq 'sindatos') {
                try { $cl2 = Get-ClasifCierre -Nombre 'Prueba de GPU y VRAM' -Desde $p2.Desde -Hasta $p2.Hasta -Codigo $null -Gpu $true; if ($cl2.Fallo -and $hayEvidencia) { $rep = $true } } catch { }
            }
            $extra += ('Confirmación ({0} s): {1}' -f $seg2, $(if ($e2.Texto) { $e2.Texto } elseif ($e2.Tipo -eq 'ok') { 'sin errores' } else { $e2.Tipo }))
            if ($rep) {
                $queFue = 'La memoria de video o el cálculo de la GPU dan resultados incorrectos.'
                if ($e1.Tipo -eq 'ejecucion') { $queFue = 'La GPU o su controlador fallan al ejecutar la carga.' }
                elseif ($e1.Tipo -eq 'timeout' -or $e1.Tipo -eq 'sindatos') { $queFue = 'La prueba se colgó dos veces y Windows registró eventos de video o hardware en esa ventana: el controlador o la GPU dejan de responder bajo carga.' }
                $checks += New-Check $S $id $titulo 'FAIL' ($detalle1 + (' CONFIRMADO: el error se repitió en la pasada de confirmación de {0} s. ' -f $seg2) + $queFue) $extra
            } elseif ($e2.Tipo -eq 'noinicio') {
                $checks += New-Check $S $id $titulo 'REVISAR' ($detalle1 + ' La pasada de confirmación no pudo iniciar: repetir la prueba a mano antes de dar la falla.') $extra
            } else {
                $checks += New-Check $S $id $titulo 'REVISAR' ($detalle1 + (' No se repitió en la pasada de confirmación de {0} s: posible falso positivo. Repetir la prueba antes de dar la falla.' -f $seg2)) $extra
            }
        }
    }
    try { $checks += @(New-ChecksTermicos -Fase 'GPU-VRAM' -Seccion $S -UsaCpu $false -UsaGpu $true) } catch { }
    return @($checks)
}

function Invoke-FaseGpuPropia {
    # Fase opcional del estrés. Nunca corta el resto: ante cualquier problema devuelve NA con el motivo.
    param([int]$Min = 5)
    $S = 'Estrés: GPU y VRAM'
    try {
        $d = Test-GpuPropiaDisponible
        if (-not $d.Ok) { return @(New-Check $S 'gpup.herr' 'Prueba de GPU y VRAM' 'NA' $d.Motivo) }
        $st = $script:Ctx.Estres
        $gi = $null
        if ($st) { $gi = $st.GpuInfo }
        $ls = Get-AdaptadoresGpuPropia
        if (-not $ls.Ok) {
            return @(New-Check $S 'gpup.listar' 'Prueba de GPU y VRAM' 'NA' ('No se pudo consultar las placas de video con la herramienta ({0}). La GPU no se probó con esta prueba.' -f $ls.Error))
        }
        $cl = Get-ClasesGpuPropia -Lista $ls.Lista -GpuInfo $gi
        $mb = [int]$script:GpuPropiaMB
        $checks = @()
        if ($cl.Dedicadas.Count -eq 0) {
            if ($cl.Integradas.Count -gt 0) {
                $n = (@($cl.Integradas | ForEach-Object { $_.Nombre }) -join ', ')
                return @(New-Check $S 'gpup.noaplica' 'Prueba de GPU y VRAM' 'NA' ('No aplica: la GPU es integrada ({0}). Su "memoria de video" es memoria RAM del sistema y se prueba con las pruebas de memoria.' -f $n))
            }
            return @(New-Check $S 'gpup.sinplaca' 'Prueba de GPU y VRAM' 'NA' ('No se encontró una placa de video dedicada con {0}. La GPU no se probó con esta prueba.' -f $script:GpuPropiaApi))
        }
        foreach ($ad in $cl.Dedicadas) {
            if ($st -and $st.Corte) { $checks += New-Check $S ('gpup.{0}.omitida' -f $ad.Indice) ('Prueba de GPU y VRAM: {0}' -f $ad.Nombre) 'NA' 'Se omitió porque una fase anterior se cortó por temperatura.'; continue }
            $checks += @(Invoke-GpuPropiaUna -Adap $ad -Min $Min -MB $mb -S $S)
        }
        foreach ($ii in $cl.Integradas) {
            $checks += New-Check $S ('gpup.{0}.integrada' -f $ii.Indice) ('Prueba de GPU y VRAM: {0}' -f $ii.Nombre) 'NA' 'No aplica: GPU integrada (su memoria de video es RAM del sistema).'
        }
        return @($checks)
    } catch {
        Write-Log 'WARN' ('Prueba de GPU y VRAM: ' + $_.Exception.Message)
        return @(New-Check $S 'gpup.error' 'Prueba de GPU y VRAM' 'NA' ('La prueba no pudo ejecutarse: ' + $_.Exception.Message + '. La GPU no se probó con esta prueba.'))
    }
}
