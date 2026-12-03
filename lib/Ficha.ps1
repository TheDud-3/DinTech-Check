# Ficha.ps1 - Ficha técnica del equipo (procesador, placa, memorias, video, discos, pantallas...)
# Usa lo que trae Windows (CIM, registro) y, si está en tools, CPU-Z para el detalle de la RAM (SPD).
# Compatible con Windows PowerShell 5.0 o superior. Guardar siempre como UTF-8 con BOM.

function Get-TipoMemoriaTexto {
    param($T)
    $n = 0
    if ($T -ne $null) { [void][int]::TryParse([string]$T, [ref]$n) }
    $m = @{ 18 = 'DDR'; 20 = 'DDR'; 21 = 'DDR2'; 22 = 'DDR2 FB-DIMM'; 24 = 'DDR3'; 26 = 'DDR4'; 27 = 'LPDDR'; 28 = 'LPDDR2'; 29 = 'LPDDR3'; 30 = 'LPDDR4'; 34 = 'DDR5'; 35 = 'LPDDR5' }
    if ($m.ContainsKey($n)) { return $m[$n] }
    return 'tipo desconocido'
}

function Get-FormatoMemoriaTexto {
    param($F)
    $n = 0
    if ($F -ne $null) { [void][int]::TryParse([string]$F, [ref]$n) }
    $m = @{ 8 = 'DIMM'; 12 = 'SODIMM'; 13 = 'SRIMM'; 11 = 'RIMM'; 9 = 'SIMM'; 6 = 'Proprietario'; 5 = 'Soldada en placa' }
    if ($m.ContainsKey($n)) { return $m[$n] }
    return ''
}

function ConvertTo-TextoWmi {
    # Los datos de monitores vienen como arreglos de números (códigos de caracteres)
    param($Arr)
    if (-not $Arr) { return '' }
    $s = -join (@($Arr) | Where-Object { $_ -ne 0 } | ForEach-Object { [char][int]$_ })
    return $s.Trim()
}

function Get-VramPorAdaptador {
    # AdapterRAM de WMI se corta en 4 GB; el registro tiene el valor real.
    $out = @{}
    try {
        $cls = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}'
        foreach ($k in @(Get-ChildItem -Path $cls -ErrorAction SilentlyContinue)) {
            $p = Get-ItemProperty -Path $k.PSPath -ErrorAction SilentlyContinue
            if (-not $p -or -not $p.DriverDesc) { continue }
            $v = $p.'HardwareInformation.qwMemorySize'
            if ($v -eq $null) { $v = $p.'HardwareInformation.MemorySize' }
            if ($v -eq $null) { continue }
            $bytes = 0
            if ($v -is [byte[]]) {
                if ($v.Length -ge 8) { $bytes = [BitConverter]::ToUInt64($v, 0) } elseif ($v.Length -ge 4) { $bytes = [BitConverter]::ToUInt32($v, 0) }
            } else { $bytes = [double]$v }
            if ($bytes -gt 0) { $out[[string]$p.DriverDesc] = [double]$bytes }
        }
    } catch { }
    return $out
}

