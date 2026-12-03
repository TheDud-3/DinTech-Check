# Etapa1b.ps1 - Reporte base, parte 2: eventos, seguridad y software
# Compatible con Windows PowerShell 5.0 o superior. Guardar siempre como UTF-8 con BOM.

# =====================================================================================================
# 6. EVENTOS Y ESTABILIDAD
# =====================================================================================================
function Get-EventsRead {
    # Distingue "no hay eventos" (Ok, vacío) de "no se pudo leer el registro" (Ok = $false).
    param([hashtable]$Filter)
    $r = New-Object psobject -Property @{ Ok = $true; Events = @(); Error = '' }
    try {
        $r.Events = @(Get-WinEvent -FilterHashtable $Filter -ErrorAction Stop)
    } catch {
        if ([string]$_.FullyQualifiedErrorId -notmatch 'NoMatchingEventsFound') {
            $r.Ok = $false
            $r.Error = [string]$_.Exception.Message
        }
    }
    return $r
}

function Get-EventDataValue {
    # Lee un campo con nombre del XML del evento (no depende del idioma).
    param($Ev, [string]$Name)
    try {
        $x = [xml]$Ev.ToXml()
        foreach ($d in @($x.Event.EventData.Data)) { if ($d.Name -eq $Name) { return [string]$d.'#text' } }
    } catch { }
    return $null
}

function Get-BugcheckDeEvento1001 {
    # El evento 1001 de WER trae el código en el primer valor tipo 0x000000D1 (...). Devuelve [int64] o $null.
    param($Ev)
    try {
        $x = [xml]$Ev.ToXml()
        foreach ($d in @($x.Event.EventData.Data)) {
            $t = [string]$d.'#text'
            if ($t -match '^\s*0x([0-9a-fA-F]+)') { return [Convert]::ToInt64($matches[1], 16) }
        }
    } catch { }
    return $null
}

function Get-BugcheckInfo {
    # Nombre y causa probable de los pantallazos más comunes (tabla propia, ver NOTICE.txt).
    param([int64]$Code)
    $t = @{
        '0xA' = @('IRQL_NOT_LESS_OR_EQUAL', 'Driver defectuoso, RAM o un dispositivo con falla.')
        '0x1A' = @('MEMORY_MANAGEMENT', 'RAM defectuosa o driver. Probar MemTest86.')
        '0x1E' = @('KMODE_EXCEPTION_NOT_HANDLED', 'Driver o software incompatible.')
        '0x24' = @('NTFS_FILE_SYSTEM', 'Sistema de archivos o disco dañado.')
        '0x2E' = @('DATA_BUS_ERROR', 'RAM defectuosa o error de bus.')
        '0x3B' = @('SYSTEM_SERVICE_EXCEPTION', 'Driver (video o antivirus) o archivos del sistema dañados.')
        '0x4E' = @('PFN_LIST_CORRUPT', 'RAM defectuosa o driver.')
        '0x50' = @('PAGE_FAULT_IN_NONPAGED_AREA', 'RAM defectuosa, disco con problemas o driver.')
        '0x51' = @('REGISTRY_ERROR', 'Disco o archivos del registro dañados.')
        '0x77' = @('KERNEL_STACK_INPAGE_ERROR', 'Disco, cable o controladora con problemas.')
        '0x7A' = @('KERNEL_DATA_INPAGE_ERROR', 'Disco, cable o controladora; a veces RAM.')
        '0x7B' = @('INACCESSIBLE_BOOT_DEVICE', 'Controlador de almacenamiento, modo SATA (AHCI/RAID) o disco.')
        '0x7E' = @('SYSTEM_THREAD_EXCEPTION_NOT_HANDLED', 'Driver (suele nombrar el archivo .sys).')
        '0x7F' = @('UNEXPECTED_KERNEL_MODE_TRAP', 'RAM, sobrecalentamiento o CPU.')
        '0x9F' = @('DRIVER_POWER_STATE_FAILURE', 'Driver que falla al suspender o reanudar (USB, red, video).')
        '0xA0' = @('INTERNAL_POWER_ERROR', 'Administración de energía: BIOS o driver.')
        '0xBE' = @('ATTEMPTED_WRITE_TO_READONLY_MEMORY', 'Driver defectuoso.')
        '0xC2' = @('BAD_POOL_CALLER', 'Driver defectuoso.')
        '0xC4' = @('DRIVER_VERIFIER_DETECTED_VIOLATION', 'Driver con una violación detectada.')
        '0xC5' = @('DRIVER_CORRUPTED_EXPOOL', 'Driver o RAM.')
        '0xD1' = @('DRIVER_IRQL_NOT_LESS_OR_EQUAL', 'Driver (red, video o audio) o RAM.')
        '0xEA' = @('THREAD_STUCK_IN_DEVICE_DRIVER', 'Driver de video o GPU con problemas.')
        '0xEF' = @('CRITICAL_PROCESS_DIED', 'Archivos del sistema dañados, disco o driver.')
        '0xF4' = @('CRITICAL_OBJECT_TERMINATION', 'Disco o controladora: terminó un proceso crítico.')
        '0xFC' = @('ATTEMPTED_EXECUTE_OF_NOEXECUTE_MEMORY', 'Driver o RAM.')
        '0x101' = @('CLOCK_WATCHDOG_TIMEOUT', 'CPU, BIOS u overclock.')
        '0x109' = @('CRITICAL_STRUCTURE_CORRUPTION', 'RAM o driver.')
        '0x10E' = @('VIDEO_MEMORY_MANAGEMENT_INTERNAL', 'GPU o driver de video.')
        '0x116' = @('VIDEO_TDR_FAILURE', 'Driver de video o GPU (temperatura, falla).')
        '0x117' = @('VIDEO_TDR_TIMEOUT_DETECTED', 'Driver de video o GPU.')
        '0x119' = @('VIDEO_SCHEDULER_INTERNAL_ERROR', 'GPU o driver de video.')
        '0x124' = @('WHEA_UNCORRECTABLE_ERROR', 'Error de hardware: CPU, RAM, placa o fuente.')
        '0x133' = @('DPC_WATCHDOG_VIOLATION', 'Driver o firmware del SSD o de la controladora.')
        '0x139' = @('KERNEL_SECURITY_CHECK_FAILURE', 'Driver o RAM.')
        '0x13A' = @('KERNEL_MODE_HEAP_CORRUPTION', 'Driver o RAM.')
        '0x141' = @('VIDEO_ENGINE_TIMEOUT_DETECTED', 'GPU o driver de video.')
        '0x154' = @('UNEXPECTED_STORE_EXCEPTION', 'SSD o disco, o driver de almacenamiento.')
        '0xC000021A' = @('STATUS_SYSTEM_PROCESS_TERMINATED', 'Archivos del sistema dañados (winlogon o csrss).')
        '0xC0000221' = @('STATUS_IMAGE_CHECKSUM_MISMATCH', 'Archivo del sistema o disco dañado.')
    }
    $hex = '0x{0:X}' -f $Code
    if ($t.ContainsKey($hex)) { return @($hex, $t[$hex][0], $t[$hex][1]) }
    return @($hex, '(sin nombre en la tabla)', 'Causa no catalogada: buscar el código en la documentación de Microsoft.')
}

