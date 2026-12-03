# Preflight.ps1 - DinTech-Check, Etapa 0: prueba de compatibilidad
# Detecta qué PowerShell conviene usar en ESTA computadora, qué funciones existen y si winget es utilizable.
# No modifica nada del equipo. Compatible con Windows PowerShell 5.0 o superior.
# Guardar siempre como UTF-8 con BOM.

param(
    [string]$Root = $PSScriptRoot,
    [string]$OutDir = ''
)

$ErrorActionPreference = 'Continue'
if (-not $Root) { $Root = (Get-Location).Path }
. (Join-Path $Root 'lib\Common.ps1')

# ---------- Carpeta de salida ----------
$stamp = Get-Date -Format 'yyyy-MM-dd_HHmm'
$pcName = $env:COMPUTERNAME
$reportsRoot = Join-Path $Root 'Reportes'
if ($OutDir) { $outDir = $OutDir } else { $outDir = Join-Path $reportsRoot ('{0}_{1}_preflight' -f $stamp, $pcName) }
try {
    New-Item -ItemType Directory -Path $outDir -Force -ErrorAction Stop | Out-Null
} catch {
    # Pendrive de solo lectura o sin permisos: se usa una carpeta temporal.
    $reportsRoot = Join-Path $env:TEMP 'DinTech-Check'
    $outDir = Join-Path $reportsRoot ('{0}_{1}_preflight' -f $stamp, $pcName)
    New-Item -ItemType Directory -Path $outDir -Force | Out-Null
}
Set-LogFile -Path (Join-Path $outDir 'preflight.log')

Write-Host ''
Write-Host '=== DinTech-Check | Etapa 0: prueba de compatibilidad ===' -ForegroundColor Cyan
Write-Host ''

$result = [ordered]@{}
$result.Fecha = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
$result.Equipo = $pcName