function Get-FichaTecnica {
    $f = [ordered]@{
        Resumen = ''
        Sistema = @(); Placa = @(); Procesador = @(); Memoria = @(); Video = @(); Almacenamiento = @(); Pantallas = @(); Red = @(); Audio = @()
    }
    $cs   = @(Get-CimSafe -ClassName 'Win32_ComputerSystem')
    $csp  = @(Get-CimSafe -ClassName 'Win32_ComputerSystemProduct')
    $bb   = @(Get-CimSafe -ClassName 'Win32_BaseBoard')
    $bios = @(Get-CimSafe -ClassName 'Win32_BIOS')
    $enc  = @(Get-CimSafe -ClassName 'Win32_SystemEnclosure')
    $cpu  = @(Get-CimSafe -ClassName 'Win32_Processor')
    $os   = @(Get-CimSafe -ClassName 'Win32_OperatingSystem')

    # ---- Sistema
    $tipoCaja = ''
    if ($enc.Count -gt 0 -and $enc[0].ChassisTypes) {
        $ct = [int]@($enc[0].ChassisTypes)[0]
        if (@(8, 9, 10, 11, 12, 14, 30, 31, 32) -contains $ct) { $tipoCaja = 'Notebook / portátil' }
        elseif (@(3, 4, 5, 6, 7, 13, 15, 16, 35, 36) -contains $ct) { $tipoCaja = 'PC de escritorio' }
        elseif ($ct -eq 1 -or $ct -eq 2) { $tipoCaja = 'Otro / sin especificar' }
        else { $tipoCaja = "Tipo de gabinete $ct" }
    }
    if ($cs.Count -gt 0) { $f.Sistema += ('Fabricante y modelo: {0} {1}' -f $cs[0].Manufacturer, $cs[0].Model) }
    if ($tipoCaja) { $f.Sistema += "Tipo: $tipoCaja" }
    if ($csp.Count -gt 0) {
        if ($csp[0].IdentifyingNumber) { $f.Sistema += ('Número de serie del equipo: {0}' -f $csp[0].IdentifyingNumber) }
        if ($csp[0].UUID) { $f.Sistema += ('UUID: {0}' -f $csp[0].UUID) }
    }
    if ($os.Count -gt 0) {
        $inst = ''
        if ($os[0].InstallDate) { try { $inst = $os[0].InstallDate.ToString('yyyy-MM-dd') } catch { } }
        $f.Sistema += ('Windows: {0} (versión {1}, {2}); instalado el {3}' -f $os[0].Caption, $os[0].Version, $os[0].OSArchitecture, $inst)
    }
    if ($script:Ctx.Env -and $script:Ctx.Env.Firmware) { $f.Sistema += ('Arranque: {0}; Secure Boot {1}' -f $script:Ctx.Env.Firmware.Modo, $script:Ctx.Env.Firmware.SecureBoot) }

    # ---- Placa madre y BIOS
    if ($bb.Count -gt 0) {
        $f.Placa += ('Placa madre: {0} {1} (revisión {2})' -f $bb[0].Manufacturer, $bb[0].Product, $bb[0].Version)
        if ($bb[0].SerialNumber -and [string]$bb[0].SerialNumber -notmatch 'To be filled|Default|None|0123456789') { $f.Placa += ('Serie de la placa: {0}' -f $bb[0].SerialNumber) }
    }
    if ($bios.Count -gt 0) {
        $fb = ''
        if ($bios[0].ReleaseDate) { try { $fb = $bios[0].ReleaseDate.ToString('yyyy-MM-dd') } catch { } }
        $f.Placa += ('BIOS: {0} versión {1} del {2}' -f $bios[0].Manufacturer, $bios[0].SMBIOSBIOSVersion, $fb)
    }

    # ---- Procesador
    $totalNuc = 0; $totalHil = 0
    foreach ($c in $cpu) {
        $nuc = [int]$c.NumberOfCores; $hil = [int]$c.NumberOfLogicalProcessors
        $totalNuc += $nuc; $totalHil += $hil
        $ghz = ''
        if ($c.MaxClockSpeed) { $ghz = ('{0:N2} GHz' -f ([double]$c.MaxClockSpeed / 1000)) }
        $f.Procesador += ('{0}: {1} núcleos / {2} hilos, frecuencia máxima informada {3}' -f ([string]$c.Name).Trim(), $nuc, $hil, $ghz)
        $l2 = ''; if ($c.L2CacheSize) { $l2 = ('L2 {0} KB' -f $c.L2CacheSize) }
        $l3 = ''; if ($c.L3CacheSize) { $l3 = ('L3 {0} KB' -f $c.L3CacheSize) }
        $f.Procesador += ('Zócalo: {0} | Caché: {1} {2} | Descripción: {3}' -f $c.SocketDesignation, $l2, $l3, $c.Description)
        if ($c.VirtualizationFirmwareEnabled -ne $null) { $f.Procesador += ('Virtualización en BIOS: {0}' -f $c.VirtualizationFirmwareEnabled) }
    }

    # ---- Memoria
    $mods = @(Get-CimSafe -ClassName 'Win32_PhysicalMemory')
    $arr  = @(Get-CimSafe -ClassName 'Win32_PhysicalMemoryArray')
    $totalGb = 0.0
    $tipoTxt = ''
    $velTxt = ''
    foreach ($m in $mods) {
        $gb = [math]::Round([double]$m.Capacity / 1GB, 1)
        $totalGb += $gb
        $tipo = Get-TipoMemoriaTexto $m.SMBIOSMemoryType
        if ($tipo -eq 'tipo desconocido') { $tipo = Get-TipoMemoriaTexto $m.MemoryType }
        if (-not $tipoTxt) { $tipoTxt = $tipo }
        $vel = ''
        if ($m.Speed) { $vel = ('{0} MT/s' -f $m.Speed); if (-not $velTxt) { $velTxt = [string]$m.Speed } }
        $conf = ''
        if ($m.ConfiguredClockSpeed) { $conf = ('; funcionando a {0}' -f $m.ConfiguredClockSpeed) }
        $volt = ''
        if ($m.ConfiguredVoltage) { $volt = ('; {0:N2} V' -f ([double]$m.ConfiguredVoltage / 1000)) }
        $ecc = ''
        if ($m.TotalWidth -and $m.DataWidth -and [int]$m.TotalWidth -gt [int]$m.DataWidth) { $ecc = '; con ECC' }
        $f.Memoria += ('{0} ({1}): {2} GB {3} {4} {5}{6}{7}{8} | {9} {10}' -f $m.DeviceLocator, $m.BankLabel, $gb, $tipo, (Get-FormatoMemoriaTexto $m.FormFactor), $vel, $conf, $volt, $ecc, ([string]$m.Manufacturer).Trim(), ([string]$m.PartNumber).Trim())
    }
    if ($mods.Count -gt 0) {
        $slots = ''
        $max = ''
        if ($arr.Count -gt 0) {
            if ($arr[0].MemoryDevices) { $slots = ('{0} ranuras en total' -f $arr[0].MemoryDevices) }
            $mk = $null
            if ($arr[0].MaxCapacityEx) { $mk = [double]$arr[0].MaxCapacityEx } elseif ($arr[0].MaxCapacity) { $mk = [double]$arr[0].MaxCapacity }
            if ($mk) { $max = ('capacidad máxima de la placa {0} GB' -f [math]::Round($mk / 1MB)) }
        }
        $extra = @($slots, $max | Where-Object { $_ }) -join ', '
        $tv = $tipoTxt; if ($velTxt) { $tv = ('{0} a {1} MT/s' -f $tipoTxt, $velTxt) }
        $f.Memoria = @(('Total instalado: {0} GB en {1} módulo(s) ({2}). {3}' -f $totalGb, $mods.Count, $tv, $extra).Trim()) + $f.Memoria
    } elseif ($cs.Count -gt 0 -and $cs[0].TotalPhysicalMemory) {
        $totalGb = [math]::Round([double]$cs[0].TotalPhysicalMemory / 1GB, 1)
        $f.Memoria += ('Total visible: {0} GB (Windows no informó el detalle de cada módulo)' -f $totalGb)
    }

    # ---- Video
    $vram = Get-VramPorAdaptador
    $gpuTxt = @()
    foreach ($g in @(Get-CimSafe -ClassName 'Win32_VideoController')) {
        $virt = ([string]$g.Name -match 'IDDCX|Virtual|Remote|Parsec|Citrix')
        $mem = ''
        $nombre = [string]$g.Name
        if ($vram.ContainsKey($nombre)) { $mem = ('{0:N1} GB de memoria de video' -f ($vram[$nombre] / 1GB)) }
        elseif ($g.AdapterRAM -and [double]$g.AdapterRAM -gt 0) { $mem = ('{0:N1} GB de memoria de video (WMI)' -f ([double]$g.AdapterRAM / 1GB)) }
        $dr = ''
        if ($g.DriverDate) { try { $dr = $g.DriverDate.ToString('yyyy-MM-dd') } catch { } }
        $etq = ''; if ($virt) { $etq = ' [adaptador virtual]' }
        $memTxt = ''; if ($mem) { $memTxt = $mem + '; ' }
        $f.Video += ('{0}{1}: {2}controlador {3} ({4})' -f $nombre, $etq, $memTxt, $g.DriverVersion, $dr)
        if (-not $virt) { $gpuTxt += $(if ($mem) { '{0} {1}' -f $nombre, ($mem -replace ' de memoria de video.*', '') } else { $nombre }) }
    }

    # ---- Almacenamiento
    $discos = @()
    try { $discos = @(Get-PhysicalDisk -ErrorAction Stop) } catch { $discos = @() }
    $dsTxt = @()
    if ($discos.Count -gt 0) {
        foreach ($d in $discos) {
            $gbd = [math]::Round([double]$d.Size / 1GB)
            $fw = ''
            try { if ($d.FirmwareVersion) { $fw = ('; firmware {0}' -f $d.FirmwareVersion) } } catch { }
            $f.Almacenamiento += ('{0}: {1} GB, {2}, {3}; serie {4}{5}; salud {6}' -f $d.FriendlyName, $gbd, $d.MediaType, $d.BusType, ([string]$d.SerialNumber).Trim(), $fw, $d.HealthStatus)
            if ([string]$d.BusType -ne 'USB') { $dsTxt += ('{0} GB {1}' -f $gbd, $d.MediaType) }
        }
    } else {
        foreach ($d in @(Get-CimSafe -ClassName 'Win32_DiskDrive')) {
            $gbd = [math]::Round([double]$d.Size / 1GB)
            $f.Almacenamiento += ('{0}: {1} GB, {2}; serie {3}; firmware {4}' -f $d.Model, $gbd, $d.InterfaceType, ([string]$d.SerialNumber).Trim(), $d.FirmwareRevision)
            if ([string]$d.InterfaceType -ne 'USB') { $dsTxt += ('{0} GB' -f $gbd) }
        }
    }

    # ---- Pantallas (EDID)
    foreach ($mn in @(Get-CimSafe -ClassName 'WmiMonitorID' -Namespace 'root/wmi')) {
        $fab = ConvertTo-TextoWmi $mn.ManufacturerName
        $mod = ConvertTo-TextoWmi $mn.UserFriendlyName
        if (-not $mod) { $mod = ConvertTo-TextoWmi $mn.ProductCodeID }
        $ser = ConvertTo-TextoWmi $mn.SerialNumberID
        $fecha = ''
        if ($mn.YearOfManufacture) { $fecha = ('; fabricado semana {0} de {1}' -f $mn.WeekOfManufacture, $mn.YearOfManufacture) }
        $f.Pantallas += ('{0} {1}; serie {2}{3}' -f $fab, $mod, $ser, $fecha)
    }
    foreach ($g in @(Get-CimSafe -ClassName 'Win32_VideoController')) {
        if ($g.CurrentHorizontalResolution -and $g.CurrentVerticalResolution) {
            $f.Pantallas += ('Resolución actual ({0}): {1}x{2} a {3} Hz' -f $g.Name, $g.CurrentHorizontalResolution, $g.CurrentVerticalResolution, $g.CurrentRefreshRate)
        }
    }

    # ---- Red y audio
    foreach ($a in @(Get-CimSafe -ClassName 'Win32_NetworkAdapter' -Filter 'PhysicalAdapter=True')) {
        $f.Red += ('{0}; MAC {1}' -f $a.Name, $a.MACAddress)
    }
    foreach ($s in @(Get-CimSafe -ClassName 'Win32_SoundDevice')) { $f.Audio += [string]$s.Name }

    # ---- Resumen en una línea (para publicar o pegar en un aviso)
    $partes = @()
    if ($cpu.Count -gt 0) { $partes += ('{0} ({1}N/{2}H)' -f ([string]$cpu[0].Name).Trim(), $totalNuc, $totalHil) }
    if ($bb.Count -gt 0) { $partes += ('placa {0} {1}' -f $bb[0].Manufacturer, $bb[0].Product) }
    if ($totalGb -gt 0) {
        $q = ''
        if ($mods.Count -gt 0) {
            $tv = $tipoTxt; if ($velTxt) { $tv = ('{0}-{1}' -f $tipoTxt, $velTxt) }
            $q = ('{0} en {1} módulo(s)' -f $tv, $mods.Count)
        }
        $partes += ('{0} GB RAM {1}' -f $totalGb, $q.Trim())
    }
    if ($gpuTxt.Count -gt 0) { $partes += ($gpuTxt -join ' + ') }
    if ($dsTxt.Count -gt 0) { $partes += ('discos: ' + ($dsTxt -join ' + ')) }
    $f.Resumen = ($partes -join ' | ')
    return $f
}

