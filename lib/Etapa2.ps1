# Etapa2.ps1 - Pruebas de estrés: infraestructura (sensores, capturas, vigilancia, gráficos)
# EXIGE la PC: usar con el cargador conectado y vigilando que no se cubra la ventilación.
# Compatible con Windows PowerShell 5.0 o superior. Guardar siempre como UTF-8 con BOM.

# ---------- Modos de prueba (minutos por fase; el disco va en segundos) ----------
$script:ModosEstres = [ordered]@{
    '1' = @{ Id = 'Rapido';    Nombre = 'Rápido (día de entrega)';                        CpuMin = 5;  GpuMin = 5;  ComboMin = 5;  DiscoSeg = 0 }
    '2' = @{ Id = 'Estandar';  Nombre = 'Estándar';                                       CpuMin = 15; GpuMin = 20; ComboMin = 15; DiscoSeg = 300 }
    '3' = @{ Id = 'Extendido'; Nombre = 'Extendido (reparación de placa o falla intermitente)'; CpuMin = 30; GpuMin = 30; ComboMin = 30; DiscoSeg = 600 }
    '4' = @{ Id = 'Prueba';    Nombre = 'Prueba de humo (1 minuto por fase, para verificar que todo arranca)'; CpuMin = 1; GpuMin = 1; ComboMin = 1; DiscoSeg = 30 }
}

# ---------- Límites de temperatura en °C (aviso = WARN, corte = se frena la prueba) ----------
# GPU: la temperatura "general" (borde, sensor «GPU Core») y la del punto caliente (hotspot / junction) tienen límites muy distintos:
# el hotspot de una placa sana va 15-20 °C por encima de la general. Valores típicos de los fabricantes (AMD: junction máx. 110 °C); se ajustan acá.
$script:LimitesTemp = @{ CpuAviso = 90; CpuCorte = 97; GpuAviso = 85; GpuCorte = 95; GpuHotAviso = 100; GpuHotCorte = 109; GpuMemAviso = 95; GpuMemCorte = 105 }

# Resolución y suavizado de FurMark (más resolución y MSAA = más carga sobre la GPU)
$script:GpuMsaa = 4

function Test-TempValida {
    # Un sensor que informa 0 °C (o valores absurdos) no es un dato: es un sensor sin acceso al hardware.
    param($V)
    if ($V -eq $null) { return $false }
    return ([double]$V -gt 5 -and [double]$V -lt 150)
}

function Get-Escala {
    # Solo para pruebas internas del script: acorta los tiempos (1.0 = tiempos reales).
    if ($script:Ctx.Escala) { return [double]$script:Ctx.Escala }
    return 1.0
}

function Get-IntervaloMuestreo {
    if ($script:Ctx.IntervaloSeg) { return [int]$script:Ctx.IntervaloSeg }
    return 2
}

function ConvertTo-Num {
    # Convierte texto como "1.234,5 °C" o "87" a número (o $null).
    param($Valor)
    if ($Valor -eq $null) { return $null }
    $s = ([string]$Valor).Trim() -replace ',', '.'
    $s = $s -replace '[^0-9.\-]', ''
    if (-not $s) { return $null }
    $d = 0.0
    if ([double]::TryParse($s, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$d)) { return $d }
    return $null
}

function Format-Inv {
    param([double]$N, [string]$Fmt = '0.#')
    return $N.ToString($Fmt, [System.Globalization.CultureInfo]::InvariantCulture)
}

function Stop-Proc {
    param($P)
    if (-not $P) { return }
    try { if (-not $P.HasExited) { $P.Kill() } } catch { }
    try { & taskkill.exe /PID $P.Id /T /F 2>&1 | Out-Null } catch { }
}

# =====================================================================================================
# SENSORES (LibreHardwareMonitor + respaldo por CIM)
# =====================================================================================================
function Start-SensoresLhm {
    $s = New-Object psobject -Property @{ Computer = $null; Disponible = $false; Motivo = ''; CpuTemp = $false; GpuTemp = $false; PawnIO = $false }
    $dll = $null
    if ($script:Ctx.Env -and $script:Ctx.Env.Herramientas) { $dll = $script:Ctx.Env.Herramientas.LibreHardwareMonitorLib }
    if (-not $dll -or -not (Test-Path -LiteralPath $dll)) {
        $s.Motivo = 'La librería de sensores (LibreHardwareMonitor) no está en tools\common.'
        return $s
    }
    try {
        $dir = Split-Path -Path $dll -Parent
        foreach ($f in @(Get-ChildItem -Path $dir -Filter '*.dll' -ErrorAction SilentlyContinue)) {
            try { [void][System.Reflection.Assembly]::LoadFrom($f.FullName) } catch { }
        }
        # Driver instalado pero detenido: se intenta arrancarlo antes de abrir los sensores
        $arrPaw = $null
        if ((Test-PawnioInstalado) -and -not (Test-PawnioCorriendo)) { $arrPaw = Start-PawnioServicio }
        $comp = New-Object LibreHardwareMonitor.Hardware.Computer
        $comp.IsCpuEnabled = $true
        $comp.IsGpuEnabled = $true
        $comp.Open()
        $s.Computer = $comp
        $s.Disponible = $true
        # Dos lecturas de calentamiento para ver qué sensores responden de verdad
        [void](Read-Sensores $s)
        Start-Sleep -Milliseconds 700
        $t = Read-Sensores $s
        if (Test-TempValida $t.CpuTemp) { $s.CpuTemp = $true }
        if ((Test-TempValida $t.GpuTemp) -or (Test-TempValida $t.GpuTempHot) -or (Test-TempValida $t.GpuTempMem)) { $s.GpuTemp = $true }
        $paw = @(Get-CimSafe -ClassName 'Win32_SystemDriver' -Filter "Name LIKE 'PawnIO%'")
        $s.PawnIO = ($paw.Count -gt 0)
        # Volcado de todos los sensores detectados (sirve para diagnosticar)
        try {
            $vol = @()
            foreach ($hw in $comp.Hardware) {
                $todos = @($hw.Sensors)
                foreach ($sub in $hw.SubHardware) { $todos += @($sub.Sensors) }
                foreach ($sn in $todos) { $vol += ('{0} | {1} | {2} | {3}' -f $hw.HardwareType, $hw.Name, $sn.SensorType, ('{0} = {1}' -f $sn.Name, $sn.Value)) }
            }
            if ($script:Ctx.LogsDir) { Set-Content -Path (Join-Path $script:Ctx.LogsDir 'sensores_detectados.txt') -Value $vol -Encoding UTF8 }
        } catch { }
        if (-not $s.CpuTemp) {
            $s.Motivo = 'No se obtuvo una temperatura de CPU válida (el sensor informa 0 °C o nada). '
            $pe = ''
            if ($script:Ctx.Estres -and $script:Ctx.Estres.PawnioEstado) { $pe = [string]$script:Ctx.Estres.PawnioEstado }
            switch ($pe) {
                'nosoportado' { $s.Motivo += 'El driver PawnIO no funciona en este Windows (hace falta Windows 10 1809 o superior de 64 bits). ' }
                'rechazado'   { $s.Motivo += 'No se instaló el driver PawnIO (se rechazó o config.json dice «nunca»). ' }
                'sinsetup'    { $s.Motivo += 'Falta el instalador de PawnIO en tools\common\PawnIO (ejecutar Preparar-Herramientas.bat). ' }
                'reiniciar'   { $s.Motivo += 'El driver PawnIO pide reiniciar la PC: reiniciá y repetí la prueba. ' }
                'fallo'       { $s.Motivo += 'No se pudo instalar el driver PawnIO (ver logs\pawnio_instalacion.txt). ' }
                default {
                    if ($s.PawnIO) {
                        $dg = Get-PawnioDiagnostico -IntentarArrancar $false
                        $s.Motivo += 'El driver PawnIO está instalado pero el sensor no entrega datos. ' + $dg.Causa + ' '
                        if ($arrPaw -and $arrPaw.Codigo -ne $null -and $arrPaw.Codigo -ne 0 -and $arrPaw.Codigo -ne 1056) { $s.Motivo += ('(Al arrancarlo: {0}.) ' -f $arrPaw.Texto) }
                        $s.Motivo += 'Ver logs\pawnio_diagnostico.txt. '
                    }
                    else { $s.Motivo += 'El driver PawnIO no está instalado. ' }
                }
            }
            $s.Motivo += 'Detalle en logs\sensores_detectados.txt.'
        }
    } catch {
        $s.Disponible = $false
        $s.Motivo = 'No se pudo iniciar la librería de sensores: ' + $_.Exception.Message
    }
    return $s
}

