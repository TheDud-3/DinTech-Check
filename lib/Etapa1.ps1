# Etapa1.ps1 - Reporte base de software (solo lectura, no exige la PC)
# Cada prueba devuelve objetos "check": Seccion, Id, Nombre, Estado, Detalle, Extra
#   Estado: OK, WARN, FAIL (solo evidencia confirmada), REVISAR (posible falso positivo o a confirmar), NA, INFO, MANUAL
#   Tabla (opcional): @{ Cols = @('a','b'); Filas = @(,@('x','y')) } se dibuja como tabla en el reporte
# Compatible con Windows PowerShell 5.0 o superior. Guardar siempre como UTF-8 con BOM.

# Contexto compartido (lo completa Principal.ps1):
#   Env (entorno.json), Root, RunDir, LogsDir, HorasEventos, IncluirSfc
$script:Ctx = @{}

function New-Check {
    param(
        [string]$Seccion,
        [string]$Id,
        [string]$Nombre,
        [string]$Estado = 'INFO',
        [string]$Detalle = '',
        [string[]]$Extra = @(),
        $Tabla = $null
    )
    return (New-Object psobject -Property @{
        Seccion = $Seccion
        Id      = $Id
        Nombre  = $Nombre
        Estado  = $Estado
        Detalle = $Detalle
        Extra   = $Extra
        Tabla   = $Tabla
    })
}

function Get-CimSafe {
    # Consulta CIM que nunca corta el script: si falla devuelve una lista vacía.
    param(
        [string]$ClassName,
        [string]$Filter = '',
        [string]$Namespace = 'root/cimv2'
    )
    try {
        if ($Filter) { return @(Get-CimInstance -Namespace $Namespace -ClassName $ClassName -Filter $Filter -ErrorAction Stop) }
        return @(Get-CimInstance -Namespace $Namespace -ClassName $ClassName -ErrorAction Stop)
    } catch {
        return @()
    }
}

function Read-ConsoleText {
    # Lee la salida de una herramienta de consola sin importar la codificación (UTF-16 de sfc, OEM de dism, etc.).
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return '' }
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    if ($bytes.Length -eq 0) { return '' }
    $zeros = 0
    $limit = [Math]::Min($bytes.Length, 400)
    for ($i = 0; $i -lt $limit; $i++) { if ($bytes[$i] -eq 0) { $zeros++ } }
    $text = ''
    if ($zeros -gt 20) {
        $text = [System.Text.Encoding]::Unicode.GetString($bytes)
    } else {
        $cp = 850
        try { $cp = [System.Globalization.CultureInfo]::CurrentCulture.TextInfo.OEMCodePage } catch { }
        try { $text = [System.Text.Encoding]::GetEncoding($cp).GetString($bytes) } catch { $text = [System.Text.Encoding]::UTF8.GetString($bytes) }
    }
    return ($text -replace "`0", '').TrimStart([char]0xFEFF)
}