# ---------- 1. Permisos y sesión ----------
Write-Log 'INFO' '--- Sesión ---'
$isAdmin = [bool](Invoke-Safe {
    (New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
} $false)
if ($isAdmin) { Write-Log 'OK' 'Ejecutando como administrador' } else { Write-Log 'WARN' 'NO es administrador: varias pruebas no podrán leer todo' }

$langMode = [string]$ExecutionContext.SessionState.LanguageMode
if ($langMode -eq 'FullLanguage') { Write-Log 'OK' 'Modo de lenguaje: FullLanguage' } else { Write-Log 'WARN' "Modo de lenguaje restringido: $langMode (algunas funciones no van a andar)" }

$policies = Invoke-Safe { (Get-ExecutionPolicy -List | ForEach-Object { '{0}={1}' -f $_.Scope, $_.ExecutionPolicy }) -join '; ' } 'no se pudo leer'
Write-Log 'INFO' "Políticas de ejecución: $policies"

$result.Sesion = [ordered]@{
    Administrador   = $isAdmin
    ModoDeLenguaje  = $langMode
    PoliticasDeEjecucion = $policies
    Cultura         = (Get-Culture).Name
    CulturaUI       = (Get-UICulture).Name
}
Write-Log 'INFO' ('Idioma del sistema: {0} (UI {1})' -f (Get-Culture).Name, (Get-UICulture).Name)

# ---------- 2. Windows ----------
Write-Log 'INFO' '--- Windows ---'
$cv = Invoke-Safe { Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop }
$build = 0
if ($cv) { [int]::TryParse([string]$cv.CurrentBuildNumber, [ref]$build) | Out-Null }
$ubr = 0
if ($cv -and $cv.UBR) { $ubr = [int]$cv.UBR }
$editionId = ''
if ($cv) { $editionId = [string]$cv.EditionID }
$isLtsc = ($editionId -match '^(EnterpriseS|IoTEnterpriseS|EnterpriseSN)')
$osName = 'Windows (anterior a 10)'
if ($build -ge 22000) { $osName = 'Windows 11' } elseif ($build -ge 10240) { $osName = 'Windows 10' }
$verLabel = Get-WindowsVersionLabel -Build $build -IsLtsc $isLtsc
$osBits = 32
if ([Environment]::Is64BitOperatingSystem) { $osBits = 64 }
$productName = ''
if ($cv) { $productName = [string]$cv.ProductName }

Write-Log 'INFO' ("{0} {1} | build {2}.{3} | edición {4} | {5} bits" -f $osName, $verLabel, $build, $ubr, $editionId, $osBits)
if ($isLtsc) { Write-Log 'INFO' 'Edición LTSB/LTSC detectada (sin Store ni winget de fábrica)' }
if ($build -lt 10240) { Write-Log 'WARN' 'Windows anterior a 10: fuera del alcance de este script (solo modo mínimo)' }

$result.Windows = [ordered]@{
    Nombre        = $osName
    Version       = $verLabel
    Build         = $build
    Revision      = $ubr
    EdicionId     = $editionId
    NombreEnRegistro = $productName
    EsLTSC        = $isLtsc
    Bits          = $osBits
}

# ---------- 3. WMI / CIM sano ----------
Write-Log 'INFO' '--- WMI / CIM ---'
$sw = [System.Diagnostics.Stopwatch]::StartNew()
$osCim = Invoke-Safe { Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop }
$sw.Stop()
$wmiOk = [bool]$osCim
if ($wmiOk) {
    Write-Log 'OK' ('WMI/CIM responde ({0} ms)' -f $sw.ElapsedMilliseconds)
} else {
    Write-Log 'FAIL' 'WMI/CIM no responde (¿repositorio WMI dañado?). Se usarán herramientas clásicas: systeminfo, wevtutil, powercfg.'
}
$result.WMI = [ordered]@{ Responde = $wmiOk; MilisegundosPrimeraConsulta = $sw.ElapsedMilliseconds }

# ---------- 4. Hardware básico ----------
Write-Log 'INFO' '--- Equipo ---'
$hw = [ordered]@{}
if ($wmiOk) {
    $cs   = Invoke-Safe { Get-CimInstance -ClassName Win32_ComputerSystem }
    $bios = Invoke-Safe { Get-CimInstance -ClassName Win32_BIOS }
    $cpu  = @(Invoke-Safe { Get-CimInstance -ClassName Win32_Processor })
    $gpus = @(Invoke-Safe { Get-CimInstance -ClassName Win32_VideoController })
    $dsk  = @(Invoke-Safe { Get-CimInstance -ClassName Win32_DiskDrive })
    if ($cs) {
        $ramGb = [math]::Round($cs.TotalPhysicalMemory / 1GB, 1)
        $hw.Marca = [string]$cs.Manufacturer
        $hw.Modelo = [string]$cs.Model
        $hw.RamGB = $ramGb
        Write-Log 'INFO' ("{0} {1} | RAM {2} GB" -f $cs.Manufacturer, $cs.Model, $ramGb)
    }
    if ($bios) {
        $hw.BiosVersion = [string]$bios.SMBIOSBIOSVersion
        $hw.Serie = [string]$bios.SerialNumber
        Write-Log 'INFO' ("BIOS {0} | serie {1}" -f $bios.SMBIOSBIOSVersion, $bios.SerialNumber)
    }
    if ($cpu.Count -gt 0 -and $cpu[0]) {
        $hw.Cpu = [string]$cpu[0].Name
        Write-Log 'INFO' ("CPU {0}" -f ([string]$cpu[0].Name).Trim())
    }
    $gpuNames = @($gpus | Where-Object { $_ } | ForEach-Object { [string]$_.Name })
    if ($gpuNames.Count -gt 0) { $hw.Video = $gpuNames; Write-Log 'INFO' ('Video: ' + ($gpuNames -join ' | ')) }
    $diskNames = @($dsk | Where-Object { $_ } | ForEach-Object { '{0} ({1} GB)' -f $_.Model, [math]::Round($_.Size / 1GB) })
    if ($diskNames.Count -gt 0) { $hw.Discos = $diskNames; Write-Log 'INFO' ('Discos: ' + ($diskNames -join ' | ')) }
} else {
    Write-Log 'NA' 'Datos de hardware no disponibles sin WMI (se leerán con systeminfo en la etapa 1)'
}
$result.Hardware = $hw

# ---------- 5. Firmware y energía ----------
Write-Log 'INFO' '--- Firmware y energía ---'
$sbKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\State'
$firmware = 'Legacy BIOS (o no determinable)'
$secureBoot = 'no aplica'
if (Test-Path -Path $sbKey) {
    $firmware = 'UEFI'
    $sbVal = (Get-ItemProperty -Path $sbKey -ErrorAction SilentlyContinue).UEFISecureBootEnabled
    if ($sbVal -eq 1) { $secureBoot = 'activado' } elseif ($sbVal -eq 0) { $secureBoot = 'desactivado' } else { $secureBoot = 'desconocido' }
}
Write-Log 'INFO' "Modo de arranque: $firmware | Secure Boot: $secureBoot"

$hasBattery = $false
$onAC = $true
if ($wmiOk) {
    $bat = @(Invoke-Safe { Get-CimInstance -ClassName Win32_Battery } | Where-Object { $_ })
    if ($bat.Count -gt 0) {
        $hasBattery = $true
        $st = [int]$bat[0].BatteryStatus
        $onAC = ($st -notin 1, 4, 5)   # 1 = descargando, 4 = baja, 5 = crítica
    }
}
if ($hasBattery) {
    if ($onAC) { Write-Log 'OK' 'Notebook con cargador conectado' } else { Write-Log 'WARN' 'Notebook funcionando a batería: conectar el cargador antes de las pruebas de estrés' }
} else {
    Write-Log 'INFO' 'Sin batería detectada (equipo de escritorio o batería ausente)'
}
$result.Energia = [ordered]@{ TieneBateria = $hasBattery; ConCargador = $onAC }
$result.Firmware = [ordered]@{ Modo = $firmware; SecureBoot = $secureBoot }

# ---------- 6. .NET Framework ----------
$netRel = 0
$netKey = Invoke-Safe { Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full' -ErrorAction Stop }
if ($netKey -and $netKey.Release) { $netRel = [int]$netKey.Release }
$netLabel = Get-NetFrameworkLabel -Release $netRel
Write-Log 'INFO' ".NET Framework: $netLabel (release $netRel)"
$netOk472 = ($netRel -ge 461808)
$result.DotNet = [ordered]@{ Release = $netRel; Version = $netLabel; Permite472 = $netOk472 }

# ---------- 7. Motores de PowerShell ----------
Write-Log 'INFO' '--- Motores de PowerShell instalados ---'
$engines = @(Get-PsEngines)
foreach ($e in $engines) {
    $v = $e.Version
    if (-not $v) { $v = 'no respondió' }
    Write-Log 'INFO' ('{0} {1} ({2} bits) -> {3}' -f $e.Tipo, $v, $e.Bits, $e.Path)
}

# Elección: Windows PowerShell nativo (mismos bits que el sistema), la versión más alta posible.
# PowerShell 7 no se prefiere: los módulos de diagnóstico (Storage, PnpDevice, Defender, BitLocker) son de Windows PowerShell.
$motor = $null
$nativos = @($engines | Where-Object { $_.Tipo -eq 'Windows PowerShell' -and $_.Bits -eq $osBits -and $_.Version })
if ($nativos.Count -gt 0) {
    $motor = $nativos | Sort-Object { [version]$_.Version } -Descending | Select-Object -First 1
}
$pwsh7 = @($engines | Where-Object { $_.Tipo -eq 'PowerShell 7+' -and $_.Version })
$motorNota = ''
if ($motor) {
    Write-Log 'OK' ('Motor elegido: {0} {1} ({2} bits)' -f $motor.Tipo, $motor.Version, $motor.Bits)
    if ($pwsh7.Count -gt 0) { $motorNota = 'PowerShell 7 detectado pero no se usa (módulos de diagnóstico de Windows PowerShell).' ; Write-Log 'INFO' $motorNota }
} elseif ($pwsh7.Count -gt 0) {
    $motor = $pwsh7[0]
    $motorNota = 'No hay Windows PowerShell utilizable; se usará PowerShell 7 con funciones limitadas.'
    Write-Log 'WARN' ('Motor elegido: PowerShell 7 ({0}). {1}' -f $motor.Version, $motorNota)
} else {
    Write-Log 'FAIL' 'No se encontró ningún PowerShell utilizable'
}

$motorVersion = $null
if ($motor) { $motorVersion = [version]$motor.Version }

# ---------- 8. Funciones disponibles ----------
Write-Log 'INFO' '--- Funciones disponibles en esta versión de Windows ---'
$cmdletNames = 'Get-CimInstance', 'Get-WinEvent', 'Get-PnpDevice', 'Get-PhysicalDisk', 'Get-StorageReliabilityCounter',
               'Get-Volume', 'Get-NetAdapter', 'Get-MpComputerStatus', 'Get-BitLockerVolume', 'Get-Tpm'
$exeNames = 'powercfg.exe', 'sfc.exe', 'dism.exe', 'wevtutil.exe', 'manage-bde.exe', 'systeminfo.exe', 'netsh.exe', 'bcdedit.exe'
$caps = [ordered]@{}
$missing = @()
foreach ($n in ($cmdletNames + $exeNames)) {
    $has = [bool](Get-Command -Name $n -ErrorAction SilentlyContinue)
    $caps[$n] = $has
    if (-not $has) { $missing += $n }
}
if ($missing.Count -eq 0) {
    Write-Log 'OK' 'Están todas las funciones que usa el protocolo'
} else {
    Write-Log 'NA' ('No disponibles aquí (se usará alternativa o se marcará "no disponible"): ' + ($missing -join ', '))
}
$result.Capacidades = $caps

# ---------- 9. Herramientas portables ----------
Write-Log 'INFO' '--- Herramientas portables en la carpeta tools ---'
$archDir = 'x86'
if ($osBits -eq 64) { $archDir = 'x64' }
$toolList = @(
    @{ Nombre = 'smartctl';        Filtro = 'smartctl.exe';               Uso = 'SMART del disco' },
    @{ Nombre = 'DiskSpd';         Filtro = 'diskspd.exe';                Uso = 'Prueba de disco' },
    @{ Nombre = 'Autoruns (CLI)';  Filtro = 'autorunsc*.exe';             Uso = 'Programas de inicio' },
    @{ Nombre = 'FurMark 2';       Filtro = 'furmark.exe';                Uso = 'Estrés de GPU' },
    @{ Nombre = 'Prime95';         Filtro = 'prime95.exe';                Uso = 'Estrés de CPU y RAM' },
    @{ Nombre = 'LibreHardwareMonitorLib'; Filtro = 'LibreHardwareMonitorLib.dll'; Uso = 'Sensores de temperatura' },
    @{ Nombre = 'PawnIO'; Filtro = 'PawnIO_setup.exe'; Uso = 'Driver para leer la temperatura de CPU' },
    @{ Nombre = 'MemTest86'; Filtro = 'imageUSB.exe'; Uso = 'Prueba de RAM desde pendrive' },
    @{ Nombre = 'CPU-Z'; Filtro = 'cpuz_x*.exe'; Uso = 'Ficha técnica con el detalle de la RAM' }
)
$searchDirs = @((Join-Path $Root "tools\$archDir"), (Join-Path $Root 'tools\common'))
$toolsFound = [ordered]@{}
foreach ($t in $toolList) {
    $hit = $null
    foreach ($d in $searchDirs) {
        if (-not (Test-Path -Path $d)) { continue }
        $hit = Get-ChildItem -Path $d -Recurse -Filter $t.Filtro -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($hit) { break }
    }
    if ($hit) {
        $toolsFound[$t.Nombre] = $hit.FullName
        Write-Log 'OK' ('{0}: encontrado ({1})' -f $t.Nombre, $t.Uso)
    } else {
        $toolsFound[$t.Nombre] = $null
        Write-Log 'NA' ('{0}: no está en tools\{1} ni tools\common ({2})' -f $t.Nombre, $archDir, $t.Uso)
    }
}
$result.Herramientas = $toolsFound

$sensorMode = 'Solo frecuencia relativa por CIM (sin temperaturas)'
if ($toolsFound['LibreHardwareMonitorLib'] -and $netOk472) { $sensorMode = 'LibreHardwareMonitor (temperaturas, clocks, potencia)' }
elseif ($toolsFound['LibreHardwareMonitorLib'] -and -not $netOk472) { $sensorMode = 'Solo frecuencia relativa por CIM: .NET 4.7.2 no disponible para la librería de sensores' }
Write-Log 'INFO' "Modo de sensores: $sensorMode"

# ---------- 10. Seguridad que puede bloquear portables ----------
$sac = Invoke-Safe { (Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Policy' -ErrorAction Stop).VerifiedAndReputablePolicyState } $null
# Valor no documentado oficialmente: 0 = desactivado, 1 = activado, 2 = evaluación. A confirmar en un Windows 11 real.
if ($sac -eq 1 -or $sac -eq 2) {
    Write-Log 'WARN' 'Smart App Control parece activo: puede bloquear herramientas portables sin firmar'
} elseif ($sac -eq 0) {
    Write-Log 'OK' 'Smart App Control desactivado'
}
$result.SmartAppControl = $sac

# ---------- 11. Internet y winget ----------
Write-Log 'INFO' '--- Internet y winget ---'
$net = Test-Internet
if ($net) { Write-Log 'OK' 'Hay conexión a internet' } else { Write-Log 'NA' 'Sin conexión a internet (todo lo que pida internet se omite)' }

$wgPath = Get-WingetPath
$wgVer = $null
$wgNote = ''
if ($wgPath) {
    $r = Invoke-WingetSafe -Arguments '--version' -TimeoutSec 20
    if ($r.Ran -and $r.ExitCode -eq 0) {
        $wgVer = ([string]$r.Output).Trim()
    } else {
        $wgNote = $r.Note
        if (-not $wgNote) { $wgNote = 'winget respondió con error' }
    }
} else {
    $wgNote = 'winget no está instalado en este Windows'
}
$wingetUsable = [bool]$wgVer
$wingetOnline = ($wingetUsable -and $net)
if ($wingetOnline) {
    Write-Log 'OK' "winget disponible ($wgVer) y con internet: se puede usar de forma opcional"
} elseif ($wingetUsable) {
    Write-Log 'WARN' "winget disponible ($wgVer) pero sin internet: solo consultas locales"
} else {
    Write-Log 'NA' "winget no utilizable: $wgNote. El script sigue sin él."
}
$result.Winget = [ordered]@{ Ruta = $wgPath; Version = $wgVer; Utilizable = $wingetUsable; ConInternet = $wingetOnline; Nota = $wgNote }
$result.Internet = $net

# ---------- 12. Decisión de perfil ----------
Write-Log 'INFO' '--- Decisión ---'
$perfil = 'Completo'
$motivos = @()
if (-not $motor -or ($motorVersion -and $motorVersion.Major -lt 5)) {
    $perfil = 'Minimo'
    $motivos += 'No hay PowerShell 5.0 o superior utilizable'
} elseif (-not $isAdmin) {
    $perfil = 'Restringido'
    $motivos += 'Sin permisos de administrador'
} elseif ($langMode -ne 'FullLanguage') {
    $perfil = 'Restringido'
    $motivos += "Modo de lenguaje $langMode"
} else {
    if (-not $wmiOk) { $perfil = 'Compatible'; $motivos += 'WMI/CIM no responde' }
    if ($motorVersion -and $motorVersion -lt [version]'5.1') { $perfil = 'Compatible'; $motivos += 'PowerShell 5.0 (sin 5.1)' }
    if (-not $caps['Get-WinEvent'] -or -not $caps['Get-PnpDevice']) { $perfil = 'Compatible'; $motivos += 'Faltan cmdlets clave (Get-WinEvent o Get-PnpDevice)' }
}

$perfilTexto = switch ($perfil) {
    'Completo'    { 'Todas las pruebas con las funciones modernas de Windows' }
    'Compatible'  { 'Pruebas con alternativas clásicas donde falte algo (systeminfo, wevtutil, powercfg)' }
    'Restringido' { 'Solo lectura limitada: abrir de nuevo como administrador' }
    'Minimo'      { 'Solo herramientas de cmd (systeminfo y similares)' }
}
$colorPerfil = 'Yellow'
if ($perfil -eq 'Completo') { $colorPerfil = 'Green' } elseif ($perfil -eq 'Minimo') { $colorPerfil = 'Red' }
$nivelPerfil = 'WARN'
if ($perfil -eq 'Completo') { $nivelPerfil = 'OK' } elseif ($perfil -eq 'Minimo') { $nivelPerfil = 'FAIL' }
Write-Log $nivelPerfil ("PERFIL: {0} - {1}" -f $perfil, $perfilTexto)
foreach ($m in $motivos) { Write-Log 'INFO' "Motivo: $m" }

$result.Decision = [ordered]@{
    Perfil      = $perfil
    Motivos     = $motivos
    Motor       = $(if ($motor) { $motor.Path } else { $null })
    MotorTipo   = $(if ($motor) { $motor.Tipo } else { $null })
    MotorVersion = $(if ($motor) { $motor.Version } else { $null })
    MotorNota   = $motorNota
    Sensores    = $sensorMode
    UsarWinget  = $wingetOnline
    CarpetaX    = $archDir
}

# ---------- 13. Guardar resultados ----------
try {
    $result | ConvertTo-Json -Depth 6 | Out-File -FilePath (Join-Path $outDir 'entorno.json') -Encoding UTF8
} catch {
    Write-Log 'WARN' ('No se pudo guardar entorno.json: ' + $_.Exception.Message)
}

# Punteros para las próximas etapas (el lanzador los lee).
try {
    $motorPath = 'NONE'
    if ($motor) { $motorPath = $motor.Path }
    Set-Content -Path (Join-Path $reportsRoot 'ultimo_motor.txt') -Value $motorPath -Encoding ASCII
    Set-Content -Path (Join-Path $reportsRoot 'ultimo_perfil.txt') -Value $perfil -Encoding ASCII
    Copy-Item -Path (Join-Path $outDir 'entorno.json') -Destination (Join-Path $reportsRoot 'ultimo_entorno.json') -Force -ErrorAction SilentlyContinue
} catch { }

# ---------- 14. Resumen en palabras simples ----------
$herrOk = @($toolsFound.Values | Where-Object { $_ }).Count
$herrTotal = @($toolsFound.Keys).Count
$motorTxt = 'ninguno'
if ($motor) { $motorTxt = '{0} {1}' -f $motor.Tipo, $motor.Version }
Write-Host ''
Write-Log 'INFO' '=== EN RESUMEN ==='
Write-Log 'INFO' 'Esto fue SOLO una revisión de la PC: no se corrió ninguna prueba ni se cambió nada.'
Write-Log 'INFO' ("Esta PC: {0} {1}, {2} bits, edición {3}." -f $osName, $verLabel, $osBits, $editionId)
Write-Log 'INFO' ("Motor que se va a usar en las próximas etapas: {0}." -f $motorTxt)
Write-Log 'INFO' ("Herramientas portables encontradas: {0} de {1}." -f $herrOk, $herrTotal)
if ($wingetOnline) { Write-Log 'INFO' 'winget y internet disponibles (uso opcional).' } else { Write-Log 'INFO' 'winget o internet no disponibles: no hace falta, el script sigue sin ellos.' }
switch ($perfil) {
    'Completo'    { Write-Log 'OK'   'Veredicto: esta PC puede correr el protocolo completo.' }
    'Compatible'  { Write-Log 'WARN' 'Veredicto: se puede correr el protocolo, con alternativas donde falte algo.' }
    'Restringido' { Write-Log 'WARN' 'Veredicto: abrir de nuevo como administrador para poder revisar todo.' }
    'Minimo'      { Write-Log 'FAIL' 'Veredicto: solo se puede obtener información básica en esta PC.' }
}
Write-Host ''
Write-Log 'INFO' "Resultados guardados en: $outDir"
Write-Host ''