function Read-TempAcpi {
    # Respaldo cuando el sensor de la CPU no entrega datos: zonas térmicas ACPI del BIOS (requiere administrador).
    # Es una temperatura APROXIMADA: según el fabricante es la zona de la placa o de la CPU, y algunos equipos informan un valor fijo.
    $vals = @()
    try {
        foreach ($z in @(Get-CimInstance -Namespace 'root/wmi' -ClassName 'MSAcpi_ThermalZoneTemperature' -OperationTimeoutSec 10 -ErrorAction Stop)) {
            if ($z.CurrentTemperature -ne $null) {
                $c = [double]$z.CurrentTemperature / 10 - 273.15
                if (Test-TempValida $c) { $vals += $c }
            }
        }
    } catch { }
    if ($vals.Count -eq 0) {
        try {
            foreach ($z in @(Get-CimInstance -ClassName 'Win32_PerfFormattedData_Counters_ThermalZoneInformation' -OperationTimeoutSec 10 -ErrorAction Stop)) {
                if ($z.Temperature -ne $null) {
                    $c = [double]$z.Temperature - 273.15
                    if (Test-TempValida $c) { $vals += $c }
                }
            }
        } catch { }
    }
    if ($vals.Count -eq 0) { return $null }
    return [math]::Round((($vals | Measure-Object -Maximum).Maximum), 1)
}

function Start-Sensores {
    # LibreHardwareMonitor (con PawnIO) y, si no hay temperatura de CPU, se deja disponible el respaldo ACPI (aproximada).
    $s = Start-SensoresLhm
    $acp = $null
    if (-not $s.CpuTemp) { $acp = Read-TempAcpi }
    $s | Add-Member -NotePropertyName Acpi -NotePropertyValue ($acp -ne $null) -Force
    if ($acp -ne $null -and -not $s.CpuTemp) {
        $s.Motivo = ('{0} Respaldo: temperatura ACPI del BIOS (aproximada; ahora {1} °C).' -f $s.Motivo, [math]::Round($acp)).Trim()
        Write-Log 'INFO' ('Sin temperatura de CPU del sensor: se usa ACPI como respaldo (aproximada, {0} °C ahora).' -f [math]::Round($acp))
    } elseif (-not $s.CpuTemp) {
        Write-Log 'INFO' 'Sin temperatura de CPU del sensor ni de ACPI: la temperatura de CPU queda como no disponible (NA).'
    }
    return $s
}

function Stop-Sensores {
    param($S)
    try { if ($S -and $S.Computer) { $S.Computer.Close() } } catch { }
}

function Read-Sensores {
    param($S)
    $r = @{ CpuTemp = $null; CpuClock = $null; CpuLoad = $null; CpuPower = $null; GpuTemp = $null; GpuTempHot = $null; GpuTempMem = $null; GpuLoad = $null; GpuClock = $null; GpuPower = $null }
    if (-not $S -or -not $S.Disponible -or -not $S.Computer) { return $r }
    try {
        $cpuPkg = $null
        $cpuCores = @()
        $clocks = @()
        foreach ($hw in $S.Computer.Hardware) {
            $hw.Update()
            $tipo = [string]$hw.HardwareType
            $todos = @($hw.Sensors)
            foreach ($sub in $hw.SubHardware) { $sub.Update(); $todos += @($sub.Sensors) }
            foreach ($sn in $todos) {
                if ($sn.Value -eq $null) { continue }
                $v = [double]$sn.Value
                $st = [string]$sn.SensorType
                $nm = [string]$sn.Name
                if ($tipo -eq 'Cpu') {
                    if ($st -eq 'Temperature') {
                        if (Test-TempValida $v) { if ($nm -match 'Package|Tctl|Tdie|CPU Total') { $cpuPkg = $v } else { $cpuCores += $v } }
                    } elseif ($st -eq 'Clock') {
                        if ($nm -match '^(CPU )?Core') { $clocks += $v }
                    } elseif ($st -eq 'Load') {
                        if ($nm -match 'CPU Total') { $r.CpuLoad = $v }
                    } elseif ($st -eq 'Power') {
                        if ($nm -match 'Package') { $r.CpuPower = $v }
                    }
                } elseif ($tipo -like 'Gpu*') {
                    if ($st -eq 'Temperature') {
                        if (Test-TempValida $v) {
                            # memoria, punto caliente (hotspot / junction / reguladores) y general («GPU Core»): cada uno con su límite
                            if ($nm -match 'Memory|VRAM|HBM') { if ($r.GpuTempMem -eq $null -or $v -gt $r.GpuTempMem) { $r.GpuTempMem = $v } }
                            elseif ($nm -match 'Hot ?Spot|Junction|\bVR\b|VRM') { if ($r.GpuTempHot -eq $null -or $v -gt $r.GpuTempHot) { $r.GpuTempHot = $v } }
                            elseif ($r.GpuTemp -eq $null -or $v -gt $r.GpuTemp) { $r.GpuTemp = $v }
                        }
                    } elseif ($st -eq 'Load') {
                        if ($nm -match 'GPU Core') { if ($r.GpuLoad -eq $null -or $v -gt $r.GpuLoad) { $r.GpuLoad = $v } }
                    } elseif ($st -eq 'Clock') {
                        if ($nm -match 'GPU Core') { if ($r.GpuClock -eq $null -or $v -gt $r.GpuClock) { $r.GpuClock = $v } }
                    } elseif ($st -eq 'Power') {
                        if ($r.GpuPower -eq $null -or $v -gt $r.GpuPower) { $r.GpuPower = $v }
                    }
                }
            }
        }
        if ($cpuPkg -ne $null) { $r.CpuTemp = $cpuPkg } elseif ($cpuCores.Count -gt 0) { $r.CpuTemp = ($cpuCores | Measure-Object -Maximum).Maximum }
        if ($clocks.Count -gt 0) { $r.CpuClock = [math]::Round((($clocks | Measure-Object -Average).Average), 0) }
    } catch { }
    return $r
}