function Test-Eventos {
    $S = 'Eventos y estabilidad'
    $c = @()
    $h = 24
    if ($script:Ctx.HorasEventos) { $h = [int]$script:Ctx.HorasEventos }
    if ($h -le 0) { $h = 24 }
    $desde = (Get-Date).AddHours(-$h)
    $logsDir = $script:Ctx.LogsDir

    # Todos los críticos y errores (se guardan en un CSV como evidencia)
    $sysR = Get-EventsRead @{ LogName = 'System'; Level = 1, 2; StartTime = $desde }
    $appR = Get-EventsRead @{ LogName = 'Application'; Level = 1, 2; StartTime = $desde }
    $sysErr = @($sysR.Events)
    $appErr = @($appR.Events)
    $todos = @($sysErr + $appErr)
    $tituloTotal = ("Críticos y errores (últimas {0} h)" -f $h)
    if (-not $sysR.Ok -and -not $appR.Ok) {
        $c += New-Check $S 'ev.total' $tituloTotal 'NA' 'No se pudo leer el registro de eventos (permisos o servicio de eventos detenido). Esto NO significa que no haya eventos.' @($sysR.Error)
    } elseif ($todos.Count -gt 0) {
        $filas = $todos | Sort-Object TimeCreated -Descending | ForEach-Object {
            $m = ([string]$_.Message) -replace '\s+', ' '
            if ($m.Length -gt 400) { $m = $m.Substring(0, 400) }
            New-Object psobject -Property @{
                Fecha = $_.TimeCreated.ToString('yyyy-MM-dd HH:mm:ss'); Registro = $_.LogName
                Origen = $_.ProviderName; Id = $_.Id; Nivel = $_.LevelDisplayName; Mensaje = $m
            }
        }
        try { $filas | Select-Object Fecha, Registro, Origen, Id, Nivel, Mensaje | Export-Csv -Path (Join-Path $logsDir 'eventos_criticos_y_errores.csv') -NoTypeInformation -Encoding UTF8 } catch { }
        $top = @($todos | Group-Object ProviderName | Sort-Object Count -Descending | Select-Object -First 8 | ForEach-Object { '{0}: {1}' -f $_.Name, $_.Count })
        $nota = ''
        if (-not $sysR.Ok -or -not $appR.Ok) { $nota = ' Ojo: uno de los dos registros no se pudo leer.' }
        $c += New-Check $S 'ev.total' $tituloTotal 'INFO' ("{0} en total (Sistema {1}, Aplicación {2}). Muchos son normales en cualquier Windows; lo importante está abajo.{3}" -f $todos.Count, $sysErr.Count, $appErr.Count, $nota) $top
    } else {
        $c += New-Check $S 'ev.total' $tituloTotal 'OK' 'Sin eventos críticos ni errores'
    }

    # Para los eventos de disco: traducir \Device\HarddiskN a modelo de disco
    $mapaDisco = @{}
    try {
        foreach ($pdk in @(Get-PhysicalDisk -ErrorAction Stop)) { $mapaDisco[[string]$pdk.DeviceId] = ('{0} ({1})' -f $pdk.FriendlyName, $pdk.BusType) }
    } catch {
        foreach ($dk in @(Get-CimSafe -ClassName 'Win32_DiskDrive')) { $mapaDisco[[string]$dk.Index] = ('{0} ({1})' -f $dk.Model, $dk.InterfaceType) }
    }

    # Eventos específicos que importan después de una reparación
    # Prov = filtro de proveedor (expresión regular, se aplica después de leer); MaxLevel = solo Crítico, Error o Aviso
    $provAlmac = '^(disk|stornvme|storahci|iaStor.*|UASPStor|atapi)$'
    $spec = @(
        @{ Id = 'ev.whea';    Nombre = 'Errores de hardware (WHEA)'; Nivel = 'FAIL'
           Filter = @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WHEA-Logger' }
           Texto = 'evento(s) de errores de hardware informados por WHEA (CPU, memoria o bus).' },
        @{ Id = 'ev.disk';    Nombre = 'Errores graves de disco (disk 7 y 11)'; Nivel = 'FAIL'
           Filter = @{ LogName = 'System'; ProviderName = 'disk'; Id = 7, 11 }
           Texto = 'bloque(s) defectuoso(s) o error de controladora de disco.' },
        @{ Id = 'ev.disk2';   Nombre = 'Reintentos, reinicios y paginación de disco (51, 129 y 153)'; Nivel = 'WARN'
           Filter = @{ LogName = 'System'; Id = 51, 129, 153 }; Prov = $provAlmac
           Texto = 'reintento(s), reinicio(s) del dispositivo o error(es) de paginación del disco (suelen indicar cable, controladora o disco con problemas).' },
        @{ Id = 'ev.ntfs';    Nombre = 'Corrupción del sistema de archivos (Ntfs 55)'; Nivel = 'FAIL'
           Filter = @{ LogName = 'System'; ProviderName = 'Ntfs'; Id = 55 }
           Texto = 'evento(s) de corrupción en la estructura del sistema de archivos.' },
        @{ Id = 'ev.ntfs2';   Nombre = 'Sistema de archivos a confirmar (Ntfs 98, 137 y 140)'; Nivel = 'REVISAR'
           Filter = @{ LogName = 'System'; ProviderName = 'Ntfs'; Id = 98, 137, 140 }; MaxLevel = 3
           Texto = 'evento(s) de error o aviso del sistema de archivos. Confirmar con chkdsk /scan (solo lectura).' },
        @{ Id = 'ev.display'; Nombre = 'Controlador de video sin respuesta (Display 4101)'; Nivel = 'WARN'
           Filter = @{ LogName = 'System'; ProviderName = 'Display'; Id = 4101 }
           Texto = 'vez/veces que el controlador de video dejó de responder y se recuperó.' },
        @{ Id = 'ev.recursos'; Nombre = 'Memoria agotada (Resource-Exhaustion 2004)'; Nivel = 'WARN'
           Filter = @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Resource-Exhaustion-Detector'; Id = 2004 }
           Texto = 'vez/veces que Windows se quedó sin memoria virtual (RAM insuficiente o un programa que pierde memoria).' }
    )
    foreach ($sp in $spec) {
        $f = $sp.Filter.Clone()
        $f.StartTime = $desde
        $rd = Get-EventsRead $f
        if (-not $rd.Ok) {
            $c += New-Check $S $sp.Id $sp.Nombre 'NA' 'No se pudo leer el registro de eventos: no se sabe si hay o no eventos.' @($rd.Error)
            continue
        }
        $ev = @($rd.Events)
        if ($sp.Prov) { $ev = @($ev | Where-Object { [string]$_.ProviderName -match $sp.Prov }) }
        if ($sp.MaxLevel) { $ev = @($ev | Where-Object { $_.Level -le $sp.MaxLevel }) }
        if ($ev.Count -gt 0) {
            $extra = @($ev | Sort-Object TimeCreated -Descending | Select-Object -First 5 | ForEach-Object {
                $m = ([string]$_.Message) -replace '\s+', ' '
                if ($m.Length -gt 140) { $m = $m.Substring(0, 140) + '...' }
                $quien = ''
                if ($m -match 'Harddisk(\d+)' -and $mapaDisco.ContainsKey($matches[1])) { $quien = ' [Harddisk' + $matches[1] + ' = ' + $mapaDisco[$matches[1]] + ']' }
                '{0} | {1} id {2} | {3}{4}' -f $_.TimeCreated.ToString('yyyy-MM-dd HH:mm'), $_.ProviderName, $_.Id, $m, $quien
            })
            $c += New-Check $S $sp.Id $sp.Nombre $sp.Nivel ("{0} {1}" -f $ev.Count, $sp.Texto) $extra
        } else {
            $c += New-Check $S $sp.Id $sp.Nombre 'OK' ("Ninguno en las últimas {0} h" -f $h)
        }
    }

    # Apagados inesperados y pantallazos: Kernel-Power 41 con BugcheckCode distinto de 0 ES un pantallazo, no se cuenta doble.
    $kpR = Get-EventsRead @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Power'; Id = 41; StartTime = $desde }
    $bcR = Get-EventsRead @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WER-SystemErrorReporting'; Id = 1001; StartTime = $desde }
    $sinBug = @(); $conBug = @()
    if ($kpR.Ok) {
        foreach ($e in @($kpR.Events)) {
            $n = [int64]0
            $v = Get-EventDataValue $e 'BugcheckCode'
            if ($v) {
                if ($v -match '^0x([0-9a-fA-F]+)$') { $n = [Convert]::ToInt64($matches[1], 16) } else { [void][int64]::TryParse($v, [ref]$n) }
            }
            if ($n -ne 0) { $conBug += New-Object psobject -Property @{ Fecha = $e.TimeCreated; Code = $n } } else { $sinBug += $e }
        }
    }
    if (-not $kpR.Ok) {
        $c += New-Check $S 'ev.kp41' 'Apagados inesperados (Kernel-Power 41)' 'NA' 'No se pudo leer el registro de eventos: no se sabe si hay o no eventos.' @($kpR.Error)
    } elseif ($sinBug.Count -gt 0) {
        $extra = @($sinBug | Sort-Object TimeCreated -Descending | Select-Object -First 5 | ForEach-Object { $_.TimeCreated.ToString('yyyy-MM-dd HH:mm') + ' | Kernel-Power id 41 | sin pantallazo (BugcheckCode 0)' })
        $txt = 'apagado(s) o reinicio(s) inesperado(s) sin pantallazo. Pueden ser apagados forzados durante la reparación.'
        if ($conBug.Count -gt 0) { $txt += (' Además hubo {0} con pantallazo (se cuentan abajo).' -f $conBug.Count) }
        $c += New-Check $S 'ev.kp41' 'Apagados inesperados (Kernel-Power 41)' 'WARN' ("{0} {1}" -f $sinBug.Count, $txt) $extra
    } elseif ($conBug.Count -gt 0) {
        $c += New-Check $S 'ev.kp41' 'Apagados inesperados (Kernel-Power 41)' 'OK' ('Los {0} Kernel-Power 41 corresponden a pantallazos: no se cuentan dos veces (ver Pantallazos azules).' -f $conBug.Count)
    } else {
        $c += New-Check $S 'ev.kp41' 'Apagados inesperados (Kernel-Power 41)' 'OK' ("Ninguno en las últimas {0} h" -f $h)
    }

    $pant = @()
    if ($bcR.Ok) {
        foreach ($e in @($bcR.Events)) {
            $code = Get-BugcheckDeEvento1001 $e
            if ($code -ne $null) { $pant += New-Object psobject -Property @{ Fecha = $e.TimeCreated; Code = [int64]$code } }
        }
    }
    foreach ($b in $conBug) {
        $hay = @($pant | Where-Object { [math]::Abs(($_.Fecha - $b.Fecha).TotalMinutes) -le 30 })
        if ($hay.Count -eq 0) { $pant += $b }
    }
    if (-not $bcR.Ok -and -not $kpR.Ok) {
        $c += New-Check $S 'ev.bugcheck' 'Pantallazos azules' 'NA' 'No se pudo leer el registro de eventos: no se sabe si hubo pantallazos.' @($bcR.Error)
    } elseif ($pant.Count -gt 0) {
        $ord = @($pant | Sort-Object Fecha -Descending)
        $filas = @()
        foreach ($p in ($ord | Select-Object -First 10)) {
            $inf = Get-BugcheckInfo ([int64]$p.Code)
            $filas += , @($p.Fecha.ToString('yyyy-MM-dd HH:mm'), [string]$inf[0], [string]$inf[1], [string]$inf[2])
        }
        $masRep = @($ord | Group-Object Code | Sort-Object Count -Descending | Select-Object -First 1)[0]
        $infRep = Get-BugcheckInfo ([int64]$masRep.Group[0].Code)
        $tabla = @{ Cols = @('Fecha', 'Código', 'Nombre', 'Causa probable'); Filas = $filas }
        $c += New-Check $S 'ev.bugcheck' 'Pantallazos azules' 'WARN' ('{0} pantallazo(s) en las últimas {1} h. El más frecuente: {2} {3}. Causa probable: {4}' -f $pant.Count, $h, $infRep[0], $infRep[1], $infRep[2]) @() $tabla
    } else {
        $c += New-Check $S 'ev.bugcheck' 'Pantallazos azules' 'OK' ("Ninguno en las últimas {0} h" -f $h)
    }

    # Volcados de memoria (últimos 30 días)
    $limite = (Get-Date).AddDays(-30)
    $dumps = @()
    $md = Join-Path $env:SystemRoot 'Minidump'
    if (Test-Path -LiteralPath $md) { $dumps += @(Get-ChildItem -Path $md -Filter '*.dmp' -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -gt $limite }) }
    $full = Join-Path $env:SystemRoot 'MEMORY.DMP'
    if (Test-Path -LiteralPath $full) { $f1 = Get-Item -LiteralPath $full; if ($f1.LastWriteTime -gt $limite) { $dumps += $f1 } }
    $lk = Join-Path $env:SystemRoot 'LiveKernelReports'
    if (Test-Path -LiteralPath $lk) { $dumps += @(Get-ChildItem -Path $lk -Recurse -Filter '*.dmp' -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -gt $limite }) }
    if ($dumps.Count -gt 0) {
        $ord = @($dumps | Sort-Object LastWriteTime -Descending)
        $lista = @($ord | Select-Object -First 10 | ForEach-Object { '{0} - {1}' -f $_.LastWriteTime.ToString('yyyy-MM-dd HH:mm'), $_.FullName })
        $c += New-Check $S 'ev.dumps' 'Volcados de memoria (últimos 30 días)' 'WARN' ("{0} volcado(s); el más reciente: {1}. Comparar con la fecha de la reparación." -f $dumps.Count, $ord[0].LastWriteTime.ToString('yyyy-MM-dd HH:mm')) $lista
    } else {
        $c += New-Check $S 'ev.dumps' 'Volcados de memoria (últimos 30 días)' 'OK' 'No hay volcados de memoria recientes'
    }

    # Índice de estabilidad de Windows
    $sm = @(Get-CimSafe -ClassName 'Win32_ReliabilityStabilityMetrics' | Sort-Object StartMeasurementDate -Descending | Select-Object -First 7)
    if ($sm.Count -gt 0) {
        $ult = [double]$sm[0].SystemStabilityIndex
        $prom = [math]::Round((($sm | ForEach-Object { [double]$_.SystemStabilityIndex } | Measure-Object -Average).Average), 1)
        $lista = @($sm | ForEach-Object { '{0}: {1}' -f $_.StartMeasurementDate.ToString('yyyy-MM-dd'), ([math]::Round([double]$_.SystemStabilityIndex, 1)) })
        $est = 'OK'
        if ($ult -lt 5) { $est = 'WARN' }
        $c += New-Check $S 'ev.estabilidad' 'Índice de estabilidad de Windows (1 a 10)' $est ("Último: {0}, promedio de los últimos días: {1}" -f ([math]::Round($ult, 1)), $prom) $lista
    } else {
        $c += New-Check $S 'ev.estabilidad' 'Índice de estabilidad de Windows (1 a 10)' 'NA' 'Sin datos de confiabilidad en este equipo'
    }
    return $c
}

