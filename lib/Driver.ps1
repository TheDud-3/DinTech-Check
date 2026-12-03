# Driver.ps1 - Driver PawnIO para leer la temperatura de CPU (instalar con permiso, quitar al terminar)
# Paso 4 (v1.0): estado completo, registro en logs\pawnio_ciclo.log, verificación tras reinicio y desinstalación por planes.
# El instalador oficial lo baja Preparar-Herramientas.bat a tools\common\PawnIO.
# Compatible con Windows PowerShell 5.0 o superior. Guardar siempre como UTF-8 con BOM.

function Get-DinTechConfig {
    # config.json (en la carpeta del programa):
    #   DriverSensores          "preguntar" (por defecto), "siempre" o "nunca"
    #   QuitarDriverAlTerminar  true (por defecto) o false
    $cfg = @{ DriverSensores = 'preguntar'; QuitarDriverAlTerminar = $true }
    try {
        $p = Join-Path $script:Ctx.Root 'config.json'
        if (Test-Path -LiteralPath $p) {
            $j = Get-Content -Path $p -Raw -Encoding UTF8 | ConvertFrom-Json
            $nombres = @($j.PSObject.Properties | ForEach-Object { $_.Name })
            if ($nombres -contains 'DriverSensores') { $cfg.DriverSensores = ([string]$j.DriverSensores).ToLower() }
            if ($nombres -contains 'QuitarDriverAlTerminar') { $cfg.QuitarDriverAlTerminar = [bool]$j.QuitarDriverAlTerminar }
        }
    } catch { }
    return $cfg
}

function Test-PawnioInstalado {
    $d = @(Get-CimSafe -ClassName 'Win32_SystemDriver' -Filter "Name LIKE 'PawnIO%'")
    return ($d.Count -gt 0)
}

function Test-PawnioSoportado {
    # PawnIO exige Windows de 64 bits, 10 versión 1809 (build 17763) o superior.
    if (-not [Environment]::Is64BitOperatingSystem) { return $false }
    $e = $script:Ctx.Env
    if ($e -and $e.Windows -and $e.Windows.Build -and [int]$e.Windows.Build -lt 17763) { return $false }
    return $true
}

function Get-PawnioServicio {
    # El servicio (driver) PawnIO tal como lo ve Windows, o $null si no existe.
    $d = @(Get-CimSafe -ClassName 'Win32_SystemDriver' -Filter "Name LIKE 'PawnIO%'")
    if ($d.Count -eq 0) { return $null }
    return $d[0]
}

function Test-PawnioCorriendo {
    $d = Get-PawnioServicio
    return ($d -and [string]$d.State -eq 'Running')
}

function Get-ErrorServicioTexto {
    # Errores de Windows más comunes al arrancar un driver (sc start).
    param($Code)
    switch ([int]$Code) {
        0    { return 'sin error' }
        5    { return 'acceso denegado (falta ejecutar como administrador)' }
        2    { return 'falta el archivo del driver (instalación incompleta)' }
        3    { return 'falta el archivo del driver (instalación incompleta)' }
        193  { return 'el archivo del driver está dañado' }
        577  { return 'Windows no pudo verificar la firma digital del driver (integridad de código)' }
        1053 { return 'el driver no respondió a tiempo' }
        1056 { return 'ya estaba en ejecución' }
        1058 { return 'el servicio está deshabilitado' }
        1060 { return 'el servicio no existe' }
        1072 { return 'el servicio está marcado para borrarse: hace falta reiniciar la PC' }
        1275 { return 'Windows bloqueó la carga del driver (lista de drivers vulnerables o Integridad de memoria)' }
        default { return ('error de Windows {0}' -f $Code) }
    }
}

function Start-PawnioServicio {
    # Intenta arrancar el driver si está detenido. Devuelve @{ Codigo; Texto }.
    $d = Get-PawnioServicio
    $r = @{ Codigo = $null; Texto = 'el driver no está instalado' }
    if (-not $d) { return $r }
    if ([string]$d.State -eq 'Running') { $r.Codigo = 0; $r.Texto = 'ya estaba en ejecución'; return $r }
    $sc = Join-Path $env:SystemRoot 'System32\sc.exe'
    $o = Invoke-ToolCapture -Exe $sc -Arguments ('start ' + [string]$d.Name) -OutFile (Join-Path $script:Ctx.LogsDir 'pawnio_arranque.txt') -TimeoutSec 60
    Start-Sleep -Milliseconds 800
    if ($o.Ran) { $r.Codigo = [int]$o.ExitCode; $r.Texto = Get-ErrorServicioTexto $o.ExitCode; if ($r.Codigo -eq 0) { $r.Texto = 'arrancó bien' } } else { $r.Texto = 'sc.exe no respondió' }
    return $r
}

