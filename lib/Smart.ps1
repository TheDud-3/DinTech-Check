# Smart.ps1 - SMART con smartctl -a -j (JSON): sin regex de texto, deduplicado por serie, con historial
# Compatible con Windows PowerShell 5.0 o superior. Guardar siempre como UTF-8 con BOM.
# Lógica basada en el enfoque de OpenSTD (MIT): ver NOTICE.txt

function Get-SmartHistorialPath {
    if (-not $script:Ctx.Root) { return $null }
    return (Join-Path (Join-Path $script:Ctx.Root 'Reportes') 'historial_smart.json')
}

function Read-SmartHistorial {
    # Devuelve un hashtable serie -> @{ Fecha; Reasignados; Modelo }. Si no existe o está roto, vacío.
    $h = @{}
    $p = Get-SmartHistorialPath
    if (-not $p -or -not (Test-Path -LiteralPath $p)) { return $h }
    try {
        $o = Get-Content -LiteralPath $p -Raw -ErrorAction Stop | ConvertFrom-Json
        if ($o) { foreach ($pr in $o.PSObject.Properties) { $h[[string]$pr.Name] = $pr.Value } }
    } catch { }
    return $h
}

function Save-SmartHistorial {
    param($Hist)
    $p = Get-SmartHistorialPath
    if (-not $p) { return }
    try {
        $dir = Split-Path -Path $p -Parent
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force -ErrorAction Stop | Out-Null }
        $Hist | ConvertTo-Json -Depth 4 | Out-File -FilePath $p -Encoding UTF8
    } catch { }
}

function ConvertFrom-SmartJson {
    param([string]$Text)
    if (-not $Text -or $Text.Trim().Length -lt 2) { return $null }
    try { return ($Text | ConvertFrom-Json -ErrorAction Stop) } catch { return $null }
}

function Test-SmartTieneDatos {
    param($J)
    if (-not $J) { return $false }
    if ($J.smart_status -ne $null) { return $true }
    if ($J.ata_smart_attributes) { return $true }
    if ($J.nvme_smart_health_information_log) { return $true }
    return $false
}

function Get-SmartExitTexto {
    # El código de salida de smartctl es una máscara de bits.
    param([int]$Code)
    $mapa = @(
        @(1, 'error en la línea de comandos'), @(2, 'no se pudo abrir el dispositivo'),
        @(4, 'falló un comando SMART'), @(8, 'el disco informa que está fallando'),
        @(16, 'atributo pre-fail por debajo del umbral'), @(32, 'atributo old-age por debajo del umbral en el pasado'),
        @(64, 'el registro de errores del disco tiene entradas'), @(128, 'el registro de autotests tiene errores')
    )
    $t = @()
    foreach ($m in $mapa) { if (($Code -band [int]$m[0]) -ne 0) { $t += [string]$m[1] } }
    return $t
}

function Invoke-SmartctlJson {
    # Lee un disco con -a -j; si no hay datos reintenta con -d sat y -d nvme.
    param([string]$Exe, [string]$Dev, [string]$Tipo, [int]$N)
    $logs = $script:Ctx.LogsDir
    $tipos = @()
    $tipos += [string]$Tipo
    foreach ($t in @('sat', 'nvme')) { if ($tipos -notcontains $t) { $tipos += $t } }
    $res = New-Object psobject -Property @{ Dev = $Dev; Tipo = ''; Json = $null; ExitCode = 0; Ok = $false; Probados = @() }
    foreach ($t in $tipos) {
        $arg = '-a -j'
        $etq = 'auto'
        if ($t) { $arg += ' -d ' + $t; $etq = $t }
        $arg += ' ' + $Dev
        $r = Invoke-ToolCapture -Exe $Exe -Arguments $arg -OutFile (Join-Path $logs ('smartctl_{0}_{1}.json' -f $N, $etq)) -TimeoutSec 60
        $res.Probados += $etq
        $j = ConvertFrom-SmartJson $r.Text
        if ($r.Ran -and (Test-SmartTieneDatos $j)) {
            $res.Json = $j; $res.Tipo = $etq; $res.ExitCode = [int]$r.ExitCode; $res.Ok = $true
            return $res
        }
    }
    return $res
}