# =====================================================================================================
# 7. SEGURIDAD
# =====================================================================================================
# Entradas del archivo hosts que dejan los antivirus (normales). Se pueden agregar más patrones.
$script:HostsFabricantes = @(
    '^gen-webserver\.internal$'    # Gen Digital (Norton, Avast, AVG, Avira)
)
# Dominios que nadie debería redirigir: Microsoft, Google, antivirus y bancos o billeteras.
$script:HostsSensibles = @(
    '(^|\.)(microsoft|windowsupdate|msftconnecttest|windows|live|office|office365|outlook|bing|msn|skype|xboxlive|azure)\.(com|net)$',
    '(^|\.)(google|googleapis|gstatic|gmail|youtube|googleusercontent)\.[a-z.]{2,}$',
    '(^|\.)(avast|avg|avira|norton|symantec|mcafee|kaspersky|bitdefender|eset|malwarebytes|sophos|trendmicro|f-secure|webroot|gendigital)\.[a-z.]{2,}$',
    'banco|bank|homebanking|santander|galicia|bbva|hsbc|icbc|supervielle|credicoop|itau|macro\.com\.ar|bna\.com\.ar|bancor|brubank|naranjax|mercadopago|mercadolibre|paypal'
)

function Get-HostsClase {
    # 'IP no local' | 'dominio sensible' | 'fabricante de antivirus' | 'otra'
    param([string]$Ip, [string]$Nombre)
    $ipLocal = ($Ip -match '^127\.' -or $Ip -eq '::1' -or $Ip -eq '0.0.0.0' -or $Ip -eq '::')
    $ipRed = ($Ip -match '^(10\.|192\.168\.|169\.254\.|172\.(1[6-9]|2[0-9]|3[01])\.)' -or $Ip -match '^(fe80:|f[cd][0-9a-f]{2}:)')
    if (-not $ipLocal -and -not $ipRed) { return 'IP no local' }
    foreach ($p in $script:HostsSensibles) { if ($Nombre -match $p) { return 'dominio sensible' } }
    if ($ipLocal) { foreach ($p in $script:HostsFabricantes) { if ($Nombre -match $p) { return 'fabricante de antivirus' } } }
    return 'otra'
}