function Read-Muestra {
    param([string]$Fase, [double]$Seg, [bool]$Gpu3d = $false)
    $e = Read-Sensores $script:Ctx.Estres.Sensores
    $acpi = $null
    $sn0 = $script:Ctx.Estres.Sensores
    if ($e.CpuTemp -eq $null -and $sn0 -and $sn0.Acpi) {
        $acpi = Read-TempAcpi
        if ($acpi -ne $null) {
            if ($script:Ctx.Estres.AcpiPrimero -eq $null) { $script:Ctx.Estres.AcpiPrimero = $acpi }
            elseif ([math]::Abs($acpi - [double]$script:Ctx.Estres.AcpiPrimero) -ge 1) { $script:Ctx.Estres.AcpiVario = $true }
        }
    }
    $perf = @(Get-CimSafe -ClassName 'Win32_PerfFormattedData_Counters_ProcessorInformation' -Filter "Name='_Total'")
    $cpuw = @(Get-CimSafe -ClassName 'Win32_PerfFormattedData_PerfOS_Processor' -Filter "Name='_Total'")
    $perfPct = $null
    if ($perf.Count -gt 0 -and $perf[0].PercentProcessorPerformance -ne $null) { $perfPct = [double]$perf[0].PercentProcessorPerformance }
    # Frecuencia efectiva = frecuencia nominal x % de rendimiento (contadores Processor Information)
    $effMHz = $null
    if ($perf.Count -gt 0 -and $perfPct -ne $null -and $perfPct -gt 0 -and $perf[0].ProcessorFrequency -ne $null -and [double]$perf[0].ProcessorFrequency -gt 0) {
        $effMHz = [math]::Round([double]$perf[0].ProcessorFrequency * $perfPct / 100, 0)
    }
    $g3d = $null
    if ($Gpu3d) { $g3d = Get-Gpu3dPct }
    $loadW = $null
    if ($cpuw.Count -gt 0 -and $cpuw[0].PercentProcessorTime -ne $null) { $loadW = [double]$cpuw[0].PercentProcessorTime }
    $row = New-Object psobject -Property @{
        Fase = $Fase; Seg = [math]::Round($Seg, 1); Hora = (Get-Date -Format 'HH:mm:ss')
        CpuTemp = $e.CpuTemp; CpuTempAcpi = $acpi; CpuClock = $e.CpuClock; CpuLoad = $e.CpuLoad; CpuPower = $e.CpuPower
        GpuTemp = $e.GpuTemp; GpuTempHot = $e.GpuTempHot; GpuTempMem = $e.GpuTempMem; GpuLoad = $e.GpuLoad; GpuClock = $e.GpuClock; GpuPower = $e.GpuPower
        CpuPerfPct = $perfPct; CpuLoadWmi = $loadW; CpuEffMHz = $effMHz; Gpu3dPct = $g3d
    }
    [void]$script:Ctx.Estres.Muestras.Add($row)
    try {
        $cols = 'Fase', 'Seg', 'Hora', 'CpuTemp', 'CpuTempAcpi', 'CpuClock', 'CpuLoad', 'CpuPower', 'GpuTemp', 'GpuTempHot', 'GpuTempMem', 'GpuLoad', 'GpuClock', 'GpuPower', 'CpuPerfPct', 'CpuLoadWmi', 'CpuEffMHz', 'Gpu3dPct'
        $lines = @($row | Select-Object $cols | ConvertTo-Csv -NoTypeInformation)
        $csv = $script:Ctx.Estres.CsvSensores
        if (-not (Test-Path -LiteralPath $csv)) { Set-Content -Path $csv -Value $lines[0] -Encoding UTF8 }
        Add-Content -Path $csv -Value $lines[1] -Encoding UTF8
    } catch { }
    return $row
}

# =====================================================================================================
# CAPTURAS DE PANTALLA
# =====================================================================================================
function Show-HerramientasAlFrente {
    # Para que la captura muestre la herramienta de estrés y no lo que haya abierto encima (navegador, etc.).
    param($Procesos, [bool]$Minimizar = $false)
    $sh = $null
    try {
        if ($Minimizar) {
            $sh = New-Object -ComObject Shell.Application
            $sh.MinimizeAll()
            Start-Sleep -Milliseconds 800
        }
        $ws = New-Object -ComObject WScript.Shell
        foreach ($p in @($Procesos)) {
            try {
                if (-not $p.Proc.HasExited) { [void]$ws.AppActivate([int]$p.Proc.Id); Start-Sleep -Milliseconds 700 }
            } catch { }
        }
    } catch { }
    return $sh
}

function Save-Captura {
    param([string]$Nombre, $Procesos = @(), [bool]$Minimizar = $false)
    $sh = $null
    try {
        $sh = Show-HerramientasAlFrente -Procesos $Procesos -Minimizar $Minimizar
        Add-Type -AssemblyName System.Windows.Forms
        Add-Type -AssemblyName System.Drawing
        $b = [System.Windows.Forms.SystemInformation]::VirtualScreen
        if ($b.Width -le 0 -or $b.Height -le 0) { return $null }
        $bmp = New-Object System.Drawing.Bitmap($b.Width, $b.Height)
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        $g.CopyFromScreen($b.Left, $b.Top, 0, 0, $bmp.Size)
        $g.Dispose()
        $dir = $script:Ctx.Estres.DirCapturas
        $file = Join-Path $dir ($Nombre + '.png')
        $bmp.Save($file, [System.Drawing.Imaging.ImageFormat]::Png)
        $bmp.Dispose()
        [void]$script:Ctx.Estres.Capturas.Add(@{ Titulo = $Nombre; Archivo = $file })
        return $file
    } catch { return $null }
    finally { try { if ($sh) { $sh.UndoMinimizeALL() } } catch { } }
}

# =====================================================================================================
# GPU: CLASE (integrada o dedicada), USO 3D Y CIERRES DE HERRAMIENTAS
# =====================================================================================================
function Get-GpuInfo {
    # Clasifica los adaptadores de video reales (descarta los virtuales) en integrada o dedicada.
    $lista = @()
    foreach ($v in @(Get-CimSafe -ClassName 'Win32_VideoController')) {
        $n = [string]$v.Name
        if (-not $n) { continue }
        if ($n -match 'IDDCX|Virtual|Remote|Parsec|Citrix|Mirage|DisplayLink|Basic Render|Basic Display|Hyper-V|VMware|VirtualBox|Luminon|Indirect|Iddsample') { continue }
        $clase = 'desconocida'
        if ($n -match 'NVIDIA|GeForce|Quadro|Tesla|RTX|GTX') {
            $clase = 'dedicada'
        } elseif ($n -match 'Intel') {
            if ($n -match '\bArc\b') { $clase = 'dedicada' }
            elseif ($n -match 'HD Graphics|UHD Graphics|Iris|Intel\(R\) Graphics|GMA') { $clase = 'integrada' }
        } elseif ($n -match 'AMD|ATI|Radeon') {
            if ($n -match 'Radeon\(TM\) Graphics|Radeon Graphics|Vega \d+ Graphics|Radeon\(TM\) R[2-9] Graphics|Radeon R[2-9] Graphics|Radeon\(TM\) \d{3,4}M|Radeon \d{3,4}M\b|Ryzen') { $clase = 'integrada' }
            else { $clase = 'dedicada' }
        }
        $lista += New-Object psobject -Property @{ Nombre = $n; Clase = $clase }
    }
    $g = 'desconocida'
    if (@($lista | Where-Object { $_.Clase -eq 'dedicada' }).Count -gt 0) { $g = 'dedicada' }
    elseif (@($lista | Where-Object { $_.Clase -eq 'integrada' }).Count -gt 0) { $g = 'integrada' }
    $txt = 'No se detectó un adaptador de video real'
    if ($lista.Count -gt 0) { $txt = (@($lista | ForEach-Object { '{0} ({1})' -f $_.Nombre, $_.Clase }) -join ' | ') }
    return (New-Object psobject -Property @{ Adaptadores = $lista; Clase = $g; Texto = $txt })
}