function Invoke-CpuzReporte {
    # Si CPU-Z está en tools genera su reporte de texto (incluye el SPD de cada módulo de RAM) y devuelve líneas clave.
    $r = @{ Archivo = ''; Lineas = @(); Motivo = '' }
    $ruta = $null
    if ($script:Ctx.Env -and $script:Ctx.Env.Herramientas) { $ruta = $script:Ctx.Env.Herramientas.'CPU-Z' }
    if (-not $ruta -or -not (Test-Path -LiteralPath $ruta)) { $r.Motivo = 'CPU-Z no está en tools (Preparar-Herramientas.bat lo baja).'; return $r }
    $dir = Split-Path -Path $ruta -Parent
    $exe = Join-Path $dir 'cpuz_x64.exe'
    if (-not [Environment]::Is64BitOperatingSystem -or -not (Test-Path -LiteralPath $exe)) { $exe = Join-Path $dir 'cpuz_x32.exe' }
    if (-not (Test-Path -LiteralPath $exe)) { $exe = $ruta }
    $base = Join-Path $script:Ctx.LogsDir 'cpuz_reporte'
    Write-Host '      generando el reporte de CPU-Z (módulos de RAM, placa, procesador)...' -ForegroundColor DarkGray
    $res = Invoke-ToolCapture -Exe $exe -Arguments ('-txt="{0}"' -f $base) -OutFile (Join-Path $script:Ctx.LogsDir 'cpuz_salida.txt') -TimeoutSec 120
    $cand = @(($base + '.txt'), (Join-Path $dir 'cpuz_reporte.txt'))
    foreach ($c in $cand) {
        if (Test-Path -LiteralPath $c) {
            if ($c -ne ($base + '.txt')) { try { Move-Item -LiteralPath $c -Destination ($base + '.txt') -Force } catch { } }
            if (Test-Path -LiteralPath ($base + '.txt')) { $r.Archivo = ($base + '.txt'); break }
        }
    }
    if (-not $r.Archivo) { $r.Motivo = 'CPU-Z no generó el reporte (¿antivirus o permisos?).'; return $r }
    $lineas = @(Get-Content -LiteralPath $r.Archivo -ErrorAction SilentlyContinue)
    $claves = 'Max bandwidth|Part number|Manufacturer|Module (size|format)|Memory (Type|Size|Frequency)|DRAM Frequency|JEDEC|XMP|EXPO|CAS#|RAS#|tRCD|tRP|tRAS|Command Rate|Chipset|Southbridge|Northbridge|Mainboard|Model|Revision|DIMM #|Serial number|Manufacturing date|Number of banks|Voltage'
    $sel = @($lineas | Where-Object { $_ -and $_.Trim() -and ($_ -match $claves) } | ForEach-Object { ($_ -replace '\s+', ' ').Trim() })
    $r.Lineas = @($sel | Select-Object -First 60)
    return $r
}