function Get-SmartEvaluacion {
    # Recibe el resultado de Invoke-SmartctlJson (con datos) y devuelve estado, detalle y extras.
    param($Info, $Hist)
    $j = $Info.Json
    $code = 0
    if ($Info.ExitCode) { $code = [int]$Info.ExitCode }
    $fallas = @(); $revisar = @(); $avisos = @(); $extra = @()
    $serie = [string]$j.serial_number
    $modelo = [string]$j.model_name
    $realloc = $null

    # --- Atributos ATA (flags.prefailure distingue pre-fail de old-age) ---
    $tabla = @()
    if ($j.ata_smart_attributes -and $j.ata_smart_attributes.table) { $tabla = @($j.ata_smart_attributes.table) }
    foreach ($a in $tabla) {
        if (-not $a) { continue }
        $id = 0; try { $id = [int]$a.id } catch { }
        $pre = $false
        if ($a.flags -and $a.flags.prefailure) { $pre = [bool]$a.flags.prefailure }
        $raw = $null
        if ($a.raw -and $a.raw.value -ne $null) { try { $raw = [int64]$a.raw.value } catch { } }
        $desc = '{0} (id {1}): valor {2}, peor {3}, umbral {4}' -f [string]$a.name, $id, $a.value, $a.worst, $a.thresh
        $wf = [string]$a.when_failed
        if ($wf -eq 'now') {
            if ($pre) { $fallas += ('Atributo pre-fail en falla ahora: ' + $desc) }
            else { $revisar += ('Atributo old-age por debajo del umbral (suele ser desgaste normal o un falso positivo): ' + $desc) }
        } elseif ($wf -eq 'past') {
            $extra += ('Histórico: cayó por debajo del umbral en el pasado: ' + $desc)
        }
        if ($id -eq 5) { $realloc = $raw }
        if (($id -eq 197 -or $id -eq 198 -or $id -eq 187) -and $raw -ne $null -and $raw -gt 0) {
            $avisos += ('{0}: {1}' -f [string]$a.name, $raw)
        }
    }

    # --- Sectores reasignados: >0 aviso; 100 o más o creciendo = falla ---
    if ($realloc -ne $null -and $realloc -gt 0) {
        if ($realloc -ge 100) {
            $fallas += ('Sectores reasignados: {0} (100 o más)' -f $realloc)
        } else {
            $avisos += ('Sectores reasignados: {0}' -f $realloc)
        }
        if ($serie -and $Hist -and $Hist.ContainsKey($serie)) {
            $ant = $null
            try { $ant = [int64]$Hist[$serie].Reasignados } catch { }
            if ($ant -ne $null -and $realloc -gt $ant) {
                $fallas += ('Sectores reasignados creciendo: {0} en la corrida anterior ({1}), {2} ahora' -f $ant, [string]$Hist[$serie].Fecha, $realloc)
            }
        }
    } elseif ($realloc -ne $null) {
        $extra += 'Sectores reasignados: 0'
    }

    # --- NVMe ---
    $n = $j.nvme_smart_health_information_log
    if ($n) {
        $cw = 0; try { $cw = [int]$n.critical_warning } catch { }
        if (($cw -band 29) -ne 0) { $fallas += ('Alerta crítica del disco NVMe (critical_warning = {0})' -f $cw) }
        if (($cw -band 2) -ne 0) { $avisos += 'El disco NVMe informa temperatura fuera de rango' }
        $me = 0; try { $me = [int64]$n.media_errors } catch { }
        if ($me -gt 0) { $avisos += ('Errores de integridad de datos (media errors): {0}' -f $me) }
        $pu = $null; try { $pu = [int]$n.percentage_used } catch { }
        if ($pu -ne $null) {
            $extra += ('Vida usada: {0}%' -f $pu)
            if ($pu -ge 80) { $avisos += ('Desgaste alto: {0}% de vida usada' -f $pu) }
        }
        if ($n.available_spare -ne $null) { $extra += ('Reserva disponible: {0}% (mínimo {1}%)' -f $n.available_spare, $n.available_spare_threshold) }
    }

    # --- Autoevaluación global y código de salida ---
    $paso = $null
    if ($j.smart_status -ne $null -and $j.smart_status.passed -ne $null) { $paso = [bool]$j.smart_status.passed }
    if ($paso -eq $false) { $fallas += 'Autoevaluación SMART del disco: FALLÓ' }
    elseif (($code -band 8) -ne 0) { $fallas += 'smartctl informa que el disco está fallando (código de salida 8)' }
    if (($code -band 16) -ne 0 -and -not ($fallas | Where-Object { $_ -like 'Atributo pre-fail*' })) {
        $fallas += 'Hay un atributo pre-fail por debajo del umbral (código de salida 16)'
    }

    # --- Autotests: último con error = falla; error viejo = a confirmar ---
    $ult = $null
    if ($j.ata_smart_self_test_log -and $j.ata_smart_self_test_log.standard -and $j.ata_smart_self_test_log.standard.table) {
        $ult = @($j.ata_smart_self_test_log.standard.table) | Select-Object -First 1
    }
    $ultMal = $false
    if ($ult -and $ult.status -and $ult.status.passed -ne $null -and [bool]$ult.status.passed -eq $false -and ([string]$ult.status.string) -notmatch 'Aborted|Interrupted|progress|Self-test routine') {
        $ultMal = $true
        $fallas += ('El último autotest del disco terminó con error: {0} (a las {1} h de uso)' -f [string]$ult.status.string, $ult.lifetime_hours)
    }
    if (($code -band 128) -ne 0 -and -not $ultMal) {
        $revisar += 'El historial de autotests tiene errores, pero no el último: confirmar con un autotest extendido (Etapa 4, opción 2)'
    }

    # --- Datos de contexto ---
    if ($j.power_on_time -and $j.power_on_time.hours -ne $null) { $extra += ('Horas encendido: {0}' -f $j.power_on_time.hours) }
    if ($n -and $n.power_on_hours -ne $null -and -not ($j.power_on_time)) { $extra += ('Horas encendido: {0}' -f $n.power_on_hours) }
    if ($j.temperature -and $j.temperature.current -ne $null -and [int]$j.temperature.current -gt 0) { $extra += ('Temperatura: {0} °C' -f $j.temperature.current) }
    if ($serie) { $extra += ('Número de serie: ' + $serie) }
    $via = ('Leído como {0}' -f $Info.Dev)
    if ($Info.Tipo -and $Info.Tipo -ne 'auto') { $via += (' (-d {0})' -f $Info.Tipo) }
    $extra += $via
    $txtSalida = @(Get-SmartExitTexto $code)
    if ($code -ne 0) { $extra += ('Código de salida de smartctl: {0}{1}' -f $code, $(if ($txtSalida.Count -gt 0) { ' = ' + ($txtSalida -join '; ') } else { '' })) }
    else { $extra += 'Código de salida de smartctl: 0' }
    if ($Info.Duplicados -and @($Info.Duplicados).Count -gt 0) { $extra += ('Es el mismo disco que {0} (se muestra una sola vez)' -f (@($Info.Duplicados) -join ', ')) }

    # --- Estado final ---
    $estado = 'OK'; $det = 'Autoevaluación del disco: aprobada'
    if ($fallas.Count -gt 0) {
        $estado = 'FAIL'; $det = $fallas[0]
        if ($fallas.Count -gt 1) { $det += (' (y {0} hallazgo(s) más)' -f ($fallas.Count - 1)) }
    } elseif ($revisar.Count -gt 0) {
        $estado = 'REVISAR'; $det = $revisar[0]
    } elseif ($avisos.Count -gt 0) {
        $estado = 'WARN'; $det = 'Aprobó, pero hay valores a revisar: ' + $avisos[0]
    } elseif ($paso -eq $null) {
        $estado = 'INFO'; $det = 'El disco no informa autoevaluación global; no hay atributos en falla.'
    }
    $lineas = @()
    foreach ($x in $fallas) { $lineas += ('FALLA: ' + $x) }
    foreach ($x in $revisar) { $lineas += ('REVISAR: ' + $x) }
    foreach ($x in $avisos) { $lineas += ('AVISO: ' + $x) }
    $lineas += $extra
    return (New-Object psobject -Property @{ Estado = $estado; Detalle = $det; Extra = $lineas; Serie = $serie; Reasignados = $realloc; Modelo = $modelo })
}