function Get-Gpu3dPct {
    # Uso del motor 3D de la GPU por los contadores «GPU Engine» de Windows 10/11 (máximo entre adaptadores). $null si no hay contador.
    $rows = @(Get-CimSafe -ClassName 'Win32_PerfFormattedData_GPUPerformanceCounters_GPUEngine' | Where-Object { [string]$_.Name -match 'engtype_3D' })
    if ($rows.Count -eq 0) { return $null }
    $g = @{}
    foreach ($r in $rows) {
        $k = 'x'
        if ([string]$r.Name -match 'luid_(0x[0-9A-Fa-f]+_0x[0-9A-Fa-f]+)_phys_(\d+)') { $k = $matches[1] + '_' + $matches[2] }
        $v = 0.0
        if ($r.UtilizationPercentage -ne $null) { $v = [double]$r.UtilizationPercentage }
        if ($g.ContainsKey($k)) { $g[$k] += $v } else { $g[$k] = $v }
    }
    $mx = ($g.Values | Measure-Object -Maximum).Maximum
    return [math]::Round([math]::Min(100.0, [double]$mx), 1)
}

function Get-UsoGpu {
    # ¿La herramienta cargó de verdad la GPU? Promedio de uso 3D (o del sensor, o del registro de FurMark) sin los primeros 15 s.
    param([string]$Fase, $GpuCsv = $null)
    $st = $script:Ctx.Estres
    $ini = 0.0
    $f = @($st.Fases | Where-Object { $_.Nombre -eq $Fase } | Select-Object -Last 1)
    if ($f.Count -gt 0) { $ini = [double]$f[0].Ini }
    $res = New-Object psobject -Property @{ Prom = $null; Fuente = ''; NoCargo = $false }
    foreach ($par in @(@('Gpu3dPct', 'contadores de Windows (GPU Engine 3D)'), @('GpuLoad', 'sensor de la GPU'))) {
        $prop = [string]$par[0]
        $m = @($st.Muestras | Where-Object { $_.Fase -eq $Fase -and $_.$prop -ne $null -and $_.Seg -ge ($ini + 15) })
        if ($m.Count -lt 3) { $m = @($st.Muestras | Where-Object { $_.Fase -eq $Fase -and $_.$prop -ne $null }) }
        if ($m.Count -ge 2) {
            $res.Prom = [math]::Round((($m | ForEach-Object { [double]$_.$prop } | Measure-Object -Average).Average), 0)
            $res.Fuente = [string]$par[1]
            break
        }
    }
    if ($res.Prom -eq $null -and $GpuCsv -and $GpuCsv.CargaAvg -ne $null) {
        $res.Prom = [math]::Round([double]$GpuCsv.CargaAvg, 0)
        $res.Fuente = 'registro de FurMark'
    }
    if ($res.Prom -ne $null -and $res.Prom -lt 20) { $res.NoCargo = $true }
    return $res
}

function ConvertTo-CodigoSalida {
    # Código de salida con signo (int32) a número sin signo: -1073741819 pasa a 3221225477 (0xC0000005).
    param($Code)
    if ($Code -eq $null) { return $null }
    try { return [BitConverter]::ToUInt32([BitConverter]::GetBytes([int32]$Code), 0) } catch { return $null }
}

function Get-ClasifCierre {
    # Una herramienta que se cierra sola solo es falla si hay evidencia que lo corrobore:
    #   - código de salida NTSTATUS mayor o igual a 0xC0000000 (salvo 0xC000013A = Ctrl+C), o
    #   - eventos de Windows en la ventana de la prueba (Display 4101, driver de video, WHEA).
    param([string]$Nombre, [datetime]$Desde, [datetime]$Hasta, $Codigo, [bool]$Gpu = $false)
    $ev = @()
    $legibles = $true
    $hex = ''
    $noArranco = $false
    $u = ConvertTo-CodigoSalida $Codigo
    if ($u -ne $null) {
        $hex = '0x{0:X8}' -f $u
        if ($u -ge 3221225472 -and $u -ne 3221225786) {
            # Paso 10: un código NTSTATUS solo cuenta como falla si el proceso ya había trabajado (10 s o más)
            $trab = ($Hasta - $Desde).TotalSeconds
            if ($trab -ge 10) { $ev += ('Código de salida de {0}: {1} (error de Windows, NTSTATUS) después de {2} s de trabajo' -f $Nombre, $hex, [math]::Round($trab)) }
            else { $noArranco = $true }
        }
    }
    $rd = Get-EventsRead @{ LogName = 'System'; StartTime = $Desde.AddSeconds(-5); EndTime = $Hasta.AddSeconds(30) }
    if (-not $rd.Ok) {
        $legibles = $false
    } else {
        foreach ($e in @($rd.Events)) {
            $p = [string]$e.ProviderName
            $video = $false
            if ($Gpu) {
                if ($p -eq 'Display' -and $e.Id -eq 4101) { $video = $true }
                elseif ($p -match '^(nvlddmkm|amdkmdag|amdkmdap|amdwddmg|igfx|igfxn|igfxm)$' -and $e.Level -le 3) { $video = $true }
            }
            if ($video -or $p -eq 'Microsoft-Windows-WHEA-Logger') {
                $m = ([string]$e.Message) -replace '\s+', ' '
                if ($m.Length -gt 120) { $m = $m.Substring(0, 120) + '...' }
                $ev += ('{0} | {1} id {2} | {3}' -f $e.TimeCreated.ToString('HH:mm:ss'), $p, $e.Id, $m)
            }
        }
    }
    return (New-Object psobject -Property @{ Fallo = ($ev.Count -gt 0); Evidencia = $ev; EventosLegibles = $legibles; Codigo = $hex; NoArranco = $noArranco })
}

function Get-FuenteTemp {
    # De dónde sale la temperatura que se muestra (siempre se informa).
    param([string]$Que)
    $sens = $script:Ctx.Estres.Sensores
    if (-not $sens -or -not $sens.Disponible) { return 'ninguna' }
    if ($sens.PSObject.Properties['FuenteCpu'] -and $sens.FuenteCpu -and $Que -eq 'Cpu') { return [string]$sens.FuenteCpu }
    if ($Que -eq 'Cpu' -and $sens.PawnIO) { return 'LibreHardwareMonitor con el driver PawnIO' }
    return 'LibreHardwareMonitor'
}