function Export-FichaTexto {
    param($Ficha, [string]$Ruta, $Cpuz = $null)
    $l = New-Object System.Collections.ArrayList
    [void]$l.Add('FICHA TÉCNICA DEL EQUIPO')
    [void]$l.Add(('Generada: {0}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm')))
    [void]$l.Add('')
    [void]$l.Add('RESUMEN'); [void]$l.Add($Ficha.Resumen); [void]$l.Add('')
    $nombres = [ordered]@{ Sistema = 'SISTEMA'; Placa = 'PLACA MADRE Y BIOS'; Procesador = 'PROCESADOR'; Memoria = 'MEMORIA RAM'; Video = 'VIDEO'; Almacenamiento = 'ALMACENAMIENTO'; Pantallas = 'PANTALLAS'; Red = 'RED'; Audio = 'AUDIO' }
    foreach ($k in $nombres.Keys) {
        $v = @($Ficha[$k])
        if ($v.Count -eq 0) { continue }
        [void]$l.Add($nombres[$k])
        foreach ($x in $v) { [void]$l.Add('  - ' + $x) }
        [void]$l.Add('')
    }
    if ($Cpuz -and $Cpuz.Lineas.Count -gt 0) {
        [void]$l.Add('DETALLE DE CPU-Z (SPD de la RAM, placa, procesador)')
        foreach ($x in $Cpuz.Lineas) { [void]$l.Add('  ' + $x) }
    }
    $utf8bom = New-Object System.Text.UTF8Encoding($true)
    [System.IO.File]::WriteAllText($Ruta, (($l -join "`r`n") + "`r`n"), $utf8bom)
}