function Test-HostsArchivo {
    param([string]$S)
    $hp = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
    if (-not (Test-Path -LiteralPath $hp)) { return $null }
    $entradas = @()
    foreach ($ln in @(Get-Content -LiteralPath $hp -ErrorAction SilentlyContinue)) {
        $t = (([string]$ln) -replace '#.*$', '').Trim()
        if (-not $t) { continue }
        $tok = @($t -split '\s+')
        if ($tok.Count -lt 2) { continue }
        for ($k = 1; $k -lt $tok.Count; $k++) {
            if ($tok[$k] -eq 'localhost') { continue }
            $entradas += New-Object psobject -Property @{ Ip = $tok[0]; Nombre = $tok[$k]; Clase = (Get-HostsClase $tok[0] $tok[$k]) }
        }
    }
    if ($entradas.Count -eq 0) { return (New-Check $S 'sec.hosts' 'Archivo hosts' 'OK' 'Sin entradas personalizadas') }
    $graves = @($entradas | Where-Object { $_.Clase -eq 'IP no local' -or $_.Clase -eq 'dominio sensible' })
    $fab = @($entradas | Where-Object { $_.Clase -eq 'fabricante de antivirus' })
    $otras = @($entradas | Where-Object { $_.Clase -eq 'otra' })
    $lineas = @($entradas | ForEach-Object { '{0} {1}  [{2}]' -f $_.Ip, $_.Nombre, $_.Clase })
    if ($graves.Count -gt 0) {
        return (New-Check $S 'sec.hosts' 'Archivo hosts' 'WARN' ('{0} entrada(s) redirigen dominios de bancos, Microsoft, Google o antivirus, o apuntan a una IP no local: pueden desviar sitios.' -f $graves.Count) (Format-Lista $lineas 12))
    }
    $partes = @()
    if ($fab.Count -gt 0) { $partes += ('{0} de fabricantes de antivirus (normales)' -f $fab.Count) }
    if ($otras.Count -gt 0) { $partes += ('{0} otra(s) que apuntan a esta PC o a la red interna' -f $otras.Count) }
    return (New-Check $S 'sec.hosts' 'Archivo hosts' 'INFO' ('Entradas: ' + ($partes -join ' y ') + '. Ninguna redirige dominios sensibles.') (Format-Lista $lineas 12))
}