# =====================================================================================================
# EVENTOS DURANTE UNA FASE
# =====================================================================================================
function Get-EventosDesde {
    param([datetime]$Desde)
    $spec = @(
        @{ N = 'Errores de hardware (WHEA)';               Nivel = 'FAIL'; F = @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WHEA-Logger' } },
        @{ N = 'Controlador de video sin respuesta (4101)'; Nivel = 'FAIL'; F = @{ LogName = 'System'; ProviderName = 'Display'; Id = 4101 } },
        @{ N = 'Errores graves de disco (7 y 11)';         Nivel = 'FAIL'; F = @{ LogName = 'System'; ProviderName = 'disk'; Id = 7, 11 } },
        @{ N = 'Corrupción del sistema de archivos (55)';  Nivel = 'FAIL'; F = @{ LogName = 'System'; ProviderName = 'Ntfs'; Id = 55 } },
        @{ N = 'Pantallazo azul (1001)';                   Nivel = 'FAIL'; F = @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WER-SystemErrorReporting'; Id = 1001 } },
        @{ N = 'Reintentos de disco (51 y 153)';           Nivel = 'WARN'; F = @{ LogName = 'System'; ProviderName = 'disk'; Id = 51, 153 } }
    )
    $out = @()
    $script:EventosNoLeidos = 0
    foreach ($s in $spec) {
        $f = $s.F.Clone()
        $f.StartTime = $Desde
        $rd = Get-EventsRead $f
        if (-not $rd.Ok) { $script:EventosNoLeidos++ }
        $ev = @($rd.Events)
        if ($ev.Count -gt 0) {
            $m = ([string]$ev[0].Message) -replace '\s+', ' '
            if ($m.Length -gt 140) { $m = $m.Substring(0, 140) + '...' }
            $out += @{ Nombre = $s.N; Nivel = $s.Nivel; Cantidad = $ev.Count; Ejemplo = $m }
        }
    }
    return $out
}

function New-CheckEventos {
    param([string]$Seccion, [string]$Id, [datetime]$Desde)
    $hall = @(Get-EventosDesde -Desde $Desde)
    if ($hall.Count -eq 0 -and $script:EventosNoLeidos -gt 0) {
        return (New-Check $Seccion $Id 'Eventos de Windows durante la prueba' 'NA' 'No se pudo leer el registro de eventos: no se sabe si hubo errores durante la prueba.')
    }
    if ($hall.Count -eq 0) {
        return (New-Check $Seccion $Id 'Eventos de Windows durante la prueba' 'OK' 'Sin errores de hardware, de video ni de disco durante la prueba')
    }
    $peor = 'WARN'
    foreach ($h in $hall) { if ($h.Nivel -eq 'FAIL') { $peor = 'FAIL' } }
    $extra = @($hall | ForEach-Object { '{0}: {1} evento(s). Ej.: {2}' -f $_.Nombre, $_.Cantidad, $_.Ejemplo })
    return (New-Check $Seccion $Id 'Eventos de Windows durante la prueba' $peor ("{0} tipo(s) de evento aparecieron durante la prueba" -f $hall.Count) $extra)
}

# =====================================================================================================
# VIGILANCIA DE UNA FASE
# =====================================================================================================
function Watch-Fase {
    # Mientras corren las herramientas: muestrea sensores, vigila límites, saca capturas y detecta cierres inesperados.
    #   Procesos: lista de @{ Nombre; Proc; Persistente (debe seguir vivo); SalidaPropia (termina solo) }
    param(
        [string]$Fase,
        [int]$DuracionSeg,
        $Procesos = @(),
        [bool]$UsaCpu = $true,
        [bool]$UsaGpu = $false,
        [bool]$SeguirSiTerminaPropia = $false,
        [bool]$Capturas = $true
    )
    $st = $script:Ctx.Estres
    $res = New-Object psobject -Property @{
        Fase = $Fase; Inicio = (Get-Date); Fin = $null; Abortada = $false; Motivo = ''
        SegReales = 0; CargaBaja = $false; CargaPromedio = $null; TerminoPronto = @(); PorTemperatura = $false; PorCierre = $false; CerroSolo = @()
    }
    $t0 = Get-Date
    $tTest0 = $st.Inicio
    $intervalo = Get-IntervaloMuestreo
    $hayPropia = (@($Procesos | Where-Object { $_.SalidaPropia }).Count -gt 0)
    $limite = $DuracionSeg
    if ($hayPropia) { $limite = $DuracionSeg + 45 }
    $capFracs = @(0.12, 0.5, 0.9)
    $capHechas = @{}
    $excCpu = 0
    $excGpu = 0
    $excGpuH = 0
    $excGpuM = 0
    $ultimoMsg = -999.0
    $L = $script:LimitesTemp

    while ($true) {
        $ciclo = Get-Date
        $el = ($ciclo - $t0).TotalSeconds
        if ($el -ge $limite) { break }
        if (-not $hayPropia -and $el -ge $DuracionSeg) { break }

        $m = Read-Muestra -Fase $Fase -Seg (($ciclo - $tTest0).TotalSeconds) -Gpu3d $UsaGpu

        # Límites de temperatura (3 lecturas seguidas)
        $tcpu = $m.CpuTemp
        if ($tcpu -eq $null -and $script:Ctx.Estres.AcpiVario) { $tcpu = $m.CpuTempAcpi }
        if ($tcpu -ne $null -and $tcpu -ge $L.CpuCorte) { $excCpu++ } else { $excCpu = 0 }
        if ($m.GpuTemp -ne $null -and $m.GpuTemp -ge $L.GpuCorte) { $excGpu++ } else { $excGpu = 0 }
        if ($m.GpuTempHot -ne $null -and $m.GpuTempHot -ge $L.GpuHotCorte) { $excGpuH++ } else { $excGpuH = 0 }
        if ($m.GpuTempMem -ne $null -and $m.GpuTempMem -ge $L.GpuMemCorte) { $excGpuM++ } else { $excGpuM = 0 }
        if ($excCpu -ge 3) { $res.Abortada = $true; $res.PorTemperatura = $true; $st.Corte = $true; $res.Motivo = ("La CPU llegó a {0} °C (límite de seguridad {1} °C). Se frenó la prueba." -f [math]::Round($tcpu), $L.CpuCorte); break }
        if ($excGpu -ge 3) { $res.Abortada = $true; $res.PorTemperatura = $true; $st.Corte = $true; $res.Motivo = ("La GPU llegó a {0} °C de temperatura general (límite de seguridad {1} °C). Se frenó la prueba." -f [math]::Round($m.GpuTemp), $L.GpuCorte); break }
        if ($excGpuH -ge 3) { $res.Abortada = $true; $res.PorTemperatura = $true; $st.Corte = $true; $res.Motivo = ("La GPU llegó a {0} °C en el punto caliente (hotspot; límite de seguridad {1} °C). Se frenó la prueba." -f [math]::Round($m.GpuTempHot), $L.GpuHotCorte); break }
        if ($excGpuM -ge 3) { $res.Abortada = $true; $res.PorTemperatura = $true; $st.Corte = $true; $res.Motivo = ("La memoria de video llegó a {0} °C (límite de seguridad {1} °C). Se frenó la prueba." -f [math]::Round($m.GpuTempMem), $L.GpuMemCorte); break }

        # Procesos que se cerraron antes de tiempo
        $propiasVivas = 0
        foreach ($p in $Procesos) {
            $salio = $false
            try { $salio = $p.Proc.HasExited } catch { $salio = $true }
            $cod = $null
            if ($salio) { try { $cod = $p.Proc.ExitCode } catch { $cod = $null } }
            if ($p.SalidaPropia) {
                if (-not $salio) { $propiasVivas++ }
                elseif ($el -lt ($DuracionSeg - 8) -and ($res.TerminoPronto -notcontains $p.Nombre)) {
                    $res.TerminoPronto += $p.Nombre
                    $res.CerroSolo += (New-Object psobject -Property @{ Nombre = $p.Nombre; Seg = [math]::Round($el); Codigo = $cod })
                }
            }
            if ($p.Persistente -and $salio -and $el -lt ($DuracionSeg - 5)) {
                $res.Abortada = $true
                $res.PorCierre = $true
                $res.CerroSolo += (New-Object psobject -Property @{ Nombre = $p.Nombre; Seg = [math]::Round($el); Codigo = $cod })
                $res.Motivo = ("{0} se cerró solo a los {1} s." -f $p.Nombre, [math]::Round($el))
            }
        }
        if ($res.Abortada) { break }
        if ($hayPropia -and $propiasVivas -eq 0) {
            if (-not $SeguirSiTerminaPropia) { break }
            if ($el -ge $DuracionSeg) { break }
        }

        # Capturas de pantalla
        for ($k = 0; $k -lt $capFracs.Count; $k++) {
            if ($Capturas -and -not $capHechas.ContainsKey($k) -and $el -ge ($DuracionSeg * $capFracs[$k]) -and $DuracionSeg -ge 20) {
                $capHechas[$k] = $true
                $soloPrime = (@($Procesos).Count -eq 1 -and @($Procesos)[0].Nombre -eq 'Prime95')
                [void](Save-Captura -Nombre ("{0}_{1}" -f $Fase, ($k + 1)) -Procesos $Procesos -Minimizar $soloPrime)
            }
        }

        # Mensaje de avance
        if (($el - $ultimoMsg) -ge 15) {
            $ultimoMsg = $el
            $partes = @()
            if ($m.CpuTemp -ne $null) { $partes += ("CPU {0} °C" -f [math]::Round($m.CpuTemp)) } elseif ($m.CpuTempAcpi -ne $null) { $partes += ("CPU ~{0} °C (ACPI)" -f [math]::Round($m.CpuTempAcpi)) }
            if ($m.GpuTemp -ne $null) { $partes += ("GPU {0} °C" -f [math]::Round($m.GpuTemp)) }
            if ($m.GpuTempHot -ne $null) { $partes += ("hotspot {0} °C" -f [math]::Round($m.GpuTempHot)) }
            if ($m.GpuTempMem -ne $null) { $partes += ("VRAM {0} °C" -f [math]::Round($m.GpuTempMem)) }
            if ($m.CpuLoadWmi -ne $null) { $partes += ("carga CPU {0}%" -f [math]::Round($m.CpuLoadWmi)) }
            $txt = ($partes -join ' | ')
            Write-Host ("      [{0}] {1:00}:{2:00} de {3:00}:{4:00}  {5}" -f $Fase, [int][math]::Floor($el / 60), [int]($el % 60), [int][math]::Floor($DuracionSeg / 60), [int]($DuracionSeg % 60), $txt) -ForegroundColor DarkGray
        }

        $gasto = ((Get-Date) - $ciclo).TotalSeconds
        $resto = $intervalo - $gasto
        if ($resto -gt 0.05) { Start-Sleep -Milliseconds ([int]($resto * 1000)) }
    }

    $res.Fin = Get-Date
    $res.SegReales = [math]::Round(($res.Fin - $t0).TotalSeconds)

    # Verificación de que la CPU realmente se cargó (cuando la fase usa CPU)
    if ($UsaCpu) {
        $ms = @($st.Muestras | Where-Object { $_.Fase -eq $Fase -and $_.Seg -ge ((($t0 - $tTest0).TotalSeconds) + 25) -and $_.CpuLoadWmi -ne $null })
        if ($ms.Count -ge 3) {
            $prom = [math]::Round((($ms | ForEach-Object { [double]$_.CpuLoadWmi } | Measure-Object -Average).Average), 0)
            $res.CargaPromedio = $prom
            if ($prom -lt 70) { $res.CargaBaja = $true }
        }
    }
    [void]$st.Fases.Add(@{ Nombre = $Fase; Ini = [math]::Round(($t0 - $tTest0).TotalSeconds); Fin = [math]::Round(($res.Fin - $tTest0).TotalSeconds) })
    return $res
}

# =====================================================================================================
# ESTADÍSTICAS TÉRMICAS DE UNA FASE
# =====================================================================================================
function Get-Serie {
    param([string]$Fase, [string]$Prop)
    return @($script:Ctx.Estres.Muestras | Where-Object { $_.Fase -eq $Fase -and $_.$Prop -ne $null } | ForEach-Object { [double]$_.$Prop })
}

function Get-CargaFase {
    # Carga promedio (CPU o GPU) durante la parte estable de la fase, sin los primeros 25 s. $null si no hay datos.
    param([string]$Fase, [string]$Prop)
    $st = $script:Ctx.Estres
    $ini = 0.0
    $f = @($st.Fases | Where-Object { $_.Nombre -eq $Fase } | Select-Object -Last 1)
    if ($f.Count -gt 0) { $ini = [double]$f[0].Ini }
    $m = @($st.Muestras | Where-Object { $_.Fase -eq $Fase -and $_.$Prop -ne $null -and $_.Seg -ge ($ini + 25) })
    if ($m.Count -lt 3) { return $null }
    return [math]::Round((($m | ForEach-Object { [double]$_.$Prop } | Measure-Object -Average).Average), 0)
}

function New-ChecksTermicos {
    param([string]$Fase, [string]$Seccion, [bool]$UsaCpu, [bool]$UsaGpu, $GpuCsv = $null)
    $c = @()
    $L = $script:LimitesTemp
    $sens = $script:Ctx.Estres.Sensores

    if ($UsaCpu) {
        $t = Get-Serie $Fase 'CpuTemp'
        if ($t.Count -gt 0) {
            $max = [math]::Round(($t | Measure-Object -Maximum).Maximum, 0)
            $avg = [math]::Round(($t | Measure-Object -Average).Average, 0)
            $est = 'OK'
            if ($max -ge $L.CpuCorte) { $est = 'FAIL' } elseif ($max -ge $L.CpuAviso) { $est = 'WARN' }
            $det = ("Máxima {0} °C, promedio {1} °C (aviso desde {2} °C, corte a {3} °C; fuente: {4})" -f $max, $avg, $L.CpuAviso, $L.CpuCorte, (Get-FuenteTemp 'Cpu'))
            $carga = Get-CargaFase $Fase 'CpuLoadWmi'
            if ($max -lt 55 -and $carga -ne $null -and $carga -ge 90) {
                if ($est -eq 'OK') { $est = 'REVISAR' }
                $det += (" Dato a verificar: una máxima de {0} °C con la CPU al {1}% de carga es muy baja; puede ser un sensor equivocado." -f $max, $carga)
            }
            $c += New-Check $Seccion ("term.cpu.$Fase") 'Temperatura de CPU' $est $det
        } else {
            $ta = Get-Serie $Fase 'CpuTempAcpi'
            $nota = ''
            if ((Get-Serie $Fase 'CpuEffMHz').Count -ge 12) { $nota = ' La frecuencia efectiva sostenida sí se midió (ver «Frecuencia sostenida de CPU»).' }
            $motivo = 'Sin datos de temperatura de CPU.'
            if ($sens -and $sens.Motivo) { $motivo = $sens.Motivo }
            if ($ta.Count -gt 0) {
                $maxA = [math]::Round(($ta | Measure-Object -Maximum).Maximum, 0)
                $minA = [math]::Round(($ta | Measure-Object -Minimum).Minimum, 0)
                $avgA = [math]::Round(($ta | Measure-Object -Average).Average, 0)
                if ($ta.Count -ge 12 -and ($maxA - $minA) -lt 1) {
                    $c += New-Check $Seccion ("term.cpu.$Fase") 'Temperatura de CPU' 'NA' ("La lectura ACPI no cambió durante la fase ({0} °C fijos): no es una temperatura real de la CPU. {1} Fuente: ACPI (aproximada), descartada.{2}" -f $maxA, $motivo, $nota)
                } else {
                    $est = 'INFO'
                    if ($maxA -ge $L.CpuCorte) { $est = 'FAIL' } elseif ($maxA -ge $L.CpuAviso) { $est = 'WARN' }
                    $det = ("APROXIMADA: máxima {0} °C, promedio {1} °C según la zona térmica ACPI del BIOS (aviso desde {2} °C, corte a {3} °C). No es el sensor interno de la CPU: sirve de referencia, no como medición exacta, por eso no se da como OK. Fuente: ACPI (aproximada).{4}" -f $maxA, $avgA, $L.CpuAviso, $L.CpuCorte, $nota)
                    $c += New-Check $Seccion ("term.cpu.$Fase") 'Temperatura de CPU (aproximada)' $est $det
                }
            } else {
                $c += New-Check $Seccion ("term.cpu.$Fase") 'Temperatura de CPU' 'NA' ($motivo + ' Fuente: ninguna.' + $nota)
            }
        }

        # Frecuencia efectiva sostenida (detecta thermal throttling): contadores de Windows, o reloj del sensor, o % de rendimiento
        $serie = Get-Serie $Fase 'CpuEffMHz'
        $unidad = 'MHz efectivos'
        if ($serie.Count -lt 12) { $serie = Get-Serie $Fase 'CpuClock'; $unidad = 'MHz' }
        if ($serie.Count -lt 12) { $serie = Get-Serie $Fase 'CpuPerfPct'; $unidad = '% de rendimiento' }
        if ($serie.Count -ge 12) {
            $n = $serie.Count
            $i1 = [int][math]::Floor($n * 0.1)
            $i2 = [int][math]::Floor($n * 0.3)
            $j1 = [int][math]::Floor($n * 0.8)
            $ini = @($serie[$i1..($i2 - 1)])
            $fin = @($serie[$j1..($n - 1)])
            $aIni = ($ini | Measure-Object -Average).Average
            $aFin = ($fin | Measure-Object -Average).Average
            if ($aIni -gt 0) {
                $caida = [math]::Round((($aIni - $aFin) / $aIni) * 100, 1)
                $est = 'OK'
                if ($caida -gt 25) { $est = 'WARN' }
                $c += New-Check $Seccion ("term.clk.$Fase") 'Frecuencia sostenida de CPU' $est ("Al inicio {0} y al final {1} ({2}): cambio de {3}%. Aviso si cae más de 25%: suele indicar throttling por temperatura o energía." -f [math]::Round($aIni), [math]::Round($aFin), $unidad, (-$caida))
            }
        }
    }

    if ($UsaGpu) {
        $t = Get-Serie $Fase 'GpuTemp'
        $fuente = 'LibreHardwareMonitor'
        $max = $null; $avg = $null
        if ($t.Count -gt 0) {
            $max = [math]::Round(($t | Measure-Object -Maximum).Maximum, 0)
            $avg = [math]::Round(($t | Measure-Object -Average).Average, 0)
        } elseif ($GpuCsv -and $GpuCsv.TempMax -ne $null) {
            $max = [math]::Round($GpuCsv.TempMax, 0)
            if ($GpuCsv.TempAvg -ne $null) { $avg = [math]::Round($GpuCsv.TempAvg, 0) }
            $fuente = 'registro de FurMark'
        }
        if ($max -ne $null) {
            $est = 'OK'
            if ($max -ge $L.GpuCorte) { $est = 'FAIL' } elseif ($max -ge $L.GpuAviso) { $est = 'WARN' }
            $det = "Máxima {0} °C" -f $max
            if ($avg -ne $null) { $det += (", promedio {0} °C" -f $avg) }
            $det += (" (aviso desde {0} °C, corte a {1} °C; fuente: {2})" -f $L.GpuAviso, $L.GpuCorte, $fuente)
            $cargaG = Get-CargaFase $Fase 'Gpu3dPct'
            if ($cargaG -eq $null) { $cargaG = Get-CargaFase $Fase 'GpuLoad' }
            if ($cargaG -eq $null -and $GpuCsv -and $GpuCsv.CargaAvg -ne $null) { $cargaG = [math]::Round([double]$GpuCsv.CargaAvg, 0) }
            if ($max -lt 55 -and $cargaG -ne $null -and $cargaG -ge 90) {
                if ($est -eq 'OK') { $est = 'REVISAR' }
                $det += (" Dato a verificar: una máxima de {0} °C con la GPU al {1}% de carga es muy baja; puede ser un sensor equivocado." -f $max, $cargaG)
            }
            $c += New-Check $Seccion ("term.gpu.$Fase") 'Temperatura de GPU' $est $det
        } else {
            $tHot0 = Get-Serie $Fase 'GpuTempHot'
            $tMem0 = Get-Serie $Fase 'GpuTempMem'
            if ($tHot0.Count -eq 0 -and $tMem0.Count -eq 0) {
                $c += New-Check $Seccion ("term.gpu.$Fase") 'Temperatura de GPU' 'NA' 'Sin datos de temperatura de GPU. Fuente: ninguna.'
            }
        }
        # Punto caliente (hotspot / junction) y memoria de video: solo si la placa tiene esos sensores, con su propio límite
        foreach ($canal in @(
            @{ Prop = 'GpuTempHot'; Id = 'gpuhot'; Nombre = 'Temperatura de GPU: punto caliente (hotspot)'; Av = $L.GpuHotAviso; Co = $L.GpuHotCorte; Nota = 'El hotspot de una placa sana va 15-20 °C por encima de la temperatura general.' },
            @{ Prop = 'GpuTempMem'; Id = 'gpumem'; Nombre = 'Temperatura de memoria de video (VRAM)'; Av = $L.GpuMemAviso; Co = $L.GpuMemCorte; Nota = '' } )) {
            $tc = Get-Serie $Fase $canal.Prop
            if ($tc.Count -eq 0) { continue }
            $mx = [math]::Round(($tc | Measure-Object -Maximum).Maximum, 0)
            $av = [math]::Round(($tc | Measure-Object -Average).Average, 0)
            $es = 'OK'
            if ($mx -ge $canal.Co) { $es = 'FAIL' } elseif ($mx -ge $canal.Av) { $es = 'WARN' }
            $dt = ("Máxima {0} °C, promedio {1} °C (aviso desde {2} °C, corte a {3} °C; fuente: LibreHardwareMonitor). {4}" -f $mx, $av, $canal.Av, $canal.Co, $canal.Nota).Trim()
            $c += New-Check $Seccion ("term.{0}.{1}" -f $canal.Id, $Fase) $canal.Nombre $es $dt
        }
    }
    return $c
}

# =====================================================================================================
# GRÁFICOS SVG
# =====================================================================================================
function New-SvgChart {
    # Series: lista de @{ Nombre; Color; Prop } tomadas de las muestras. Devuelve texto SVG o $null si no hay datos.
    param([string]$Titulo, $Series, [string]$Unidad = '')
    $m = @($script:Ctx.Estres.Muestras)
    if ($m.Count -lt 3) { return $null }
    $W = 880; $H = 230; $ml = 52; $mr = 12; $mt = 26; $mb = 28
    $tmax = [double](($m | Measure-Object -Property Seg -Maximum).Maximum)
    if ($tmax -le 0) { return $null }

    $datos = @()
    $vals = @()
    foreach ($s in $Series) {
        $pts = @($m | Where-Object { $_.($s.Prop) -ne $null } | ForEach-Object { @{ X = [double]$_.Seg; Y = [double]$_.($s.Prop) } })
        if ($pts.Count -ge 2) { $datos += @{ S = $s; P = $pts }; $vals += @($pts | ForEach-Object { $_.Y }) }
    }
    if ($datos.Count -eq 0) { return $null }
    $vmin = ($vals | Measure-Object -Minimum).Minimum
    $vmax = ($vals | Measure-Object -Maximum).Maximum
    $rango = [math]::Max(($vmax - $vmin), 1)
    $paso = 5
    foreach ($cand in @(1, 2, 5, 10, 20, 25, 50, 100, 200, 250, 500, 1000)) { $paso = $cand; if (($rango / $cand) -le 5) { break } }
    $ymin = [math]::Floor(($vmin - ($rango * 0.05)) / $paso) * $paso
    $ymax = [math]::Ceiling(($vmax + ($rango * 0.05)) / $paso) * $paso
    if ($ymin -lt 0) { $ymin = 0 }
    if ($ymax -le $ymin) { $ymax = $ymin + $paso }
    $nTicks = [int](($ymax - $ymin) / $paso)
    $pw = $W - $ml - $mr
    $ph = $H - $mt - $mb
    $sx = { param($x) $ml + ($x / $tmax) * $pw }
    $sy = { param($y) $mt + $ph - (($y - $ymin) / ($ymax - $ymin)) * $ph }

    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ' + $W + ' ' + $H + '" width="100%" role="img" aria-label="' + (HE $Titulo) + '" style="background:#fff;border-radius:10px">')
    # fondo de fases
    $alt = $false
    foreach ($f in @($script:Ctx.Estres.Fases)) {
        $x1 = & $sx $f.Ini; $x2 = & $sx $f.Fin
        if ($alt) { [void]$sb.Append('<rect x="' + (Format-Inv $x1) + '" y="' + $mt + '" width="' + (Format-Inv ($x2 - $x1)) + '" height="' + $ph + '" fill="#f1f3f5"/>') }
        $anc = 'start'; $xl = $x1 + 4
        if ($x1 -gt ($ml + $pw * 0.85)) { $anc = 'end'; $xl = $x2 - 2 }
        [void]$sb.Append('<text x="' + (Format-Inv $xl) + '" y="' + ($mt - 8) + '" font-size="11" text-anchor="' + $anc + '" fill="#5a6169" font-family="Segoe UI,Arial,sans-serif">' + (HE $f.Nombre) + '</text>')
        $alt = -not $alt
    }
    # ejes y cuadrícula
    for ($i = 0; $i -le $nTicks; $i++) {
        $yv = $ymin + ($paso * $i)
        $yy = & $sy $yv
        [void]$sb.Append('<line x1="' + $ml + '" y1="' + (Format-Inv $yy) + '" x2="' + ($W - $mr) + '" y2="' + (Format-Inv $yy) + '" stroke="#dcdfe4" stroke-width="1"/>')
        [void]$sb.Append('<text x="' + ($ml - 6) + '" y="' + (Format-Inv ($yy + 4)) + '" font-size="11" text-anchor="end" fill="#5a6169" font-family="Segoe UI,Arial,sans-serif">' + (Format-Inv $yv '0') + '</text>')
    }
    $nx = 5
    for ($i = 0; $i -le $nx; $i++) {
        $xv = $tmax * $i / $nx
        $xx = & $sx $xv
        $lab = '{0} min' -f (Format-Inv ($xv / 60) '0.#')
        [void]$sb.Append('<text x="' + (Format-Inv $xx) + '" y="' + ($H - 8) + '" font-size="11" text-anchor="middle" fill="#5a6169" font-family="Segoe UI,Arial,sans-serif">' + $lab + '</text>')
    }
    # series
    $lx = $ml + 8
    foreach ($d in $datos) {
        $puntos = ($d.P | ForEach-Object { (Format-Inv (& $sx $_.X)) + ',' + (Format-Inv (& $sy $_.Y)) }) -join ' '
        [void]$sb.Append('<polyline fill="none" stroke="' + $d.S.Color + '" stroke-width="2" points="' + $puntos + '"/>')
    }
    # leyenda
    $lx = $W - $mr - 10
    foreach ($d in ($datos | Sort-Object { $_.S.Nombre } -Descending)) {
        $nom = $d.S.Nombre
        $ancho = 30 + ($nom.Length * 7)
        $lx -= $ancho
        [void]$sb.Append('<rect x="' + (Format-Inv $lx) + '" y="6" width="10" height="10" fill="' + $d.S.Color + '"/>')
        [void]$sb.Append('<text x="' + (Format-Inv ($lx + 14)) + '" y="15" font-size="11" fill="#1c1e21" font-family="Segoe UI,Arial,sans-serif">' + (HE $nom) + '</text>')
    }
    if ($Unidad) { [void]$sb.Append('<text x="4" y="' + ($mt + 4) + '" font-size="11" fill="#5a6169" font-family="Segoe UI,Arial,sans-serif">' + (HE $Unidad) + '</text>') }
    [void]$sb.Append('</svg>')
    return $sb.ToString()
}

# =====================================================================================================
# PRUEBA INTERRUMPIDA (apagado o reinicio durante el estrés)
# =====================================================================================================
function Test-EstresInterrumpido {
    param([string]$Root)
    try {
        $rep = Join-Path $Root 'Reportes'
        if (-not (Test-Path -LiteralPath $rep)) { return }
        $archivos = @(Get-ChildItem -Path $rep -Recurse -Filter 'estres_en_curso.json' -ErrorAction SilentlyContinue)
        foreach ($f in $archivos) {
            $d = $null
            try { $d = Get-Content -Path $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch { continue }
            if (-not $d -or $d.Equipo -ne $env:COMPUTERNAME) { continue }
            $os = @(Get-CimSafe -ClassName 'Win32_OperatingSystem')
            $reinicio = $false
            if ($os.Count -gt 0 -and $os[0].LastBootUpTime -and ([datetime]$d.Inicio) -lt $os[0].LastBootUpTime) { $reinicio = $true }
            Write-Host ''
            if ($reinicio) {
                Write-Host '*** ATENCIÓN: la última prueba de estrés NO terminó: el equipo se reinició o se apagó durante la prueba. ***' -ForegroundColor Red
                Write-Host ('    Prueba iniciada: {0} (fase: {1})' -f $d.Inicio, $d.Fase) -ForegroundColor Red
                Write-Host '    Eso es un resultado: la PC no aguantó la carga. Revisar temperaturas, fuente y eventos (Kernel-Power 41, WHEA).' -ForegroundColor Red
                $txt = ("PRUEBA DE ESTRÉS INTERRUMPIDA`r`nEquipo: {0}`r`nInicio: {1}`r`nFase: {2}`r`nEl equipo se reinició o se apagó durante la prueba.`r`n" -f $d.Equipo, $d.Inicio, $d.Fase)
                try { Set-Content -Path (Join-Path (Split-Path $f.FullName -Parent) 'INTERRUPCION.txt') -Value $txt -Encoding UTF8 } catch { }
            } else {
                Write-Host '*** Hay una prueba de estrés anterior que quedó sin terminar (el programa se cerró antes de tiempo). ***' -ForegroundColor Yellow
                Write-Host ('    Prueba iniciada: {0} (fase: {1})' -f $d.Inicio, $d.Fase) -ForegroundColor Yellow
            }
            try { Rename-Item -Path $f.FullName -NewName 'estres_interrumpido.json' -Force } catch { }
        }
    } catch { }
}