function Test-Ficha {
    # Primera sección del reporte base
    $S = 'Ficha técnica del equipo'
    $c = @()
    $f = $script:Ctx.Ficha
    if (-not $f) { $f = Get-FichaTecnica; $script:Ctx.Ficha = $f }
    if ($f.Resumen) { $c += New-Check $S 'ficha.resumen' 'Resumen' 'INFO' $f.Resumen }
    $titulos = [ordered]@{ Sistema = 'Equipo y sistema'; Placa = 'Placa madre y BIOS'; Procesador = 'Procesador'; Memoria = 'Memoria RAM'; Video = 'Video'; Almacenamiento = 'Almacenamiento'; Pantallas = 'Pantallas'; Red = 'Red'; Audio = 'Audio' }
    foreach ($k in $titulos.Keys) {
        $v = @($f[$k])
        if ($v.Count -eq 0) { continue }
        $extra = @()
        if ($v.Count -gt 1) { $extra = @($v | Select-Object -Skip 1) }
        $c += New-Check $S ('ficha.' + $k.ToLower()) $titulos[$k] 'INFO' $v[0] $extra
    }
    $cz = Invoke-CpuzReporte
    if ($cz.Archivo) {
        $c += New-Check $S 'ficha.cpuz' 'CPU-Z (detalle de la RAM y la placa)' 'INFO' 'Reporte completo en logs\cpuz_reporte.txt. Líneas principales abajo.' $cz.Lineas
    } else {
        $c += New-Check $S 'ficha.cpuz' 'CPU-Z (detalle de la RAM y la placa)' 'NA' $cz.Motivo
    }
    if ($script:Ctx.IncluirMsinfo) {
        Write-Host '      guardando el inventario completo de Windows (msinfo32, hasta 2 minutos)...' -ForegroundColor DarkGray
        $ms = Join-Path $env:SystemRoot 'System32\msinfo32.exe'
        if (Test-Path -LiteralPath $ms) {
            $out = Join-Path $script:Ctx.LogsDir 'msinfo32.txt'
            $r = Invoke-ToolCapture -Exe $ms -Arguments ('/report "{0}"' -f $out) -OutFile (Join-Path $script:Ctx.LogsDir 'msinfo32_salida.txt') -TimeoutSec 180
            if (Test-Path -LiteralPath $out) { $c += New-Check $S 'ficha.msinfo' 'Inventario completo de Windows (msinfo32)' 'INFO' 'Guardado en logs\msinfo32.txt' }
            else { $c += New-Check $S 'ficha.msinfo' 'Inventario completo de Windows (msinfo32)' 'NA' 'No se pudo generar.' }
        }
    }
    try { Export-FichaTexto -Ficha $f -Ruta (Join-Path $script:Ctx.RunDir 'ficha_tecnica.txt') -Cpuz $cz } catch { }
    try { $f | ConvertTo-Json -Depth 4 | Out-File -FilePath (Join-Path $script:Ctx.RunDir 'ficha_tecnica.json') -Encoding UTF8 } catch { }
    return $c
}