function Get-PawnioDiagnostico {
    # Escribe logs\pawnio_diagnostico.txt y devuelve @{ Instalado; Corriendo; Causa; Lineas }.
    # Sirve para saber POR QUÉ el driver no entrega datos o no se puede desinstalar.
    param([bool]$IntentarArrancar = $true)
    $L = New-Object System.Collections.ArrayList
    $res = @{ Instalado = $false; Corriendo = $false; Causa = ''; Lineas = $L }
    [void]$L.Add(('Diagnóstico de PawnIO - {0}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm')))
    $build = ''
    try { $cv = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop; $build = ('{0}.{1}' -f $cv.CurrentBuild, $cv.UBR) } catch { }
    [void]$L.Add(('Windows: build {0}, 64 bits: {1}' -f $build, [Environment]::Is64BitOperatingSystem))

    # 1. El servicio
    $d = Get-PawnioServicio
    if (-not $d) {
        [void]$L.Add('Servicio PawnIO: NO existe (el driver no está instalado).')
        $res.Causa = 'El driver PawnIO no está instalado.'
        Write-DiagnosticoArchivo $L
        return $res
    }
    $res.Instalado = $true
    [void]$L.Add(('Servicio: {0} | Estado: {1} | Inicio: {2} | Estado general: {3}' -f $d.Name, $d.State, $d.StartMode, $d.Status))
    [void]$L.Add(('Ruta del driver: {0}' -f $d.PathName))
    $ruta = [string]$d.PathName
    $ruta = $ruta -replace '^\\\?\?\\', '' -replace '^"', '' -replace '"$', ''
    if ($ruta -match '^\\SystemRoot\\') { $ruta = $ruta -replace '^\\SystemRoot', $env:SystemRoot }
    elseif ($ruta -and $ruta -notmatch '^[A-Za-z]:') { $ruta = Join-Path $env:SystemRoot $ruta }
    $firmaMala = $false
    if ($ruta -and (Test-Path -LiteralPath $ruta)) {
        $fi = Get-Item -LiteralPath $ruta
        [void]$L.Add(('Archivo del driver: existe, {0} bytes, {1}' -f $fi.Length, $fi.LastWriteTime.ToString('yyyy-MM-dd')))
        try {
            $sig = Get-AuthenticodeSignature -FilePath $ruta
            $quien = ''
            if ($sig.SignerCertificate) { $quien = $sig.SignerCertificate.Subject }
            [void]$L.Add(('Firma digital: {0} {1}' -f $sig.Status, $quien))
            if ([string]$sig.Status -ne 'Valid') { $firmaMala = $true }
        } catch { [void]$L.Add('Firma digital: no se pudo leer') }
    } else {
        [void]$L.Add('Archivo del driver: NO existe en la ruta indicada (instalación incompleta).')
    }

    # 2. Instalación de PawnIO (registro, carpeta, versiones)
    foreach ($k in @('HKLM:\SOFTWARE\PawnIO', 'HKLM:\SOFTWARE\WOW6432Node\PawnIO')) {
        if (Test-Path -LiteralPath $k) {
            $p = Get-ItemProperty -Path $k -ErrorAction SilentlyContinue
            foreach ($n in @($p.PSObject.Properties | Where-Object { $_.Name -notmatch '^PS' })) { [void]$L.Add(('{0}: {1} = {2}' -f $k, $n.Name, $n.Value)) }
        }
    }
    foreach ($k in @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall')) {
        foreach ($i in @(Get-ChildItem -Path $k -ErrorAction SilentlyContinue)) {
            $p = Get-ItemProperty -Path $i.PSPath -ErrorAction SilentlyContinue
            if ($p -and [string]$p.DisplayName -match 'PawnIO') {
                [void]$L.Add(('Desinstalador registrado: {0} {1} | {2}' -f $p.DisplayName, $p.DisplayVersion, $p.UninstallString))
            }
        }
    }
    $dirPawn = Join-Path $env:ProgramFiles 'PawnIO'
    if (Test-Path -LiteralPath $dirPawn) {
        $arch = @(Get-ChildItem -Path $dirPawn -ErrorAction SilentlyContinue | ForEach-Object { '{0} ({1})' -f $_.Name, $_.Length })
        [void]$L.Add(('Carpeta {0}: {1}' -f $dirPawn, ($arch -join ', ')))
        $lib = Join-Path $dirPawn 'PawnIOLib.dll'
        if (Test-Path -LiteralPath $lib) { [void]$L.Add(('Versión de PawnIOLib.dll: {0}' -f (Get-Item -LiteralPath $lib).VersionInfo.FileVersion)) }
        else { [void]$L.Add('PawnIOLib.dll: NO está (LibreHardwareMonitor no puede hablar con el driver).') }
    } else {
        [void]$L.Add(('Carpeta {0}: NO existe.' -f $dirPawn))
    }

    # 3. ¿Qué dice LibreHardwareMonitor del driver? (si ya está cargada la librería)
    try {
        foreach ($as in [AppDomain]::CurrentDomain.GetAssemblies()) {
            if ($as.GetName().Name -ne 'LibreHardwareMonitorLib') { continue }
            [void]$L.Add(('LibreHardwareMonitorLib: versión {0}' -f $as.GetName().Version))
            foreach ($t in @($as.GetTypes() | Where-Object { $_.Name -eq 'PawnIo' })) {
                $bf = [System.Reflection.BindingFlags]'Static,Public,NonPublic'
                foreach ($pn in @('IsInstalled', 'Version')) {
                    $pi = $t.GetProperty($pn, $bf)
                    if ($pi) { try { [void]$L.Add(('LibreHardwareMonitor ve PawnIO: {0} = {1}' -f $pn, $pi.GetValue($null, $null))) } catch { [void]$L.Add(('LibreHardwareMonitor ve PawnIO: {0} dio error' -f $pn)) } }
                }
            }
        }
    } catch { }

    # 4. Seguridad de Windows que puede bloquear drivers
    try {
        $hv = Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity' -ErrorAction Stop
        [void]$L.Add(('Integridad de memoria (HVCI) activada: {0}' -f $hv.Enabled))
    } catch { [void]$L.Add('Integridad de memoria (HVCI): sin dato') }
    try {
        $bl = Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Config' -ErrorAction Stop
        [void]$L.Add(('Lista de drivers vulnerables (VulnerableDriverBlocklistEnable): {0}' -f $bl.VulnerableDriverBlocklistEnable))
    } catch { [void]$L.Add('Lista de drivers vulnerables: sin dato') }
    try { [void]$L.Add(('Arranque seguro (Secure Boot): {0}' -f (Confirm-SecureBootUEFI -ErrorAction Stop))) } catch { [void]$L.Add('Arranque seguro (Secure Boot): sin dato') }

    # 5. Eventos de Windows que mencionan a PawnIO (últimos 14 días)
    $desde = (Get-Date).AddDays(-14)
    foreach ($lg in @(@('Microsoft-Windows-CodeIntegrity/Operational', 'Integridad de código'), @('System', 'Sistema'))) {
        $rd = Get-EventsRead @{ LogName = $lg[0]; StartTime = $desde; Level = 1, 2, 3 }
        if (-not $rd.Ok) { [void]$L.Add(('Eventos de {0}: no se pudo leer el registro' -f $lg[1])); continue }
        $hit = @($rd.Events | Where-Object { ([string]$_.Message) -match 'PawnIO' } | Select-Object -First 6)
        if ($hit.Count -eq 0) { [void]$L.Add(('Eventos de {0} que nombran a PawnIO: ninguno' -f $lg[1])) }
        foreach ($e in $hit) {
            $m = ([string]$e.Message) -replace '\s+', ' '
            if ($m.Length -gt 220) { $m = $m.Substring(0, 220) + '...' }
            [void]$L.Add(('Evento {0} | {1} id {2}: {3}' -f $e.TimeCreated.ToString('yyyy-MM-dd HH:mm'), $e.ProviderName, $e.Id, $m))
        }
    }

    # 6. Otros programas que pueden tener el driver abierto
    $otros = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -match 'LibreHardwareMonitor|OpenHardwareMonitor|HWiNFO|FanControl|AIDA64|CoreTemp|Afterburner|RTSS|HWMonitor|SpeedFan|Ryzen' } | ForEach-Object { $_.ProcessName })
    if ($otros.Count -gt 0) { [void]$L.Add(('Programas de sensores abiertos: {0}' -f (($otros | Select-Object -Unique) -join ', '))) }
    else { [void]$L.Add('Programas de sensores abiertos: ninguno') }

    # 7. ¿Arranca el driver?
    $arr = $null
    if ([string]$d.State -eq 'Running') {
        $res.Corriendo = $true
        [void]$L.Add('Prueba de arranque: el driver YA está en ejecución.')
    } elseif ($IntentarArrancar) {
        $arr = Start-PawnioServicio
        [void]$L.Add(('Prueba de arranque (sc start): código {0} = {1}' -f $arr.Codigo, $arr.Texto))
        if ($arr.Codigo -eq 0 -or $arr.Codigo -eq 1056) { $res.Corriendo = $true }
    } else {
        [void]$L.Add('Prueba de arranque: no se intentó.')
    }

    # 8. Conclusión
    if ($res.Corriendo) {
        $res.Causa = 'El driver está instalado y en ejecución, pero LibreHardwareMonitor no obtiene datos de la CPU: se sospecha una versión de PawnIO incompatible con la librería o un módulo de CPU que no cargó (ver versiones en el diagnóstico).'
    } elseif ($arr -and $arr.Codigo -ne $null -and $arr.Codigo -ne 0) {
        $res.Causa = 'El driver está instalado pero NO arranca: ' + $arr.Texto + '.'
    } elseif ($firmaMala) {
        $res.Causa = 'El driver está instalado pero su firma digital no es válida.'
    } elseif ([string]$d.StartMode -eq 'Disabled') {
        $res.Causa = 'El driver está instalado pero deshabilitado.'
    } else {
        $res.Causa = ('El driver está instalado pero detenido (estado: {0}).' -f $d.State)
    }
    [void]$L.Add('')
    [void]$L.Add('CONCLUSIÓN: ' + $res.Causa)
    Write-DiagnosticoArchivo $L
    return $res
}