function Test-Seguridad {
    $S = 'Seguridad'
    $c = @()

    # Antivirus (Centro de seguridad)
    $av = @(Get-CimSafe -ClassName 'AntiVirusProduct' -Namespace 'root/SecurityCenter2')
    $mp = $null
    try { $mp = Get-MpComputerStatus -ErrorAction Stop } catch { $mp = $null }
    $otroAv = @()
    if ($av.Count -gt 0) {
        $lineas = @()
        $activos = @()
        foreach ($a in $av) {
            $hex = '{0:x6}' -f ([uint32]$a.productState)
            $on = ($hex.Substring(2, 2) -eq '10' -or $hex.Substring(2, 2) -eq '11')
            $upd = ($hex.Substring(4, 2) -eq '00')
            $txtOn = 'inactivo'
            if ($on) { $txtOn = 'activo'; $activos += [string]$a.displayName }
            $txtUp = 'firmas desactualizadas'
            if ($upd) { $txtUp = 'firmas al día' }
            $lineas += ('{0}: {1}, {2}' -f $a.displayName, $txtOn, $txtUp)
        }
        $otroAv = @($activos | Where-Object { $_ -notmatch 'Defender' })
        if ($activos.Count -eq 0) {
            $c += New-Check $S 'sec.av' 'Antivirus' 'FAIL' 'No hay ningún antivirus activo.' $lineas
        } elseif ($activos.Count -gt 1) {
            $c += New-Check $S 'sec.av' 'Antivirus' 'WARN' ("Hay {0} antivirus activos a la vez: {1}. Dejar solo uno." -f $activos.Count, ($activos -join ', ')) $lineas
        } else {
            $c += New-Check $S 'sec.av' 'Antivirus' 'OK' ("Un solo antivirus activo: {0}" -f $activos[0]) $lineas
        }
    } elseif ($mp) {
        if ($mp.RealTimeProtectionEnabled) { $c += New-Check $S 'sec.av' 'Antivirus' 'OK' 'Microsoft Defender con protección en tiempo real activa' }
        else { $c += New-Check $S 'sec.av' 'Antivirus' 'FAIL' 'Microsoft Defender sin protección en tiempo real.' }
    } else {
        $c += New-Check $S 'sec.av' 'Antivirus' 'NA' 'No se pudo consultar el estado del antivirus'
    }

    if ($mp) {
        $extra = @()
        $est = 'OK'
        $edad = $null
        try { $edad = [int]$mp.AntivirusSignatureAge } catch { }
        $extra += ("Servicio: {0} | Tiempo real: {1} | Antispyware: {2}" -f $mp.AMServiceEnabled, $mp.RealTimeProtectionEnabled, $mp.AntispywareEnabled)
        # 65535 días es el valor «desconocido» de Defender: no se muestra como si fuera una antigüedad real
        $edadValida = ($edad -ne $null -and $edad -lt 60000)
        if ($edadValida) { $extra += ("Firmas actualizadas hace {0} día(s)" -f $edad); if ($edad -gt 7) { $est = 'WARN' } }
        elseif ($edad -ne $null) { $extra += 'Antigüedad de las firmas: desconocida' }
        if ($otroAv.Count -gt 0 -and -not $mp.RealTimeProtectionEnabled) {
            $c += New-Check $S 'sec.defender' 'Microsoft Defender' 'INFO' ("Inactivo porque protege otro antivirus ({0}). Es lo normal." -f ($otroAv -join ', ')) $extra
        } else {
            $c += New-Check $S 'sec.defender' 'Microsoft Defender' $est 'Estado informado por Windows' $extra
        }
    }

    # Firewall
    $fw = $null
    try { $fw = @(Get-NetFirewallProfile -ErrorAction Stop) } catch { $fw = $null }
    if ($fw) {
        $off = @($fw | Where-Object { [string]$_.Enabled -eq 'False' } | ForEach-Object { [string]$_.Name })
        if ($off.Count -eq 0) { $c += New-Check $S 'sec.firewall' 'Firewall de Windows' 'OK' 'Activo en todos los perfiles' }
        else { $c += New-Check $S 'sec.firewall' 'Firewall de Windows' 'WARN' ("Desactivado en: {0}" -f ($off -join ', ')) }
    } else {
        $c += New-Check $S 'sec.firewall' 'Firewall de Windows' 'NA' 'No se pudo consultar'
    }

    # UAC
    $lua = (Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -ErrorAction SilentlyContinue).EnableLUA
    if ($lua -eq 1) { $c += New-Check $S 'sec.uac' 'Control de cuentas de usuario (UAC)' 'OK' 'Activado' }
    elseif ($lua -eq 0) { $c += New-Check $S 'sec.uac' 'Control de cuentas de usuario (UAC)' 'WARN' 'Desactivado' }

    # Cifrado
    $bl = $null
    try { $bl = @(Get-BitLockerVolume -ErrorAction Stop) } catch { $bl = $null }
    if ($bl) {
        $act = @()
        foreach ($v in $bl) {
            $on = ([string]$v.ProtectionStatus -eq 'On' -or [string]$v.ProtectionStatus -eq '1')
            $pct = 0
            try { $pct = [double]$v.EncryptionPercentage } catch { }
            if ($on -or $pct -gt 0) { $act += ("{0} ({1}% cifrado)" -f $v.MountPoint, $pct) }
        }
        if ($act.Count -gt 0) {
            $c += New-Check $S 'sec.bitlocker' 'Cifrado (BitLocker)' 'WARN' 'Hay unidades cifradas: confirmar que el cliente tiene la clave de recuperación antes de entregar.' $act
        } else {
            $c += New-Check $S 'sec.bitlocker' 'Cifrado (BitLocker)' 'OK' 'Sin unidades cifradas'
        }
    } else {
        $md = Join-Path $env:SystemRoot 'System32\manage-bde.exe'
        if (Test-Path -LiteralPath $md) {
            $r = Invoke-ToolCapture -Exe $md -Arguments '-status' -OutFile (Join-Path $script:Ctx.LogsDir 'bitlocker_status.txt') -TimeoutSec 30
            if ($r.Text -match 'Protection On|Protecci.{1,3}n activada') {
                $c += New-Check $S 'sec.bitlocker' 'Cifrado (BitLocker)' 'WARN' 'Hay unidades con BitLocker activo: confirmar que el cliente tiene la clave de recuperación.'
            } elseif ($r.Text.Length -gt 20) {
                $c += New-Check $S 'sec.bitlocker' 'Cifrado (BitLocker)' 'OK' 'Sin protección BitLocker activa'
            } else {
                $c += New-Check $S 'sec.bitlocker' 'Cifrado (BitLocker)' 'NA' 'No se pudo consultar'
            }
        } else {
            $c += New-Check $S 'sec.bitlocker' 'Cifrado (BitLocker)' 'NA' 'Esta edición de Windows no incluye BitLocker'
        }
    }

    # Arranque seguro y TPM (informativo)
    if ($script:Ctx.Env -and $script:Ctx.Env.Firmware) {
        $fwi = $script:Ctx.Env.Firmware
        $tpmTxt = 'no consultado'
        try { $t = Get-Tpm -ErrorAction Stop; $tpmTxt = ("presente: {0}, listo: {1}" -f $t.TpmPresent, $t.TpmReady) } catch { }
        $c += New-Check $S 'sec.arranque' 'Arranque seguro y TPM' 'INFO' ("Modo {0}, Secure Boot {1}, TPM {2}" -f $fwi.Modo, $fwi.SecureBoot, $tpmTxt)
    }

    # Archivo hosts
    $htc = Test-HostsArchivo $S
    if ($htc) { $c += $htc }

    # Proxy del usuario
    $ie = Get-ItemProperty -Path 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction SilentlyContinue
    if ($ie) {
        $px = @()
        if ($ie.ProxyEnable -eq 1) { $px += ("Proxy manual: {0}" -f $ie.ProxyServer) }
        if ($ie.AutoConfigURL) { $px += ("Script de configuración automática: {0}" -f $ie.AutoConfigURL) }
        if ($px.Count -gt 0) { $c += New-Check $S 'sec.proxy' 'Proxy' 'WARN' 'Hay un proxy configurado: puede ser un resto de otro programa.' $px }
        else { $c += New-Check $S 'sec.proxy' 'Proxy' 'OK' 'Sin proxy configurado' }
    }

    # Cuentas locales
    $users = @(Get-CimSafe -ClassName 'Win32_UserAccount' -Filter 'LocalAccount=True')
    if ($users.Count -gt 0) {
        $lista = @($users | ForEach-Object { $t = ''; if ($_.Disabled) { $t = ' (deshabilitada)' }; '{0}{1}' -f $_.Name, $t })
        $c += New-Check $S 'sec.cuentas' 'Cuentas locales' 'INFO' ("{0} cuenta(s). Verificar que existan solo las necesarias y las contraseñas acordadas." -f $users.Count) $lista
    }
    return $c
}