function Invoke-ToolCapture {
    # Ejecuta una herramienta con tiempo límite y guarda su salida limpia (UTF-8) en OutFile.
    param(
        [string]$Exe,
        [string]$Arguments,
        [string]$OutFile,
        [int]$TimeoutSec = 300
    )
    $res = New-Object psobject -Property @{ Ran = $false; TimedOut = $false; ExitCode = $null; Text = '' }
    try {
        $p = Start-Process -FilePath $Exe -ArgumentList $Arguments -NoNewWindow -PassThru `
             -RedirectStandardOutput $OutFile -RedirectStandardError ($OutFile + '.err')
        $null = $p.Handle
        if ($p.WaitForExit($TimeoutSec * 1000)) {
            $p.WaitForExit()   # asegura que la salida redirigida quedó completa
            $res.Ran = $true
            $res.ExitCode = $p.ExitCode
        } else {
            $res.TimedOut = $true
            try { & taskkill.exe /PID $p.Id /T /F 2>&1 | Out-Null } catch { }
        }
    } catch { }
    $res.Text = Read-ConsoleText -Path $OutFile
    try { Set-Content -Path $OutFile -Value $res.Text -Encoding UTF8 } catch { }
    Remove-Item -Path ($OutFile + '.err') -Force -ErrorAction SilentlyContinue
    return $res
}

function Get-EventsSafe {
    # Get-WinEvent lanza error cuando no hay eventos; acá eso es simplemente "cero eventos".
    param([hashtable]$Filter)
    try { return @(Get-WinEvent -FilterHashtable $Filter -ErrorAction Stop) } catch { return @() }
}

function Test-Ping {
    param([string]$Target, [int]$TimeoutMs = 2000)
    try {
        $p = New-Object System.Net.NetworkInformation.Ping
        $r = $p.Send($Target, $TimeoutMs)
        if ($r.Status -eq [System.Net.NetworkInformation.IPStatus]::Success) { return [int]$r.RoundtripTime }
        return $null
    } catch { return $null }
}

function Get-InternetTimeSkew {
    # Diferencia (en segundos) entre el reloj de la PC y la hora que informa un servidor de Microsoft.
    try {
        $req = [System.Net.WebRequest]::Create('http://www.msftconnecttest.com/connecttest.txt')
        $req.Timeout = 5000
        $req.Method = 'GET'
        $res = $req.GetResponse()
        $dateHeader = [string]$res.Headers['Date']
        $res.Close()
        if (-not $dateHeader) { return $null }
        $remote = [datetime]::Parse($dateHeader, [System.Globalization.CultureInfo]::InvariantCulture,
                  [System.Globalization.DateTimeStyles]::AdjustToUniversal -bor [System.Globalization.DateTimeStyles]::AssumeUniversal)
        return [math]::Round(((Get-Date).ToUniversalTime() - $remote).TotalSeconds)
    } catch { return $null }
}

function Format-Lista {
    param($Items, [int]$Max = 10)
    $arr = @($Items | Where-Object { $_ })
    if ($arr.Count -le $Max) { return $arr }
    return @($arr | Select-Object -First $Max) + ("... y {0} más (ver el archivo de logs)" -f ($arr.Count - $Max))
}

# =====================================================================================================
# 1. SISTEMA
# =====================================================================================================
function Test-Sistema {
    $S = 'Sistema'
    $c = @()
    $e = $script:Ctx.Env

    if ($e -and $e.Windows) {
        $w = $e.Windows
        $ltsc = ''
        if ($w.EsLTSC) { $ltsc = ' (LTSB/LTSC)' }
        $c += New-Check $S 'sys.windows' 'Versión de Windows' 'INFO' ("{0} {1}{2}, build {3}.{4}, edición {5}, {6} bits" -f $w.Nombre, $w.Version, $ltsc, $w.Build, $w.Revision, $w.EdicionId, $w.Bits)
    }

    # Activación
    $lic = @(Get-CimSafe -ClassName 'SoftwareLicensingProduct' -Filter "PartialProductKey IS NOT NULL AND ApplicationId='55c92734-d682-4d71-983e-d6ec3f16059f'")
    if ($lic.Count -gt 0) {
        $l = $lic[0]
        $st = [int]$l.LicenseStatus
        $txt = "Estado $st"
        switch ($st) {
            0 { $txt = 'Sin licencia' }
            1 { $txt = 'Activado' }
            2 { $txt = 'Período de gracia inicial' }
            3 { $txt = 'Período de gracia' }
            4 { $txt = 'Gracia por copia no genuina' }
            5 { $txt = 'Notificación (no activado)' }
            6 { $txt = 'Gracia extendida' }
        }
        $estado = 'FAIL'
        if ($st -eq 1) { $estado = 'OK' }
        $c += New-Check $S 'sys.activacion' 'Activación de Windows' $estado ("{0}. Canal: {1}" -f $txt, ([string]$l.Description))
    } else {
        $c += New-Check $S 'sys.activacion' 'Activación de Windows' 'NA' 'No se pudo consultar la licencia'
    }

    # Reinicio pendiente
    $pend = @()
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') { $pend += 'Servicing de Windows' }
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') { $pend += 'Windows Update' }
    $sm = Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -ErrorAction SilentlyContinue
    $pfr = [bool]($sm -and $sm.PendingFileRenameOperations)
    if ($pend.Count -gt 0) {
        $c += New-Check $S 'sys.reinicio' 'Reinicio pendiente' 'WARN' 'Hay un reinicio pendiente: conviene reiniciar antes de seguir probando.' $pend
    } elseif ($pfr) {
        $c += New-Check $S 'sys.reinicio' 'Reinicio pendiente' 'INFO' 'Hay operaciones de archivos pendientes para el próximo reinicio. Es común y suele ser inofensivo.'
    } else {
        $c += New-Check $S 'sys.reinicio' 'Reinicio pendiente' 'OK' 'No hay reinicios pendientes'
    }

    # Tiempo encendido
    $os = @(Get-CimSafe -ClassName 'Win32_OperatingSystem')
    if ($os.Count -gt 0 -and $os[0].LastBootUpTime) {
        $up = (Get-Date) - $os[0].LastBootUpTime
        $c += New-Check $S 'sys.uptime' 'Tiempo encendido' 'INFO' ("{0} d {1} h {2} min (último arranque: {3})" -f $up.Days, $up.Hours, $up.Minutes, $os[0].LastBootUpTime.ToString('yyyy-MM-dd HH:mm'))
    }

    # Inicio rápido
    $hb = (Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -ErrorAction SilentlyContinue).HiberbootEnabled
    if ($hb -eq 1) {
        $c += New-Check $S 'sys.inicio_rapido' 'Inicio rápido' 'INFO' 'Activado: «Apagar» no es un apagado completo. Para probar un arranque en frío usar «Reiniciar» o desactivarlo.'
    } elseif ($hb -eq 0) {
        $c += New-Check $S 'sys.inicio_rapido' 'Inicio rápido' 'INFO' 'Desactivado'
    }

    # Fecha y hora
    $tz = [System.TimeZoneInfo]::Local
    $skew = Get-InternetTimeSkew
    if ($skew -ne $null) {
        $abs = [math]::Abs($skew)
        if ($abs -gt 300) {
            $c += New-Check $S 'sys.hora' 'Fecha y hora' 'WARN' ("El reloj difiere {0} s de la hora real (zona {1}). Revisar zona horaria y la pila del BIOS." -f $skew, $tz.DisplayName)
        } else {
            $c += New-Check $S 'sys.hora' 'Fecha y hora' 'OK' ("Reloj correcto (diferencia {0} s), zona {1}" -f $skew, $tz.DisplayName)
        }
    } else {
        $c += New-Check $S 'sys.hora' 'Fecha y hora' 'INFO' ("{0} - zona {1}. Sin internet para comparar: verificar a ojo." -f (Get-Date -Format 'yyyy-MM-dd HH:mm'), $tz.DisplayName)
    }

    if ($e -and $e.Sesion) {
        $c += New-Check $S 'sys.idioma' 'Idioma y región' 'INFO' ("Región {0}, idioma de la interfaz {1}" -f $e.Sesion.Cultura, $e.Sesion.CulturaUI)
    }
    return $c
}

# =====================================================================================================
# 2. DISPOSITIVOS Y DRIVERS
# =====================================================================================================
function Test-Dispositivos {
    $S = 'Dispositivos y drivers'
    $c = @()
    $codeText = @{
        1 = 'no está configurado correctamente'; 3 = 'controlador dañado o poca memoria'; 10 = 'no puede iniciar'
        12 = 'conflicto de recursos'; 14 = 'requiere reiniciar'; 18 = 'hay que reinstalar el controlador'
        19 = 'registro dañado'; 21 = 'se está quitando'; 22 = 'deshabilitado'; 24 = 'no presente o sin funcionar'
        28 = 'sin controlador instalado'; 31 = 'no funciona correctamente'; 32 = 'servicio deshabilitado'
        37 = 'error al inicializar el controlador'; 38 = 'no se pudo cargar el controlador'
        39 = 'controlador dañado o ausente'; 40 = 'clave de servicio inválida'; 41 = 'no se pudo cargar'
        43 = 'el dispositivo reportó problemas'; 45 = 'no conectado'; 48 = 'controlador bloqueado'
        52 = 'firma digital no verificable'
    }

    $bad = @(Get-CimSafe -ClassName 'Win32_PnPEntity' -Filter 'ConfigManagerErrorCode <> 0')
    $lineas = @()
    $graves = 0
    $leves = 0
    foreach ($d in $bad) {
        $code = [int]$d.ConfigManagerErrorCode
        $txt = "código $code"
        if ($codeText.ContainsKey($code)) { $txt = "código {0}: {1}" -f $code, $codeText[$code] }
        $lineas += ("{0} ({1})" -f $d.Name, $txt)
        if ($code -eq 22 -or $code -eq 45 -or $code -eq 24) { $leves++ } else { $graves++ }
    }
    if ($graves -gt 0) {
        $c += New-Check $S 'dev.problemas' 'Dispositivos con error' 'FAIL' ("{0} dispositivo(s) con problema (administrador de dispositivos)" -f $bad.Count) (Format-Lista $lineas 15)
    } elseif ($leves -gt 0) {
        $c += New-Check $S 'dev.problemas' 'Dispositivos con error' 'WARN' ("{0} dispositivo(s) deshabilitado(s) o no conectado(s)" -f $bad.Count) (Format-Lista $lineas 15)
    } elseif ($script:Ctx.Env -and $script:Ctx.Env.WMI -and $script:Ctx.Env.WMI.Responde -eq $false) {
        $c += New-Check $S 'dev.problemas' 'Dispositivos con error' 'NA' 'WMI no responde: no se pudo consultar'
    } else {
        $c += New-Check $S 'dev.problemas' 'Dispositivos con error' 'OK' 'Ningún dispositivo con error'
    }

    # Video
    $gpus = @(Get-CimSafe -ClassName 'Win32_VideoController')
    if ($gpus.Count -gt 0) {
        $lineas = @()
        $generico = $false
        foreach ($g in $gpus) {
            $fecha = ''
            if ($g.DriverDate) { try { $fecha = $g.DriverDate.ToString('yyyy-MM-dd') } catch { } }
            $lineas += ("{0} - controlador {1} ({2})" -f $g.Name, $g.DriverVersion, $fecha)
            if ([string]$g.Name -match 'Basic Display|b.sico de Microsoft|Basic Render') { $generico = $true }
        }
        if ($generico) {
            $c += New-Check $S 'dev.video' 'Controlador de video' 'FAIL' 'Se está usando el controlador genérico de Microsoft: instalar el del fabricante.' $lineas
        } else {
            $c += New-Check $S 'dev.video' 'Controlador de video' 'OK' ("{0} adaptador(es) de video con controlador propio" -f $gpus.Count) $lineas
        }
    } else {
        $c += New-Check $S 'dev.video' 'Controlador de video' 'NA' 'No se pudo consultar'
    }

    # Audio
    $snd = @(Get-CimSafe -ClassName 'Win32_SoundDevice')
    if ($snd.Count -gt 0) {
        $okSnd = @($snd | Where-Object { $_.Status -eq 'OK' })
        $nombres = @($snd | ForEach-Object { '{0} ({1})' -f $_.Name, $_.Status })
        if ($okSnd.Count -gt 0) { $c += New-Check $S 'dev.audio' 'Audio' 'OK' ("{0} dispositivo(s) de audio" -f $snd.Count) $nombres }
        else { $c += New-Check $S 'dev.audio' 'Audio' 'WARN' 'Hay dispositivos de audio pero ninguno responde bien' $nombres }
    } else {
        $c += New-Check $S 'dev.audio' 'Audio' 'WARN' 'No se detectó ningún dispositivo de audio'
    }

    # Bluetooth y cámara
    $bt = @(Get-CimSafe -ClassName 'Win32_PnPEntity' -Filter "PNPClass='Bluetooth'")
    if ($bt.Count -gt 0) { $c += New-Check $S 'dev.bluetooth' 'Bluetooth' 'INFO' 'Detectado' } else { $c += New-Check $S 'dev.bluetooth' 'Bluetooth' 'INFO' 'No detectado (puede ser normal en equipos de escritorio)' }
    $cam = @(Get-CimSafe -ClassName 'Win32_PnPEntity' -Filter "PNPClass='Camera' OR PNPClass='Image'")
    if ($cam.Count -gt 0) { $c += New-Check $S 'dev.camara' 'Cámara' 'INFO' ("Detectada: {0}" -f $cam[0].Name) } else { $c += New-Check $S 'dev.camara' 'Cámara' 'INFO' 'No detectada (puede ser normal si no tiene)' }

    return $c
}

# =====================================================================================================
# 3. WINDOWS UPDATE
# =====================================================================================================
function Test-WindowsUpdate {
    $S = 'Windows Update'
    $c = @()

    $svc = @(Get-CimSafe -ClassName 'Win32_Service' -Filter "Name='wuauserv'")
    if ($svc.Count -gt 0) {
        if ($svc[0].StartMode -eq 'Disabled') {
            $c += New-Check $S 'wu.servicio' 'Servicio de Windows Update' 'WARN' 'Está deshabilitado: el equipo no puede actualizarse.'
        } else {
            $c += New-Check $S 'wu.servicio' 'Servicio de Windows Update' 'OK' ("Modo de inicio: {0}" -f $svc[0].StartMode)
        }
    }

    $hf = @(Get-CimSafe -ClassName 'Win32_QuickFixEngineering')
    if ($hf.Count -gt 0) {
        $fechas = @()
        foreach ($h in $hf) {
            $d = $null
            try { if ($h.InstalledOn) { $d = [datetime]$h.InstalledOn } } catch { }
            if ($d) { $fechas += $d }
        }
        if ($fechas.Count -gt 0) {
            $ult = ($fechas | Sort-Object -Descending | Select-Object -First 1)
            $dias = [int]((Get-Date) - $ult).TotalDays
            $c += New-Check $S 'wu.ultimo' 'Última actualización instalada' 'INFO' ("{0} (hace {1} días)" -f $ult.ToString('yyyy-MM-dd'), $dias)
        }
    }

    $net = $false
    if ($script:Ctx.Env) { $net = [bool]$script:Ctx.Env.Internet }
    if (-not $net) {
        $c += New-Check $S 'wu.pendientes' 'Actualizaciones pendientes' 'NA' 'Sin internet: no se pudo buscar actualizaciones.'
        return $c
    }

    Write-Host '      buscando actualizaciones (puede tardar hasta 2 minutos)...' -ForegroundColor DarkGray
    $job = $null
    try {
        $job = Start-Job -ScriptBlock {
            try {
                $sesion = New-Object -ComObject Microsoft.Update.Session
                $se = $sesion.CreateUpdateSearcher()
                $r = $se.Search('IsInstalled=0 and IsHidden=0')
                $out = @()
                foreach ($u in $r.Updates) { if ($u.Type -eq 2) { $out += ('Controlador: ' + [string]$u.Title) } else { $out += [string]$u.Title } }
                $out
            } catch {
                'ERROR: ' + $_.Exception.Message
            }
        }
        if (Wait-Job -Job $job -Timeout 120) {
            $res = @(Receive-Job -Job $job)
            $err = @($res | Where-Object { $_ -like 'ERROR:*' })
            if ($err.Count -gt 0) {
                $c += New-Check $S 'wu.pendientes' 'Actualizaciones pendientes' 'NA' ("No se pudo consultar Windows Update. " + $err[0])
            } elseif ($res.Count -eq 0) {
                $c += New-Check $S 'wu.pendientes' 'Actualizaciones pendientes' 'OK' 'No hay actualizaciones pendientes'
            } else {
                $drv = @($res | Where-Object { $_ -like 'Controlador: *' })
                $sw = @($res | Where-Object { $_ -notlike 'Controlador: *' })
                if ($sw.Count -gt 0) {
                    $c += New-Check $S 'wu.pendientes' 'Actualizaciones pendientes' 'WARN' ("{0} de Windows o seguridad y {1} controlador(es) opcional(es)" -f $sw.Count, $drv.Count) (Format-Lista $res 15)
                } else {
                    $c += New-Check $S 'wu.pendientes' 'Actualizaciones pendientes' 'INFO' ("Solo {0} controlador(es) opcional(es); no hay actualizaciones de Windows pendientes." -f $drv.Count) (Format-Lista $res 15)
                }
            }
        } else {
            Stop-Job -Job $job -ErrorAction SilentlyContinue
            $c += New-Check $S 'wu.pendientes' 'Actualizaciones pendientes' 'NA' 'La búsqueda tardó más de 2 minutos y se canceló.'
        }
    } catch {
        $c += New-Check $S 'wu.pendientes' 'Actualizaciones pendientes' 'NA' ('No se pudo buscar: ' + $_.Exception.Message)
    } finally {
        if ($job) { Remove-Job -Job $job -Force -ErrorAction SilentlyContinue }
    }
    return $c
}

# =====================================================================================================
# 4. INTEGRIDAD DE WINDOWS (DISM y SFC)
# =====================================================================================================
function New-CheckDismReparable {
    # CheckHealth dijo "reparable": queda REVISAR (puede ser falso positivo). Ofrece confirmar con /ScanHealth (solo lectura, tarda).
    param([string]$S, [string]$Logs)
    $nombre = 'DISM (almacén de componentes)'
    $reco = 'Si se confirma: DISM /Online /Cleanup-Image /RestoreHealth y después sfc /scannow.'
    $quiere = $false
    if (-not $script:Ctx.Auto -and (Get-Command -Name 'Read-SiNo' -ErrorAction SilentlyContinue)) {
        Write-Host ''
        $quiere = Read-SiNo 'CheckHealth marcó el almacén como reparable (puede ser un falso positivo). Confirmar con DISM /ScanHealth (solo lectura, tarda 5 a 20 min)?' $false
    }
    if (-not $quiere) {
        return (New-Check $S 'int.dism' $nombre 'REVISAR' 'CheckHealth lo marca como dañado pero reparable. Sin confirmar: puede ser un falso positivo.' @('Confirmar con DISM /Online /Cleanup-Image /ScanHealth (solo lectura, tarda 5 a 20 min).', $reco))
    }
    Write-Host '      confirmando con DISM /ScanHealth (solo lectura, puede tardar hasta 30 minutos)...' -ForegroundColor DarkGray
    $res = $null
    $job = $null
    try {
        $job = Start-Job -ScriptBlock {
            try { $r = Repair-WindowsImage -Online -ScanHealth -ErrorAction Stop; [string]$r.ImageHealthState }
            catch { 'ERROR: ' + $_.Exception.Message }
        }
        if (Wait-Job -Job $job -Timeout 1800) { $res = [string](@(Receive-Job -Job $job) | Select-Object -Last 1) }
        else { Stop-Job -Job $job -ErrorAction SilentlyContinue; $res = 'TIMEOUT' }
    } catch { $res = 'ERROR: ' + $_.Exception.Message }
    finally { if ($job) { Remove-Job -Job $job -Force -ErrorAction SilentlyContinue } }
    if ($res -eq 'TIMEOUT') {
        return (New-Check $S 'int.dism' $nombre 'REVISAR' 'ScanHealth superó los 30 minutos y se canceló: el aviso de CheckHealth sigue sin confirmar.' @($reco))
    }
    if ($res -like 'ERROR:*') {
        # Respaldo: dism.exe (el texto cambia con el idioma, por eso se aceptan ambos)
        $dism = Join-Path (Join-Path $env:SystemRoot 'System32') 'dism.exe'
        $r = Invoke-ToolCapture -Exe $dism -Arguments '/Online /Cleanup-Image /ScanHealth' -OutFile (Join-Path $Logs 'dism_scanhealth.txt') -TimeoutSec 1800
        if ($r.Text -match 'No component store corruption|No se (ha )?detect') { $res = 'Healthy' }
        elseif ($r.Text -match 'repairable|se puede reparar') { $res = 'Repairable' }
        else { $res = 'DESCONOCIDO' }
    } else {
        try { Set-Content -Path (Join-Path $Logs 'dism_scanhealth.txt') -Value ('ImageHealthState: ' + $res) -Encoding UTF8 } catch { }
    }
    if ($res -eq 'Healthy') {
        return (New-Check $S 'int.dism' $nombre 'OK' 'ScanHealth no encontró daños: el aviso de CheckHealth era un falso positivo.')
    }
    if ($res -eq 'Repairable') {
        return (New-Check $S 'int.dism' $nombre 'FAIL' 'ScanHealth confirmó daños reparables en el almacén de componentes.' @($reco))
    }
    return (New-Check $S 'int.dism' $nombre 'REVISAR' ('ScanHealth terminó con un resultado que no pude interpretar ({0}): ver logs.' -f $res) @($reco))
}

function Test-Integridad {
    $S = 'Integridad de Windows'
    $c = @()
    $logs = $script:Ctx.LogsDir
    $sys32 = Join-Path $env:SystemRoot 'System32'

    $rep = $null
    try { $rep = Repair-WindowsImage -Online -CheckHealth -ErrorAction Stop } catch { $rep = $null }
    if ($rep -and $rep.ImageHealthState) {
        $hs = [string]$rep.ImageHealthState
        try { Set-Content -Path (Join-Path $logs 'dism_checkhealth.txt') -Value ("ImageHealthState: {0}" -f $hs) -Encoding UTF8 } catch { }
        if ($hs -eq 'Healthy') {
            $c += New-Check $S 'int.dism' 'DISM (almacén de componentes)' 'OK' 'Sin daños en el almacén de componentes'
        } elseif ($hs -eq 'Repairable') {
            $c += New-CheckDismReparable $S $logs
        } else {
            $c += New-Check $S 'int.dism' 'DISM (almacén de componentes)' 'FAIL' ("El almacén de componentes está en estado: {0}" -f $hs)
        }
    } else {
        $dism = Join-Path $sys32 'dism.exe'
        if (Test-Path -LiteralPath $dism) {
            $r = Invoke-ToolCapture -Exe $dism -Arguments '/Online /Cleanup-Image /CheckHealth' -OutFile (Join-Path $logs 'dism_checkhealth.txt') -TimeoutSec 180
            if ($r.TimedOut) {
                $c += New-Check $S 'int.dism' 'DISM (almacén de componentes)' 'NA' 'Tardó demasiado y se canceló.'
            } elseif ($r.Text -match 'No component store corruption|No se (ha )?detect') {
                $c += New-Check $S 'int.dism' 'DISM (almacén de componentes)' 'OK' 'Sin daños en el almacén de componentes'
            } elseif ($r.Text -match 'repairable|se puede reparar') {
                $c += New-CheckDismReparable $S $logs
            } else {
                $c += New-Check $S 'int.dism' 'DISM (almacén de componentes)' 'WARN' 'No pude interpretar el resultado: ver logs\dism_checkhealth.txt'
            }
        } else {
            $c += New-Check $S 'int.dism' 'DISM (almacén de componentes)' 'NA' 'dism.exe no está disponible'
        }
    }

    if ($script:Ctx.IncluirSfc) {
        $sfc = Join-Path $sys32 'sfc.exe'
        if (Test-Path -LiteralPath $sfc) {
            Write-Host '      verificando archivos del sistema con SFC (5 a 15 minutos)...' -ForegroundColor DarkGray
            $r = Invoke-ToolCapture -Exe $sfc -Arguments '/verifyonly' -OutFile (Join-Path $logs 'sfc_verifyonly.txt') -TimeoutSec 1500
            if ($r.TimedOut) {
                $c += New-Check $S 'int.sfc' 'SFC (archivos del sistema)' 'NA' 'Superó los 25 minutos y se canceló.'
            } elseif ($r.Text -match 'did not find any integrity|no encontr.{1,3} ninguna') {
                $c += New-Check $S 'int.sfc' 'SFC (archivos del sistema)' 'OK' 'Sin infracciones de integridad'
            } elseif ($r.Text -match 'found integrity violations|encontr.{1,3} infracciones|found corrupt|archivos da') {
                $c += New-Check $S 'int.sfc' 'SFC (archivos del sistema)' 'FAIL' 'Se encontraron archivos del sistema dañados (sfc /scannow para repararlos). Detalle en logs\sfc_verifyonly.txt'
            } else {
                $c += New-Check $S 'int.sfc' 'SFC (archivos del sistema)' 'WARN' 'No pude interpretar el resultado: ver logs\sfc_verifyonly.txt'
            }
        } else {
            $c += New-Check $S 'int.sfc' 'SFC (archivos del sistema)' 'NA' 'sfc.exe no está disponible'
        }
    } else {
        $c += New-Check $S 'int.sfc' 'SFC (archivos del sistema)' 'NA' 'Omitido a pedido (tarda varios minutos). Se puede incluir la próxima vez.'
    }
    return $c
}

# =====================================================================================================
# 5. ALMACENAMIENTO
# =====================================================================================================
function Test-Almacenamiento {
    $S = 'Almacenamiento'
    $c = @()
    $hayDisco = $false
    $hayNoRotacional = $false

    $pd = @()
    try { $pd = @(Get-PhysicalDisk -ErrorAction Stop) } catch { $pd = @() }
    foreach ($d in $pd) {
        if ([string]$d.BusType -eq 'USB') { continue }
        $hayDisco = $true
        $tam = 0
        if ($d.Size) { $tam = [math]::Round($d.Size / 1GB) }
        $nombre = "{0} ({1} GB, {2}, {3})" -f $d.FriendlyName, $tam, $d.MediaType, $d.BusType
        if ([string]$d.MediaType -eq 'SSD') { $hayNoRotacional = $true }
        $extra = @()
        $estado = 'OK'
        $hs = [string]$d.HealthStatus
        if ($hs -eq 'Unhealthy') { $estado = 'FAIL' } elseif ($hs -ne 'Healthy') { $estado = 'WARN' }
        $extra += ("Salud: {0} | estado operativo: {1}" -f $hs, $d.OperationalStatus)

        $rc = $null
        try { $rc = $d | Get-StorageReliabilityCounter -ErrorAction Stop } catch { $rc = $null }
        if ($rc) {
            if ($rc.Temperature -ne $null -and $rc.Temperature -gt 0) {
                $extra += ("Temperatura: {0} °C" -f $rc.Temperature)
                if ($rc.Temperature -ge 60 -and $estado -eq 'OK') { $estado = 'WARN' }
            }
            if ($rc.Wear -ne $null) {
                $extra += ("Desgaste: {0}%" -f $rc.Wear)
                if ($rc.Wear -ge 95) { $estado = 'FAIL' } elseif ($rc.Wear -ge 80 -and $estado -eq 'OK') { $estado = 'WARN' }
            }
            if ($rc.PowerOnHours -ne $null) { $extra += ("Horas encendido: {0}" -f $rc.PowerOnHours) }
            if ($rc.ReadErrorsUncorrected -ne $null -and $rc.ReadErrorsUncorrected -gt 0) {
                $extra += ("Errores de lectura sin corregir: {0}" -f $rc.ReadErrorsUncorrected)
                if ($estado -eq 'OK') { $estado = 'WARN' }
            }
            if ($rc.WriteErrorsUncorrected -ne $null -and $rc.WriteErrorsUncorrected -gt 0) {
                $extra += ("Errores de escritura sin corregir: {0}" -f $rc.WriteErrorsUncorrected)
                if ($estado -eq 'OK') { $estado = 'WARN' }
            }
        }
        $det = 'Sin problemas informados'
        if ($estado -eq 'WARN') { $det = 'Hay valores a revisar' } elseif ($estado -eq 'FAIL') { $det = 'Windows lo informa con problemas' }
        $c += New-Check $S ('disk.' + [string]$d.DeviceId) ("Disco: " + $nombre) $estado $det $extra
    }

    # Si Get-PhysicalDisk no existe o falló, se usa CIM
    if (-not $hayDisco) {
        $dd = @(Get-CimSafe -ClassName 'Win32_DiskDrive')
        foreach ($d in $dd) {
            if ([string]$d.InterfaceType -eq 'USB' -or [string]$d.MediaType -match 'Removable') { continue }
            $hayDisco = $true
            $estado = 'OK'
            if ([string]$d.Status -ne 'OK') { $estado = 'FAIL' }
            $c += New-Check $S ('disk.' + [string]$d.Index) ("Disco: {0} ({1} GB)" -f $d.Model, [math]::Round($d.Size / 1GB)) $estado ("Estado informado por Windows: {0}" -f $d.Status)
        }
        $pf = @(Get-CimSafe -ClassName 'MSStorageDriver_FailurePredictStatus' -Namespace 'root/wmi')
        foreach ($p in $pf) {
            if ($p.PredictFailure) { $c += New-Check $S 'disk.smart_pred' 'SMART: predicción de falla' 'FAIL' ("El disco {0} predice una falla" -f $p.InstanceName) }
        }
    }
    if (-not $hayDisco) {
        $c += New-Check $S 'disk.ninguno' 'Discos' 'NA' 'No se pudo consultar el estado de los discos'
    }

    # smartctl (opcional): JSON, sin regex de texto, deduplicado por número de serie (lib\Smart.ps1)
    $sc = $null
    if ($script:Ctx.Env -and $script:Ctx.Env.Herramientas) { $sc = $script:Ctx.Env.Herramientas.smartctl }
    if ($sc -and (Test-Path -LiteralPath $sc)) {
        $c += @(Get-SmartChecks -Exe $sc)
    }

    # Espacio libre
    $vols = @(Get-CimSafe -ClassName 'Win32_LogicalDisk' -Filter 'DriveType=3')
    foreach ($v in $vols) {
        if (-not $v.Size -or $v.Size -lt 1GB) { continue }
        $pct = [math]::Round(($v.FreeSpace / $v.Size) * 100, 1)
        $libreGb = [math]::Round($v.FreeSpace / 1GB, 1)
        $totGb = [math]::Round($v.Size / 1GB, 1)
        $estado = 'OK'
        if ($pct -lt 5) { $estado = 'FAIL' } elseif ($pct -lt 15) { $estado = 'WARN' }
        $c += New-Check $S ('vol.' + $v.DeviceID) ("Espacio libre en {0}" -f $v.DeviceID) $estado ("{0}% libre ({1} GB de {2} GB)" -f $pct, $libreGb, $totGb)
    }

    # TRIM (solo si hay SSD)
    if ($hayNoRotacional) {
        $fs = Join-Path $env:SystemRoot 'System32\fsutil.exe'
        if (Test-Path -LiteralPath $fs) {
            $r = Invoke-ToolCapture -Exe $fs -Arguments 'behavior query DisableDeleteNotify' -OutFile (Join-Path $script:Ctx.LogsDir 'trim.txt') -TimeoutSec 20
            if ($r.Text -match '=\s*(\d)') {
                if ($matches[1] -eq '0') { $c += New-Check $S 'disk.trim' 'TRIM del SSD' 'OK' 'TRIM activado' }
                else { $c += New-Check $S 'disk.trim' 'TRIM del SSD' 'WARN' 'TRIM desactivado (fsutil behavior set DisableDeleteNotify 0)' }
            } else {
                $c += New-Check $S 'disk.trim' 'TRIM del SSD' 'NA' 'No se pudo leer el estado de TRIM'
            }
        }
    }
    return $c
}