function Write-DiagnosticoArchivo {
    param($Lineas)
    try {
        if ($script:Ctx.LogsDir) { Set-Content -Path (Join-Path $script:Ctx.LogsDir 'pawnio_diagnostico.txt') -Value @($Lineas) -Encoding UTF8 }
    } catch { }
}

function Get-PawnioMarca {
    return (Join-Path (Join-Path $script:Ctx.Root 'Reportes') 'pawnio_instalado_por_dintech.txt')
}

function Get-PawnioEstadoArchivo {
    return (Join-Path (Join-Path $script:Ctx.Root 'Reportes') 'pawnio_estado.json')
}

# =====================================================================================================
# CICLO DE VIDA (Paso 4): estado, registro, instalación, verificación tras reinicio y desinstalación
# =====================================================================================================
function Write-PawnioLog {
    # Todo lo que se hace con el driver queda en logs\pawnio_ciclo.log y en principal.log.
    param([string]$Texto, [switch]$Consola)
    try {
        if ($script:Ctx.LogsDir) {
            Add-Content -Path (Join-Path $script:Ctx.LogsDir 'pawnio_ciclo.log') -Value ('{0} {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Texto) -Encoding UTF8
        }
    } catch { }
    if ($script:LogFile) {
        try { Add-Content -Path $script:LogFile -Value ('{0} [PawnIO] {1}' -f (Get-Date -Format 'HH:mm:ss'), $Texto) -Encoding UTF8 } catch { }
    }
    if ($Consola) { Write-Host ('      ' + $Texto) -ForegroundColor DarkGray }
}

function Resolve-RutaDriver {
    param([string]$PathName)
    $ruta = $PathName -replace '^\\\?\?\\', '' -replace '^"', '' -replace '"$', ''
    if ($ruta -match '^\\SystemRoot\\') { $ruta = $ruta -replace '^\\SystemRoot', $env:SystemRoot }
    elseif ($ruta -and $ruta -notmatch '^[A-Za-z]:') { $ruta = Join-Path $env:SystemRoot $ruta }
    return $ruta
}

function Get-PawnioProgramas {
    # Entradas de PawnIO en «Programas y características» (con su desinstalador registrado).
    $r = @()
    foreach ($k in @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall')) {
        foreach ($i in @(Get-ChildItem -Path $k -ErrorAction SilentlyContinue)) {
            $p = Get-ItemProperty -Path $i.PSPath -ErrorAction SilentlyContinue
            if ($p -and [string]$p.DisplayName -match 'PawnIO') {
                $r += New-Object psobject -Property @{
                    Nombre = [string]$p.DisplayName; Version = [string]$p.DisplayVersion
                    Desinstalador = [string]$p.UninstallString; Silencioso = [string]$p.QuietUninstallString
                }
            }
        }
    }
    return @($r)
}

function Get-PawnioEstado {
    # Foto del estado: servicio, archivo del driver, entradas en Programas y características, carpeta.
    # Presente = hay servicio o entrada registrada (la carpeta sola no cuenta: es un resto inofensivo).
    $e = [ordered]@{ Servicio = $false; Nombre = ''; Estado = ''; Inicio = ''; Ruta = ''; ArchivoDriver = $false; Programas = @(); Carpeta = $false; Presente = $false }
    $d = Get-PawnioServicio
    if ($d) {
        $e.Servicio = $true
        $e.Nombre = [string]$d.Name
        $e.Estado = [string]$d.State
        $e.Inicio = [string]$d.StartMode
        $e.Ruta = Resolve-RutaDriver ([string]$d.PathName)
        if ($e.Ruta) { $e.ArchivoDriver = (Test-Path -LiteralPath $e.Ruta) }
    }
    $e.Programas = @(Get-PawnioProgramas)
    $e.Carpeta = (Test-Path -LiteralPath (Join-Path $env:ProgramFiles 'PawnIO'))
    $e.Presente = ($e.Servicio -or $e.Programas.Count -gt 0)
    return $e
}

function Get-PawnioEstadoTexto {
    param($E)
    $s = 'servicio: no existe'
    if ($E.Servicio) { $s = ('servicio: {0} ({1})' -f $E.Estado, $E.Inicio) }
    $a = 'archivo del driver: no'
    if ($E.ArchivoDriver) { $a = 'archivo del driver: sí' }
    $p = 'Programas y características: sin entrada'
    if ($E.Programas.Count -gt 0) { $p = 'Programas y características: ' + ((@($E.Programas) | ForEach-Object { ('{0} {1}' -f $_.Nombre, $_.Version).Trim() }) -join ' / ') }
    $c = 'carpeta: no'
    if ($E.Carpeta) { $c = 'carpeta: sí' }
    return ('{0} | {1} | {2} | {3}' -f $s, $a, $p, $c)
}

function Get-UltimoArranque {
    $o = @(Get-CimSafe -ClassName 'Win32_OperatingSystem')
    if ($o.Count -gt 0 -and $o[0].LastBootUpTime) { return [datetime]$o[0].LastBootUpTime }
    return $null
}

function Read-PawnioMarcaEstado {
    $o = Read-JsonArchivo (Get-PawnioEstadoArchivo)
    if ($o) { return (ConvertTo-Dic $o) }
    return [ordered]@{}
}

function Set-PawnioMarca {
    # Deja constancia de que DinTech-Check instaló el driver (para quitarlo después, aunque haya que reiniciar).
    param([bool]$PendienteReinicio = $false)
    try {
        $dir = Split-Path -Path (Get-PawnioMarca) -Parent
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        Set-Content -Path (Get-PawnioMarca) -Value ("Instalado por DinTech-Check el {0} en {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm'), $env:COMPUTERNAME) -Encoding UTF8
        $o = [ordered]@{ instaladoPorDinTech = $true; fecha = (Get-Date -Format 'yyyy-MM-dd HH:mm'); equipo = $env:COMPUTERNAME; pendienteReinicio = $PendienteReinicio }
        [void](Write-JsonArchivo -Objeto $o -Ruta (Get-PawnioEstadoArchivo))
    } catch { }
}

function Clear-PawnioMarca {
    try { Remove-Item -Path (Get-PawnioMarca), (Get-PawnioEstadoArchivo) -Force -ErrorAction SilentlyContinue } catch { }
}

function Test-PawnioLectura {
    # Abre los sensores un instante y comprueba si hay temperatura de CPU válida. Devuelve @{ Ok; Temp; Texto }.
    $r = @{ Ok = $false; Temp = $null; Texto = '' }
    if ((Test-PawnioInstalado) -and -not (Test-PawnioCorriendo)) {
        $a = Start-PawnioServicio
        Write-PawnioLog ('Arranque previo a la lectura: {0}' -f $a.Texto)
    }
    $s = $null
    try {
        $s = Start-SensoresLhm
        if ($s -and $s.CpuTemp) {
            $t = Read-Sensores $s
            $r.Ok = $true
            $r.Temp = $t.CpuTemp
            $r.Texto = ('lee {0} °C en la CPU' -f [math]::Round([double]$t.CpuTemp))
        } elseif ($s) {
            $r.Texto = [string]$s.Motivo
        }
    } catch {
        $r.Texto = 'error al abrir los sensores: ' + $_.Exception.Message
    } finally {
        if ($s) { Stop-Sensores $s }
    }
    return $r
}

function Confirm-PawnioTrasReinicio {
    # Después de reiniciar: arranca el servicio si hace falta y verifica que la temperatura de CPU se lea.
    Write-Host ''
    Write-Host 'Verificando que PawnIO lea la temperatura de la CPU...' -ForegroundColor Cyan
    $v = Test-PawnioLectura
    $lineas = @(('Verificación al abrir el programa - {0}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm')))
    if ($v.Ok) {
        $lineas += ('RESULTADO: correcto, {0}.' -f $v.Texto)
        Write-Host ('PawnIO verificado: {0}.' -f $v.Texto) -ForegroundColor Green
        Write-PawnioLog ('Verificación al abrir: correcta ({0})' -f $v.Texto)
    } else {
        $dg = Get-PawnioDiagnostico -IntentarArrancar $true
        $lineas += 'RESULTADO: NO se lee la temperatura de CPU.'
        $lineas += ('Motivo de los sensores: {0}' -f $v.Texto)
        $lineas += ('Diagnóstico: {0}' -f $dg.Causa)
        Write-Host 'PawnIO está instalado pero NO entrega la temperatura de la CPU.' -ForegroundColor Yellow
        Write-Host ('      {0}' -f $dg.Causa) -ForegroundColor Yellow
        Write-Host '      Detalle en logs\pawnio_diagnostico.txt y logs\sensores_detectados.txt. Sin ese dato la prueba usa la temperatura ACPI (aproximada).' -ForegroundColor Yellow
        Write-PawnioLog ('Verificación al abrir: FALLÓ. {0}' -f $dg.Causa)
    }
    try { if ($script:Ctx.LogsDir) { Set-Content -Path (Join-Path $script:Ctx.LogsDir 'pawnio_verificacion.txt') -Value $lineas -Encoding UTF8 } } catch { }
}

function Initialize-Pawnio {
    # Devuelve: ya | instalado | nosoportado | sinsetup | rechazado | reiniciar | fallo
    $script:Ctx.PawnioPropio = $false
    $est = Get-PawnioEstado
    Write-PawnioLog ('Estado inicial: ' + (Get-PawnioEstadoTexto $est))
    if ($est.Servicio) {
        if ($est.Estado -ne 'Running') {
            $a = Start-PawnioServicio
            Write-PawnioLog ('El servicio estaba detenido; sc start -> {0}' -f $a.Texto)
        }
        return 'ya'
    }
    if ($est.Programas.Count -gt 0) { Write-PawnioLog 'PawnIO figura en Programas y características pero el servicio no existe: instalación incompleta.' }
    if (-not (Test-PawnioSoportado)) { return 'nosoportado' }
    $setup = Get-Herramienta 'PawnIO'
    if (-not $setup) { return 'sinsetup' }
    $cfg = Get-DinTechConfig
    if ($cfg.DriverSensores -eq 'nunca') { return 'rechazado' }
    if ($cfg.DriverSensores -ne 'siempre') {
        Write-Host ''
        Write-Host 'Para leer la temperatura de la CPU hace falta el driver PawnIO (firmado, de su autor).' -ForegroundColor Yellow
        if ($cfg.QuitarDriverAlTerminar) { Write-Host 'Se instala ahora y se desinstala al terminar las pruebas.' -ForegroundColor Yellow }
        else { Write-Host 'Quedará instalado en esta PC (config.json).' -ForegroundColor Yellow }
        if (-not (Read-SiNo 'Instalar el driver PawnIO?' $false)) { Write-PawnioLog 'Instalación rechazada por el usuario.'; return 'rechazado' }
    }
    Write-Host '      instalando el driver PawnIO...' -ForegroundColor DarkGray
    $r = Invoke-ToolCapture -Exe $setup -Arguments '-install -silent' -OutFile (Join-Path $script:Ctx.LogsDir 'pawnio_instalacion.txt') -TimeoutSec 240
    Write-PawnioLog ('Instalación (-install -silent): código de salida {0}' -f $r.ExitCode)
    Start-Sleep -Seconds 2
    if ($r.ExitCode -eq 3010) {
        Set-PawnioMarca -PendienteReinicio $true
        Write-PawnioLog 'El instalador pide reiniciar; se deja constancia para verificar la lectura al volver.'
        return 'reiniciar'
    }
    $est2 = Get-PawnioEstado
    Write-PawnioLog ('Estado tras instalar: ' + (Get-PawnioEstadoTexto $est2))
    if ($est2.Servicio) {
        $script:Ctx.PawnioPropio = $true
        Set-PawnioMarca -PendienteReinicio $false
        if ($est2.Estado -ne 'Running') {
            $a = Start-PawnioServicio
            Write-PawnioLog ('Servicio detenido tras instalar; sc start -> {0}' -f $a.Texto)
        }
        return 'instalado'
    }
    return 'fallo'
}

function Test-PawnioHuerfano {
    # Resto típico del desinstalador: ya no hay programa registrado, pero el servicio quedó (detenido).
    param($E)
    return ($E.Servicio -and $E.Estado -ne 'Running' -and $E.Programas.Count -eq 0)
}

function Wait-PawnioLimpio {
    param([int]$Segundos = 15)
    $seguidos = 0
    for ($i = 0; $i -lt $Segundos; $i++) {
        $e = Get-PawnioEstado
        if (-not $e.Presente) { return $true }
        # si el único resto es el servicio huérfano durante 3 lecturas seguidas, no tiene sentido seguir esperando
        if (Test-PawnioHuerfano $e) { $seguidos++ } else { $seguidos = 0 }
        if ($seguidos -ge 3) { return $false }
        Start-Sleep -Seconds 1
    }
    $e = Get-PawnioEstado
    return (-not $e.Presente)
}

function Split-ComandoDesinstalar {
    # Separa un UninstallString del registro en programa y argumentos, y le agrega el modo silencioso.
    param([string]$Cmd)
    $c = ([string]$Cmd).Trim()
    $exe = ''
    $resto = ''
    if ($c -match '^"([^"]+)"\s*(.*)$') { $exe = $Matches[1]; $resto = $Matches[2] }
    elseif ($c -match '^(\S+?\.exe)\s*(.*)$') { $exe = $Matches[1]; $resto = $Matches[2] }
    if ($exe -match '(?i)msiexec') {
        $resto = $resto -replace '(?i)/I', '/X'
        if ($resto -notmatch '(?i)/q') { $resto = ($resto + ' /qn').Trim() }
        if ($resto -notmatch '(?i)/norestart') { $resto = ($resto + ' /norestart').Trim() }
    } elseif ($exe) {
        if ($resto -notmatch '(?i)uninstall') { $resto = ('-uninstall ' + $resto).Trim() }
        if ($resto -notmatch '(?i)-silent|/S\b|/quiet|/qn') { $resto = ($resto + ' -silent').Trim() }
    }
    return @{ Exe = $exe; Argumentos = $resto }
}

function Invoke-PawnioDesinstalador {
    # Corre un desinstalador, lo registra y devuelve el código de salida ($null si no corrió).
    param([string]$Exe, [string]$Argumentos, [string]$Etiqueta)
    $log = Join-Path $script:Ctx.LogsDir 'pawnio_desinstalacion.txt'
    $o = Invoke-ToolCapture -Exe $Exe -Arguments $Argumentos -OutFile ($log + '.' + $Etiqueta + '.txt') -TimeoutSec 240
    $cod = $null
    if ($o.Ran) { $cod = [int]$o.ExitCode }
    $corte = ''
    if ($o.TimedOut) { $corte = ' (se cortó por tiempo)' }
    $txt = ('{0}: "{1}" {2} -> código de salida {3}{4}' -f $Etiqueta, $Exe, $Argumentos, $cod, $corte)
    Write-PawnioLog $txt
    try { Add-Content -Path $log -Value $txt -Encoding UTF8 } catch { }
    Start-Sleep -Seconds 2
    return $cod
}

function Invoke-PawnioDesinstaladorRegistrado {
    # Plan B: el UninstallString que quedó registrado en Programas y características.
    param([string]$Etiqueta = 'planB')
    $e = Get-PawnioEstado
    foreach ($p in @($e.Programas)) {
        $cmd = [string]$p.Silencioso
        if (-not $cmd) { $cmd = [string]$p.Desinstalador }
        $sp = Split-ComandoDesinstalar $cmd
        if ($sp.Exe -and (Test-Path -LiteralPath $sp.Exe)) {
            [void](Invoke-PawnioDesinstalador -Exe $sp.Exe -Argumentos $sp.Argumentos -Etiqueta $Etiqueta)
            if (Wait-PawnioLimpio 15) { return $true }
        } else {
            Write-PawnioLog ('{0}: el desinstalador registrado no existe o no se entiende: {1}' -f $Etiqueta, $cmd)
        }
    }
    return $false
}

function Remove-PawnioServicioManual {
    # Último recurso: detener y borrar el servicio a mano. Devuelve el código de sc delete.
    $d = Get-PawnioServicio
    if (-not $d) { return 0 }
    $log = Join-Path $script:Ctx.LogsDir 'pawnio_desinstalacion.txt'
    $sc = Join-Path $env:SystemRoot 'System32\sc.exe'
    $o1 = Invoke-ToolCapture -Exe $sc -Arguments ('stop ' + [string]$d.Name) -OutFile ($log + '.stop.txt') -TimeoutSec 60
    $t1 = ('planD: sc stop -> código {0} ({1})' -f $o1.ExitCode, (Get-ErrorServicioTexto $o1.ExitCode))
    Write-PawnioLog $t1
    for ($i = 0; $i -lt 10; $i++) { if (-not (Test-PawnioCorriendo)) { break }; Start-Sleep -Seconds 1 }
    $o2 = Invoke-ToolCapture -Exe $sc -Arguments ('delete ' + [string]$d.Name) -OutFile ($log + '.delete.txt') -TimeoutSec 60
    $t2 = ('planD: sc delete -> código {0} ({1})' -f $o2.ExitCode, (Get-ErrorServicioTexto $o2.ExitCode))
    Write-PawnioLog $t2
    try { Add-Content -Path $log -Value @($t1, $t2) -Encoding UTF8 } catch { }
    Start-Sleep -Seconds 2
    return [int]$o2.ExitCode
}

function Remove-PawnioPropio {
    # Desinstala el driver SOLO si lo instaló este programa y la configuración lo pide. Cada plan se verifica
    # (servicio + Programas y características) antes de pasar al siguiente:
    #   A  instalador oficial (-uninstall -silent)
    #   B  desinstalador registrado en Programas y características (UninstallString)
    #   C  con permiso: reinstalar el driver oficial y desinstalarlo como programa de Windows
    #   D  con permiso, último recurso: detener y borrar el servicio
    if (-not $script:Ctx.PawnioPropio) { return }
    $cfg = Get-DinTechConfig
    if (-not $cfg.QuitarDriverAlTerminar) {
        Write-Host '      El driver PawnIO se deja instalado (config.json).' -ForegroundColor DarkGray
        return
    }
    $setup = Get-Herramienta 'PawnIO'
    Write-Host '      desinstalando el driver PawnIO...' -ForegroundColor DarkGray
    Write-PawnioLog ('Antes de desinstalar: ' + (Get-PawnioEstadoTexto (Get-PawnioEstado)))
    # Soltar lo que este mismo programa tenga abierto del driver (LibreHardwareMonitor): si no, Windows no puede quitarlo
    try {
        $sens = $null
        if ($script:Ctx.Estres) { $sens = $script:Ctx.Estres.Sensores }
        if ($sens -and $sens.Computer) {
            try { $sens.Computer.Close() } catch { }
            $sens.Computer = $null
        }
    } catch { }
    [GC]::Collect(); [GC]::WaitForPendingFinalizers(); [GC]::Collect()
    Start-Sleep -Milliseconds 800

    $limpio = $false
    $reiniciar = $false
    $interactivo = (-not $script:Ctx.Auto)

    # Plan A
    if ($setup) {
        [void](Invoke-PawnioDesinstalador -Exe $setup -Argumentos '-uninstall -silent' -Etiqueta 'planA')
        $limpio = Wait-PawnioLimpio 15
    } else {
        Write-PawnioLog 'Plan A omitido: no está el instalador oficial en tools\common\PawnIO.'
    }
    # Plan B
    if (-not $limpio) { $limpio = Invoke-PawnioDesinstaladorRegistrado -Etiqueta 'planB' }
    $e = Get-PawnioEstado
    $huerfano = Test-PawnioHuerfano $e
    if ($huerfano) { Write-PawnioLog 'El desinstalador quitó el programa pero dejó el servicio detenido (huérfano): se salta el plan C y se ofrece borrarlo.' }
    # Plan C (no sirve con un servicio huérfano: reinstalar no lo quita)
    if (-not $limpio -and $setup -and $interactivo -and -not $huerfano) {
        Write-Host '      El desinstalador no pudo quitar PawnIO.' -ForegroundColor Yellow
        if (Read-SiNo 'Reinstalar el driver oficial y desinstalarlo como programa de Windows (suele resolverlo)?' $false) {
            [void](Invoke-PawnioDesinstalador -Exe $setup -Argumentos '-install -silent' -Etiqueta 'planC-reinstalar')
            $limpio = Invoke-PawnioDesinstaladorRegistrado -Etiqueta 'planC-desinstalar'
            if (-not $limpio) {
                [void](Invoke-PawnioDesinstalador -Exe $setup -Argumentos '-uninstall -silent' -Etiqueta 'planC-oficial')
                $limpio = Wait-PawnioLimpio 15
            }
        } else {
            Write-PawnioLog 'Plan C rechazado por el usuario.'
        }
    }
    # Plan D
    $e = Get-PawnioEstado
    if (-not $limpio -and $e.Servicio -and $interactivo) {
        $preg = 'Último recurso: detener y borrar el servicio PawnIO a mano?'
        $porDef = $false
        if ($huerfano) { $preg = 'Quedó el servicio PawnIO sin programa instalado (resto del desinstalador). Borrarlo ahora?'; $porDef = $true }
        if (Read-SiNo $preg $porDef) {
            $codigo = Remove-PawnioServicioManual
            if ($codigo -eq 1072) { $reiniciar = $true }
            Start-Sleep -Seconds 1
        } else {
            Write-PawnioLog 'Plan D rechazado por el usuario.'
        }
    } elseif (-not $limpio -and $e.Servicio -and -not $interactivo) {
        Write-PawnioLog 'Planes C y D omitidos: la corrida es automática y requieren permiso.'
    }

    # Verificación final
    $e = Get-PawnioEstado
    $txt = ('Resultado: ' + (Get-PawnioEstadoTexto $e))
    Write-PawnioLog $txt
    try { Add-Content -Path (Join-Path $script:Ctx.LogsDir 'pawnio_desinstalacion.txt') -Value $txt -Encoding UTF8 } catch { }
    if (-not $e.Servicio) {
        $script:Ctx.PawnioPropio = $false
        Clear-PawnioMarca
        if ($e.Programas.Count -gt 0) {
            Write-Host '      El driver se quitó, pero PawnIO sigue en «Programas y características»: desinstalalo desde ahí.' -ForegroundColor Yellow
        } elseif ($e.Carpeta) {
            Write-Host ("      PawnIO desinstalado. Quedó la carpeta {0} (sin el driver); se puede borrar a mano." -f (Join-Path $env:ProgramFiles 'PawnIO')) -ForegroundColor DarkGray
        } else {
            Write-Host '      PawnIO desinstalado y verificado.' -ForegroundColor DarkGray
        }
    } elseif ($reiniciar) {
        Write-Host '      El driver PawnIO quedó marcado para borrarse: reiniciá la PC y se quita solo.' -ForegroundColor Yellow
    } else {
        $dg = Get-PawnioDiagnostico -IntentarArrancar $false
        Write-Host '      No se pudo quitar el driver PawnIO (quedó instalado).' -ForegroundColor Yellow
        Write-Host ('      {0}' -f $dg.Causa) -ForegroundColor Yellow
        Write-Host '      Se puede desinstalar desde «Aplicaciones» de Windows. Detalle en logs\pawnio_ciclo.log, pawnio_desinstalacion.txt y pawnio_diagnostico.txt.' -ForegroundColor Yellow
    }
}

function Test-PawnioPendiente {
    # Al abrir el programa: (1) si el driver se instaló y pedía reiniciar, verifica la lectura ya reiniciado;
    # (2) si una corrida anterior se cortó con el driver instalado, ofrece quitarlo.
    try {
        $est = Read-PawnioMarcaEstado
        $verificado = $false
        if ($est['pendienteReinicio'] -eq $true) {
            if (Test-PawnioInstalado) {
                $f = [datetime]::MinValue
                $ok = [datetime]::TryParseExact([string]$est['fecha'], 'yyyy-MM-dd HH:mm', [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$f)
                $boot = Get-UltimoArranque
                if ($ok -and $boot -and $boot -gt $f) {
                    Confirm-PawnioTrasReinicio
                    $verificado = $true
                    $est['pendienteReinicio'] = $false
                    $est['ultimaVerificacion'] = (Get-Date -Format 'yyyy-MM-dd HH:mm')
                    [void](Write-JsonArchivo -Objeto $est -Ruta (Get-PawnioEstadoArchivo))
                } else {
                    Write-Host ''
                    Write-Host 'PawnIO quedó instalado pidiendo reiniciar: reiniciá la PC y volvé a abrir DinTech-Check para verificarlo.' -ForegroundColor Yellow
                }
            } else {
                $est['pendienteReinicio'] = $false
                [void](Write-JsonArchivo -Objeto $est -Ruta (Get-PawnioEstadoArchivo))
            }
        }
        # PawnIO instalado (lo haya puesto quien lo haya puesto): se verifica la lectura una vez por arranque de Windows
        if (-not $verificado -and (Test-PawnioInstalado)) {
            $boot2 = Get-UltimoArranque
            $uv = [datetime]::MinValue
            $okUv = [datetime]::TryParseExact([string]$est['ultimaVerificacion'], 'yyyy-MM-dd HH:mm', [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$uv)
            if (-not ($okUv -and $boot2 -and $uv -gt $boot2)) {
                Confirm-PawnioTrasReinicio
                $est['ultimaVerificacion'] = (Get-Date -Format 'yyyy-MM-dd HH:mm')
                [void](Write-JsonArchivo -Objeto $est -Ruta (Get-PawnioEstadoArchivo))
            }
        }
        $marca = Get-PawnioMarca
        if (-not (Test-Path -LiteralPath $marca)) { return }
        if (-not (Test-PawnioInstalado)) { Clear-PawnioMarca; return }
        $txt = (Get-Content -Path $marca -ErrorAction SilentlyContinue | Select-Object -First 1)
        Write-Host ''
        Write-Host ("El driver PawnIO quedó instalado de una corrida anterior ({0})." -f $txt) -ForegroundColor Yellow
        $cfg = Get-DinTechConfig
        if (-not $cfg.QuitarDriverAlTerminar) { return }
        if (Read-SiNo 'Desinstalarlo ahora?' $true) {
            $script:Ctx.PawnioPropio = $true
            Remove-PawnioPropio
        }
    } catch {
        Write-PawnioLog ('Error al revisar PawnIO pendiente: ' + $_.Exception.Message)
    }
}