function Get-SmartChecks {
    param([string]$Exe)
    $Sec = 'Almacenamiento'
    $c = @()
    $logs = $script:Ctx.LogsDir
    $scan = Invoke-ToolCapture -Exe $Exe -Arguments '--scan -j' -OutFile (Join-Path $logs 'smartctl_scan.json') -TimeoutSec 60
    $sj = ConvertFrom-SmartJson $scan.Text
    if (-not $sj -or -not $sj.devices) {
        return @(New-Check $Sec 'smart.scan' 'SMART (smartctl)' 'NA' 'smartctl no encontró discos o no devolvió JSON válido (se necesita smartmontools 7 o superior).')
    }
    $lecturas = @()
    $n = 0
    foreach ($d in @($sj.devices)) {
        $n++
        $lecturas += (Invoke-SmartctlJson -Exe $Exe -Dev ([string]$d.name) -Tipo ([string]$d.type) -N $n)
    }

    # Deduplicar por número de serie: el mismo disco aparece como /dev/sda y /dev/csmi0,0
    $grupos = @{}
    $orden = @()
    $sinDatos = @()
    foreach ($l in $lecturas) {
        if (-not $l.Ok) { $sinDatos += $l; continue }
        $k = [string]$l.Json.serial_number
        if (-not $k) { $k = 'sin-serie-' + $l.Dev }
        if (-not $grupos.ContainsKey($k)) { $grupos[$k] = @(); $orden += $k }
        $grupos[$k] += $l
    }
    $hist = Read-SmartHistorial
    $i = 0
    foreach ($k in $orden) {
        $i++
        $cands = @($grupos[$k] | Sort-Object @{ Expression = { $p = 0; if ($_.Json.ata_smart_attributes -or $_.Json.nvme_smart_health_information_log) { $p += 2 }; if ([string]$_.Dev -notmatch 'csmi') { $p += 1 }; -$p } })
        $mejor = $cands[0]
        $dups = @()
        foreach ($o in $cands) { if ($o.Dev -ne $mejor.Dev) { $dups += [string]$o.Dev } }
        $mejor | Add-Member -NotePropertyName Duplicados -NotePropertyValue $dups -Force
        $ev = Get-SmartEvaluacion -Info $mejor -Hist $hist
        $nombre = 'SMART {0}' -f $mejor.Dev
        if ($ev.Modelo) { $nombre = 'SMART {0} - {1}' -f $mejor.Dev, $ev.Modelo }
        $c += New-Check $Sec ('smart.' + $i) $nombre $ev.Estado $ev.Detalle $ev.Extra
        if ($ev.Serie -and $ev.Reasignados -ne $null) {
            $hist[[string]$ev.Serie] = @{ Fecha = (Get-Date -Format 'yyyy-MM-dd HH:mm'); Reasignados = [int64]$ev.Reasignados; Modelo = [string]$ev.Modelo }
        }
    }
    Save-SmartHistorial $hist
    if ($sinDatos.Count -gt 0) {
        $lista = @($sinDatos | ForEach-Object { '{0}: sin datos SMART (probado: {1})' -f $_.Dev, (@($_.Probados) -join ', ') })
        $c += New-Check $Sec 'smart.na' 'SMART: dispositivos sin datos' 'NA' 'Estos dispositivos no informan SMART (es normal en pendrives y algunos adaptadores USB).' $lista
    }
    return $c
}