# =====================================================================================================
# 8. SOFTWARE INSTALADO E INICIO
# =====================================================================================================
function Test-Software {
    $S = 'Software e inicio'
    $c = @()
    $logsDir = $script:Ctx.LogsDir

    $paths = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    $apps = @()
    foreach ($p in $paths) {
        $apps += @(Get-ItemProperty -Path $p -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -and -not $_.SystemComponent } |
                   Select-Object DisplayName, DisplayVersion, Publisher, InstallDate)
    }
    $apps = @($apps | Sort-Object DisplayName -Unique)
    if ($apps.Count -gt 0) {
        try { $apps | Export-Csv -Path (Join-Path $logsDir 'programas_instalados.csv') -NoTypeInformation -Encoding UTF8 } catch { }
        $c += New-Check $S 'sw.total' 'Programas instalados' 'INFO' ("{0} programas (lista completa en logs\programas_instalados.csv)" -f $apps.Count)

        $pup = @($apps | Where-Object { $_.DisplayName -match 'Driver Booster|Driver ?Easy|DriverPack|Driver Talent|Advanced SystemCare|IObit|Reimage|MacKeeper|PC Cleaner|PC Optimizer|Systweak|OneSafe|Conduit|Ask Toolbar|SearchProtect|WebCompanion|Wajam' } | ForEach-Object { $_.DisplayName })
        if ($pup.Count -gt 0) {
            $c += New-Check $S 'sw.pup' 'Programas «optimizadores» o publicitarios' 'WARN' 'Hay programas que suelen traer problemas: revisar con el cliente.' $pup
        } else {
            $c += New-Check $S 'sw.pup' 'Programas «optimizadores» o publicitarios' 'OK' 'No se detectaron los más comunes'
        }

        $familias = @{}
        foreach ($a in $apps) {
            if ($a.DisplayName -match '^(Avast|AVG|McAfee|Norton|Kaspersky|Bitdefender|ESET|Avira|Panda|Trend Micro|360 Total|F-Secure|Sophos|Webroot)') {
                $familias[$matches[1]] = $a.DisplayName
            }
        }
        if ($familias.Count -gt 1) {
            $c += New-Check $S 'sw.av_instalados' 'Antivirus instalados' 'WARN' ("Hay {0} antivirus instalados: revisar si quedó alguno sobrante." -f $familias.Count) @($familias.Values)
        } elseif ($familias.Count -eq 1) {
            $c += New-Check $S 'sw.av_instalados' 'Antivirus instalados' 'INFO' ("Antivirus de terceros: {0}" -f (@($familias.Values)[0]))
        }
    } else {
        $c += New-Check $S 'sw.total' 'Programas instalados' 'NA' 'No se pudo leer la lista de programas'
    }

    # Programas de inicio
    $ar = $null
    if ($script:Ctx.Env -and $script:Ctx.Env.Herramientas) { $ar = $script:Ctx.Env.Herramientas.'Autoruns (CLI)' }
    $usoAutoruns = $false
    if ($ar -and (Test-Path -LiteralPath $ar)) {
        Write-Host '      revisando programas de inicio con Autoruns...' -ForegroundColor DarkGray
        $r = Invoke-ToolCapture -Exe $ar -Arguments '-accepteula -nobanner -a * -c -m -s' -OutFile (Join-Path $logsDir 'inicio_autoruns.csv') -TimeoutSec 240
        if ($r.Ran -and $r.Text.Length -gt 50) {
            $csv = @(($r.Text -split "`r?`n") | ConvertFrom-Csv -ErrorAction SilentlyContinue)
            if ($csv.Count -ge 0 -and $csv.Count -lt 5000) {
                $usoAutoruns = $true
                $huerf = @($csv | Where-Object { $_.Entry -and ([string]$_.'Image Path') -match 'File not found|Archivo no encontrado' })
                $noVer = @($csv | Where-Object { $_.Entry -and ([string]$_.'Image Path') -notmatch 'File not found|Archivo no encontrado' -and ([string]$_.Signer) -notmatch '^\(Verified\)' -and ([string]$_.Enabled -eq '' -or [string]$_.Enabled -match 'enabled') })
                $sensibles = @($noVer | Where-Object { [string]$_.Category -match '^(Drivers|Image Hijacks|AppInit|Winlogon|Boot Execute)' })
                $comunes = @($noVer | Where-Object { [string]$_.Category -match '^(Logon|Scheduled Tasks|Services)' })
                if ($sensibles.Count -gt 0) {
                    $ls = @($sensibles | ForEach-Object { '{0} [{1}] -> {2}' -f $_.Entry, $_.Category, $_.'Image Path' })
                    $c += New-Check $S 'sw.inicio' 'Programas de inicio (Autoruns)' 'WARN' ("{0} entrada(s) sensible(s) sin firma verificada (drivers, secuestros, arranque): revisar." -f $sensibles.Count) (Format-Lista $ls 12)
                } else {
                    $c += New-Check $S 'sw.inicio' 'Programas de inicio (Autoruns)' 'OK' ("Sin entradas sensibles sin firma. {0} entrada(s) de terceros en total." -f $csv.Count)
                }
                if ($huerf.Count -gt 0) {
                    $lh = @($huerf | ForEach-Object { '{0} [{1}]' -f $_.Entry, $_.Category })
                    $c += New-Check $S 'sw.inicio3' 'Entradas de inicio sin archivo (huérfanas)' 'INFO' ("{0} entrada(s) apuntan a un archivo que ya no existe (restos de programas desinstalados); no hacen daño pero se pueden limpiar." -f $huerf.Count) (Format-Lista $lh 12)
                }
                if ($comunes.Count -gt 0) {
                    $lc = @($comunes | ForEach-Object { '{0} [{1}] -> {2}' -f $_.Entry, $_.Category, $_.'Image Path' })
                    $c += New-Check $S 'sw.inicio2' 'Inicio, tareas y servicios sin firma verificada' 'INFO' ("{0} entrada(s): es común en programas legítimos sin firma; revisar si alguna no corresponde." -f $comunes.Count) (Format-Lista $lc 15)
                }
            }
        } elseif ($r.TimedOut) {
            $c += New-Check $S 'sw.inicio' 'Programas de inicio (Autoruns)' 'NA' 'Autoruns tardó demasiado y se canceló.'
        }
    }
    if (-not $usoAutoruns) {
        $st = @(Get-CimSafe -ClassName 'Win32_StartupCommand')
        if ($st.Count -gt 0) {
            try { $st | Select-Object Name, Command, Location, User | Export-Csv -Path (Join-Path $logsDir 'inicio_wmi.csv') -NoTypeInformation -Encoding UTF8 } catch { }
            $lista = @($st | ForEach-Object { '{0} -> {1}' -f $_.Name, $_.Command })
            $c += New-Check $S 'sw.inicio' 'Programas de inicio' 'INFO' ("{0} programa(s) de inicio (Autoruns no disponible: lista básica de Windows)" -f $st.Count) (Format-Lista $lista 12)
        } else {
            $c += New-Check $S 'sw.inicio' 'Programas de inicio' 'NA' 'No se pudo consultar'
        }
    }
    return $c
}
