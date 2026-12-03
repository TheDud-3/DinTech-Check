# Etapa1c.ps1 - Reporte base, parte 3: rendimiento, red, energía, pruebas manuales y orquestador
# Compatible con Windows PowerShell 5.0 o superior. Guardar siempre como UTF-8 con BOM.

# =====================================================================================================
# 9. RENDIMIENTO EN REPOSO
# =====================================================================================================
function Test-Rendimiento {
    $S = 'Rendimiento en reposo'
    $c = @()

    Write-Host '      midiendo uso de CPU y disco durante 5 segundos...' -ForegroundColor DarkGray
    $cpu = @()
    $dsk = @()
    for ($i = 0; $i -lt 5; $i++) {
        $p = @(Get-CimSafe -ClassName 'Win32_PerfFormattedData_PerfOS_Processor' -Filter "Name='_Total'")
        if ($p.Count -gt 0) { $cpu += [double]$p[0].PercentProcessorTime }
        $d = @(Get-CimSafe -ClassName 'Win32_PerfFormattedData_PerfDisk_PhysicalDisk' -Filter "Name='_Total'")
        if ($d.Count -gt 0) { $dsk += [double]$d[0].PercentDiskTime }
        Start-Sleep -Seconds 1
    }
    if ($cpu.Count -gt 0) {
        $avg = [math]::Round((($cpu | Measure-Object -Average).Average), 1)
        $est = 'OK'
        if ($avg -gt 40) { $est = 'WARN' }
        $c += New-Check $S 'perf.cpu' 'Uso de CPU en reposo' $est ("Promedio {0}%. Si es alto, esperar unos minutos y repetir (Windows suele estar indexando o actualizando al arrancar)." -f $avg)
    } else {
        $c += New-Check $S 'perf.cpu' 'Uso de CPU en reposo' 'NA' 'No se pudo medir'
    }
    if ($dsk.Count -gt 0) {
        $avg = [math]::Round((($dsk | Measure-Object -Average).Average), 1)
        $est = 'OK'
        if ($avg -gt 60) { $est = 'WARN' }
        $c += New-Check $S 'perf.disco' 'Actividad del disco en reposo' $est ("Promedio {0}% de ocupación" -f $avg)
    } else {
        $c += New-Check $S 'perf.disco' 'Actividad del disco en reposo' 'NA' 'No se pudo medir'
    }

    $os = @(Get-CimSafe -ClassName 'Win32_OperatingSystem')
    if ($os.Count -gt 0 -and $os[0].TotalVisibleMemorySize) {
        $tot = [double]$os[0].TotalVisibleMemorySize
        $lib = [double]$os[0].FreePhysicalMemory
        $usoPct = [math]::Round((($tot - $lib) / $tot) * 100, 1)
        $est = 'OK'
        if ($usoPct -ge 85) { $est = 'WARN' }
        $c += New-Check $S 'perf.ram' 'Memoria RAM en uso' $est ("{0}% de {1} GB" -f $usoPct, [math]::Round($tot / 1MB, 1))
    }

    $top = @()
    try {
        $top = @(Get-Process -ErrorAction Stop | Sort-Object WorkingSet64 -Descending | Select-Object -First 6 | ForEach-Object { '{0}: {1} MB' -f $_.ProcessName, [math]::Round($_.WorkingSet64 / 1MB) })
    } catch { }
    if ($top.Count -gt 0) { $c += New-Check $S 'perf.procesos' 'Procesos que más memoria usan' 'INFO' 'Los 6 principales' $top }

    # Tiempo de arranque (si Windows lo registró)
    $ev = $null
    try { $ev = Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-Diagnostics-Performance/Operational'; Id = 100 } -MaxEvents 1 -ErrorAction Stop } catch { $ev = $null }
    if ($ev) {
        $bt = $null
        try {
            $xml = [xml]$ev.ToXml()
            $bt = ($xml.Event.EventData.Data | Where-Object { $_.Name -eq 'BootTime' }).'#text'
        } catch { }
        if ($bt) {
            $seg = [math]::Round(([double]$bt) / 1000, 0)
            $est = 'OK'
            if ($seg -gt 60) { $est = 'WARN' }
            $osb = @(Get-CimSafe -ClassName 'Win32_OperatingSystem')
            $viejo = $false
            if ($osb.Count -gt 0 -and $osb[0].LastBootUpTime -and $ev.TimeCreated -lt $osb[0].LastBootUpTime.AddDays(-1)) { $viejo = $true }
            if ($viejo) {
                $c += New-Check $S 'perf.arranque' 'Tiempo de arranque' 'NA' ("Windows no registró este arranque; el último dato es del {0} ({1} s), demasiado viejo para usarlo." -f $ev.TimeCreated.ToString('yyyy-MM-dd'), $seg)
            } else {
                $c += New-Check $S 'perf.arranque' 'Tiempo de arranque (último registrado)' $est ("{0} s (arranque del {1}). Depende del tipo de disco." -f $seg, $ev.TimeCreated.ToString('yyyy-MM-dd HH:mm'))
            }
        }
    } else {
        $c += New-Check $S 'perf.arranque' 'Tiempo de arranque' 'NA' 'Windows no registró el tiempo de arranque'
    }
    return $c
}

# =====================================================================================================
# 10. RED
# =====================================================================================================
function Test-Red {
    $S = 'Red'
    $c = @()
    $esNotebook = $false
    if ($script:Ctx.Env -and $script:Ctx.Env.Energia) { $esNotebook = [bool]$script:Ctx.Env.Energia.TieneBateria }

    $statusTxt = @{ 0 = 'desconectado'; 1 = 'conectando'; 2 = 'conectado'; 3 = 'desconectando'; 4 = 'hardware no presente'; 5 = 'hardware deshabilitado'; 6 = 'hardware con error'; 7 = 'medio desconectado'; 8 = 'autenticando'; 9 = 'autenticación exitosa'; 10 = 'autenticación fallida'; 11 = 'dirección inválida'; 12 = 'credenciales requeridas' }
    $ad = @(Get-CimSafe -ClassName 'Win32_NetworkAdapter' -Filter 'PhysicalAdapter=True')
    if ($ad.Count -gt 0) {
        $lineas = @()
        $conectados = 0
        $hayWifi = $false
        foreach ($a in $ad) {
            $st = 'sin dato'
            if ($a.NetConnectionStatus -ne $null) {
                $k = [int]$a.NetConnectionStatus
                if ($statusTxt.ContainsKey($k)) { $st = $statusTxt[$k] }
                if ($k -eq 2) { $conectados++ }
            }
            $lineas += ('{0}: {1}' -f $a.Name, $st)
            if ([string]$a.Name -match 'Wireless|Wi-?Fi|802\.11|WLAN') { $hayWifi = $true }
        }
        $c += New-Check $S 'red.adaptadores' 'Adaptadores de red' 'INFO' ("{0} adaptador(es) físico(s), {1} conectado(s)" -f $ad.Count, $conectados) $lineas
        if ($hayWifi) { $c += New-Check $S 'red.wifi' 'Wi-Fi' 'OK' 'Adaptador Wi-Fi detectado' }
        elseif ($esNotebook) { $c += New-Check $S 'red.wifi' 'Wi-Fi' 'WARN' 'Es una notebook y no se detecta adaptador Wi-Fi.' }
        else { $c += New-Check $S 'red.wifi' 'Wi-Fi' 'INFO' 'Sin adaptador Wi-Fi (normal en equipos de escritorio)' }
    } else {
        $c += New-Check $S 'red.adaptadores' 'Adaptadores de red' 'WARN' 'No se detectaron adaptadores de red físicos.'
    }

    $cfg = @(Get-CimSafe -ClassName 'Win32_NetworkAdapterConfiguration' -Filter 'IPEnabled=True')
    $gw = $null
    if ($cfg.Count -gt 0) {
        $lineas = @()
        foreach ($f in $cfg) {
            $ip = ''
            if ($f.IPAddress) { $ip = (@($f.IPAddress) -join ', ') }
            $g = ''
            if ($f.DefaultIPGateway) { $g = (@($f.DefaultIPGateway) -join ', '); if (-not $gw) { $gw = @($f.DefaultIPGateway)[0] } }
            $dns = ''
            if ($f.DNSServerSearchOrder) { $dns = (@($f.DNSServerSearchOrder) -join ', ') }
            $lineas += ('{0} | IP {1} | puerta de enlace {2} | DNS {3}' -f $f.Description, $ip, $g, $dns)
        }
        $c += New-Check $S 'red.ip' 'Configuración IP' 'INFO' ("{0} interfaz/interfaces con IP" -f $cfg.Count) $lineas
    }

    if ($gw) {
        $rtt = Test-Ping -Target $gw
        if ($rtt -ne $null) { $c += New-Check $S 'red.gateway' 'Ping a la puerta de enlace' 'OK' ("{0} responde en {1} ms" -f $gw, $rtt) }
        else { $c += New-Check $S 'red.gateway' 'Ping a la puerta de enlace' 'WARN' ("{0} no responde" -f $gw) }
    }
    $rtt = Test-Ping -Target '8.8.8.8'
    $dnsOk = $false
    try { $r = [System.Net.Dns]::GetHostAddresses('www.microsoft.com'); if ($r.Count -gt 0) { $dnsOk = $true } } catch { }
    $web = Test-Internet
    if ($rtt -ne $null) { $c += New-Check $S 'red.ping' 'Ping a internet (8.8.8.8)' 'OK' ("Responde en {0} ms" -f $rtt) } else { $c += New-Check $S 'red.ping' 'Ping a internet (8.8.8.8)' 'WARN' 'Sin respuesta (puede ser que no haya internet en el taller)' }
    if ($dnsOk) { $c += New-Check $S 'red.dns' 'Resolución de nombres (DNS)' 'OK' 'Resuelve nombres correctamente' } else { $c += New-Check $S 'red.dns' 'Resolución de nombres (DNS)' 'WARN' 'No resuelve nombres' }
    if ($web) { $c += New-Check $S 'red.web' 'Navegación web' 'OK' 'Hay salida a internet' } else { $c += New-Check $S 'red.web' 'Navegación web' 'WARN' 'Sin salida a internet' }

    $allAd = @(Get-CimSafe -ClassName 'Win32_NetworkAdapter' | Where-Object { [string]$_.Name -match 'TAP-|OpenVPN|WireGuard|NordLynx|Hamachi|ZeroTier|Tailscale' } | ForEach-Object { $_.Name })
    if ($allAd.Count -gt 0) { $c += New-Check $S 'red.vpn' 'Adaptadores de VPN' 'INFO' 'Hay adaptadores de VPN instalados: confirmar que son del cliente.' $allAd }
    return $c
}

# =====================================================================================================
# 11. ENERGÍA Y BATERÍA
# =====================================================================================================
function Get-BateriasDeXml {
    # Lee el informe de batería de Windows (powercfg /batteryreport /xml): capacidad de diseño, de carga completa y ciclos.
    param([string]$Path)
    $out = @()
    if (-not (Test-Path -LiteralPath $Path)) { return $out }
    try {
        $x = New-Object System.Xml.XmlDocument
        $x.Load($Path)
        foreach ($b in @($x.SelectNodes("//*[local-name()='Battery']"))) {
            $d = $b.SelectSingleNode("*[local-name()='DesignCapacity']")
            $f = $b.SelectSingleNode("*[local-name()='FullChargeCapacity']")
            $y = $b.SelectSingleNode("*[local-name()='CycleCount']")
            $id = $b.SelectSingleNode("*[local-name()='Id']")
            $dv = 0.0; $fv = 0.0; $cv = 0
            if ($d) { [void][double]::TryParse($d.InnerText, [ref]$dv) }
            if ($f) { [void][double]::TryParse($f.InnerText, [ref]$fv) }
            if ($y) { [void][int]::TryParse($y.InnerText, [ref]$cv) }
            $idt = ''; if ($id) { $idt = $id.InnerText }
            $out += New-Object psobject -Property @{ Id = $idt; Diseno = $dv; Carga = $fv; Ciclos = $cv }
        }
    } catch { }
    return $out
}

function Get-SaludBateria {
    # Devuelve @($check) con la salud de la batería. Primero WMI; si no informa la capacidad, el informe XML de powercfg.
    param([string]$S, [string]$Pc, [string]$LogsDir)
    $bat = @()
    $dsn = @(Get-CimSafe -ClassName 'BatteryStaticData' -Namespace 'root/wmi')
    $full = @(Get-CimSafe -ClassName 'BatteryFullChargedCapacity' -Namespace 'root/wmi')
    $fuente = ''
    if ($dsn.Count -gt 0 -and $full.Count -gt 0 -and [double]$dsn[0].DesignedCapacity -gt 0 -and [double]$full[0].FullChargedCapacity -gt 0) {
        $cyc = @(Get-CimSafe -ClassName 'BatteryCycleCount' -Namespace 'root/wmi')
        $cv = 0
        if ($cyc.Count -gt 0 -and $cyc[0].CycleCount) { $cv = [int]$cyc[0].CycleCount }
        $bat += New-Object psobject -Property @{ Id = ''; Diseno = [double]$dsn[0].DesignedCapacity; Carga = [double]$full[0].FullChargedCapacity; Ciclos = $cv }
        $fuente = 'WMI de Windows'
    } elseif (Test-Path -LiteralPath $Pc) {
        $xml = Join-Path $LogsDir 'bateria.xml'
        [void](Invoke-ToolCapture -Exe $Pc -Arguments ('/batteryreport /xml /output "' + $xml + '"') -OutFile (Join-Path $LogsDir 'powercfg_bateria_xml.txt') -TimeoutSec 60)
        $bat = @(Get-BateriasDeXml $xml | Where-Object { $_.Diseno -gt 0 -and $_.Carga -gt 0 })
        $fuente = 'informe de batería de Windows (powercfg)'
    }
    if ($bat.Count -eq 0) {
        return (New-Check $S 'en.salud' 'Salud de la batería' 'NA' 'Este equipo no informa la capacidad de la batería ni por WMI ni por el informe de Windows.')
    }
    $estado = 'OK'
    $peor = 101.0
    $extra = @()
    foreach ($b in $bat) {
        $pct = [math]::Round(($b.Carga / $b.Diseno) * 100, 1)
        if ($pct -lt $peor) { $peor = $pct }
        $linea = ('{0}% ({1} de {2} mWh)' -f $pct, [math]::Round($b.Carga), [math]::Round($b.Diseno))
        if ($b.Ciclos -gt 0) { $linea += (', {0} ciclos de carga' -f $b.Ciclos) }
        $extra += $linea
        if ($pct -lt 50) { $estado = 'FAIL' } elseif ($pct -lt 80 -and $estado -ne 'FAIL') { $estado = 'WARN' }
    }
    $extra += ('Fuente de los datos: ' + $fuente)
    $det = ('{0}% de la capacidad original. Informar al cliente.' -f $peor)
    if ($bat.Count -eq 1) { $det = ('{0}% de la capacidad original ({1} de {2} mWh). Informar al cliente.' -f $peor, [math]::Round($bat[0].Carga), [math]::Round($bat[0].Diseno)) }
    return (New-Check $S 'en.salud' 'Salud de la batería' $estado $det $extra)
}

function Test-Energia {
    $S = 'Energía y batería'
    $c = @()
    $logsDir = $script:Ctx.LogsDir
    $tiene = $false
    if ($script:Ctx.Env -and $script:Ctx.Env.Energia) { $tiene = [bool]$script:Ctx.Env.Energia.TieneBateria }
    $pc = Join-Path $env:SystemRoot 'System32\powercfg.exe'

    $plan = @(Get-CimSafe -ClassName 'Win32_PowerPlan' -Namespace 'root/cimv2/power' -Filter 'IsActive=True')
    if ($plan.Count -gt 0 -and $plan[0].ElementName) {
        $c += New-Check $S 'en.plan' 'Plan de energía activo' 'INFO' ([string]$plan[0].ElementName)
    } elseif (Test-Path -LiteralPath $pc) {
        $r = Invoke-ToolCapture -Exe $pc -Arguments '/getactivescheme' -OutFile (Join-Path $logsDir 'powercfg_plan.txt') -TimeoutSec 20
        if ($r.Text -match '\(([^)]+)\)') { $c += New-Check $S 'en.plan' 'Plan de energía activo' 'INFO' $matches[1] }
    }

    if (-not $tiene) {
        $c += New-Check $S 'en.bateria' 'Batería' 'INFO' 'Sin batería (equipo de escritorio o batería ausente)'
        return $c
    }

    $c += Get-SaludBateria $S $pc $logsDir

    if (Test-Path -LiteralPath $pc) {
        $out = Join-Path $logsDir 'bateria.html'
        $r = Invoke-ToolCapture -Exe $pc -Arguments ('/batteryreport /output "' + $out + '"') -OutFile (Join-Path $logsDir 'powercfg_bateria.txt') -TimeoutSec 60
        if (Test-Path -LiteralPath $out) { $c += New-Check $S 'en.informe' 'Informe de batería de Windows' 'INFO' 'Guardado en logs\bateria.html' }
    }
    return $c
}

# =====================================================================================================
# 12. PRUEBAS MANUALES (se tildan en el reporte; la Etapa 3 las va a guiar)
# =====================================================================================================
function Test-Manual {
    $S = 'Pruebas manuales'
    $items = @(
        'Datos del cliente restaurados y abren bien (muestra de documentos, fotos, videos)',
        'Programas del cliente abren, activados y con sus datos (Office, navegador, correo, otros)',
        'Impresoras y periféricos del cliente instalados y funcionando',
        'Teclado: todas las teclas responden y ninguna se repite sola',
        'Touchpad: gestos y botones',
        'Pantalla: sin píxeles muertos, manchas ni parpadeo',
        'Audio: parlantes, micrófono y auriculares',
        'Cámara y permisos (probar con una videollamada corta)',
        'Suspensión y reanudación: cerrar la tapa y volver',
        'Teclas Fn, brillo y volumen',
        'Prueba de uso real de 30 a 60 minutos (video, navegación, programas del cliente)'
    )
    $c = @()
    $n = 0
    foreach ($t in $items) {
        $n++
        $c += New-Check $S ("man.$n") $t 'MANUAL' ''
    }
    return $c
}

# =====================================================================================================
# ORQUESTADOR
# =====================================================================================================
function Write-CheckLine {
    param($Chk)
    $det = [string]$Chk.Detalle
    if ($det.Length -gt 110) { $det = $det.Substring(0, 107) + '...' }
    Write-Log $Chk.Estado ("{0}: {1}" -f $Chk.Nombre, $det)
}

function Invoke-Etapa1 {
    $modulos = @(
        @{ Nombre = 'Ficha técnica del equipo'; F = 'Test-Ficha' },
        @{ Nombre = 'Sistema';                  F = 'Test-Sistema' },
        @{ Nombre = 'Dispositivos y drivers';   F = 'Test-Dispositivos' },
        @{ Nombre = 'Windows Update';           F = 'Test-WindowsUpdate' },
        @{ Nombre = 'Integridad de Windows';    F = 'Test-Integridad' },
        @{ Nombre = 'Almacenamiento';           F = 'Test-Almacenamiento' },
        @{ Nombre = 'Eventos y estabilidad';    F = 'Test-Eventos' },
        @{ Nombre = 'Seguridad';                F = 'Test-Seguridad' },
        @{ Nombre = 'Software e inicio';        F = 'Test-Software' },
        @{ Nombre = 'Rendimiento en reposo';    F = 'Test-Rendimiento' },
        @{ Nombre = 'Red';                      F = 'Test-Red' },
        @{ Nombre = 'Energía y batería';        F = 'Test-Energia' },
        @{ Nombre = 'Pruebas manuales';         F = 'Test-Manual' }
    )
    $all = @()
    $i = 0
    foreach ($m in $modulos) {
        $i++
        Write-Host ''
        Write-Host ("[{0}/{1}] {2}" -f $i, $modulos.Count, $m.Nombre) -ForegroundColor Cyan
        $res = @()
        try {
            $res = @(& $m.F)
        } catch {
            $res = @(New-Check $m.Nombre ("error.$i") 'Módulo con error' 'NA' ('Este módulo falló y se omitió: ' + $_.Exception.Message))
        }
        foreach ($chk in $res) {
            if (-not $chk -or -not $chk.Estado) { continue }
            $all += $chk
            if ($chk.Estado -ne 'MANUAL') { Write-CheckLine $chk }
        }
    }
    return $all
}
