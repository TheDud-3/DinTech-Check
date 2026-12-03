# Etapa4.ps1 - Memoria y discos: autotests SMART, diagnóstico de memoria de Windows y MemTest86
# Compatible con Windows PowerShell 5.0 o superior. Guardar siempre como UTF-8 con BOM.

# =====================================================================================================
# AUTOTESTS SMART (smartctl)
# =====================================================================================================
function Get-SmartDispositivos {
    $sc = Get-Herramienta 'smartctl'
    if (-not $sc) { return @() }
    $r = Invoke-ToolCapture -Exe $sc -Arguments '--scan' -OutFile (Join-Path $script:Ctx.LogsDir 'smartctl_scan.txt') -TimeoutSec 60
    $out = @()
    foreach ($l in ($r.Text -split "`n")) {
        $l = $l.Trim()
        if (-not $l -or $l.StartsWith('#')) { continue }
        $dev = ($l -split '\s+')[0]
        $tipo = ''
        if ($l -match '-d\s+(\S+)') { $tipo = $matches[1] }
        $out += @{ Dev = $dev; Tipo = $tipo }
    }
    return $out
}

function Get-SmartArgs {
    param($D, [string]$Resto)
    $a = $Resto
    if ($D.Tipo) { $a += ' -d ' + $D.Tipo }
    return ($a + ' ' + $D.Dev)
}

function Read-SmartAutotestLog {
    # Devuelve @{ Estado = OK|FAIL|NA ; Detalle }
    param([string]$Texto)
    $linea = $null
    foreach ($l in ($Texto -split "`n")) {
        if ($l -match '(Short|Extended|Conveyance|Selective|Offline)') {
            if ($l -match '^\s*#?\s*\d+\s') { $linea = $l.Trim(); break }
        }
    }
    if (-not $linea) { return @{ Estado = 'NA'; Detalle = 'El disco no registra autotests.' } }
    $limpia = ($linea -replace '\s{2,}', ' | ')
    if ($linea -match 'Completed without error') { return @{ Estado = 'OK'; Detalle = 'Completado sin errores: ' + $limpia } }
    if ($linea -match 'in progress|Self-test routine') { return @{ Estado = 'NA'; Detalle = 'Todavía en curso: ' + $limpia } }
    if ($linea -match 'Aborted|Interrupted') { return @{ Estado = 'NA'; Detalle = 'Se interrumpió antes de terminar: ' + $limpia } }
    return @{ Estado = 'FAIL'; Detalle = 'El autotest NO terminó bien: ' + $limpia }
}

function Invoke-AutotestSmart {
    param([ValidateSet('short', 'long')][string]$Tipo = 'short', [int]$MaxMin = 20)
    $S = 'Autotests SMART'
    $c = @()
    $sc = Get-Herramienta 'smartctl'
    if (-not $sc) { return @(New-Check $S 'smart.herr' 'smartctl' 'NA' 'smartctl no está en tools. Ejecutar Preparar-Herramientas.bat (hace falta 7-Zip en esa PC).') }
    $devs = @(Get-SmartDispositivos)
    if ($devs.Count -eq 0) { return @(New-Check $S 'smart.dev' 'Discos' 'NA' 'smartctl no encontró discos para probar.') }
    $nom = 'corto'; if ($Tipo -eq 'long') { $nom = 'extendido' }
    $poll = 15
    if ($script:Ctx.IntervaloSmart) { $poll = [int]$script:Ctx.IntervaloSmart }
    Write-Host ''
    Write-Host ("=== AUTOTEST SMART {0} ===" -f $nom.ToUpper()) -ForegroundColor Cyan
    Write-Host 'Es el autotest que corre el propio disco. No toca tus datos, pero el disco va a estar ocupado.' -ForegroundColor Gray

    $iniciados = @()
    $n = 0
    foreach ($d in $devs) {
        $n++
        $r = Invoke-ToolCapture -Exe $sc -Arguments (Get-SmartArgs $d ('-i -t ' + $Tipo)) -OutFile (Join-Path $script:Ctx.LogsDir ("smart_inicio_{0}_{1}.txt" -f $Tipo, $n)) -TimeoutSec 60
        $modelo = ''
        if ($r.Text -match '(?m)^(?:Device Model|Model Number|Product):\s*(.+)$') { $modelo = $matches[1].Trim() }
        $etq = $d.Dev; if ($modelo) { $etq = "{0} - {1}" -f $d.Dev, $modelo }
        if ($r.Text -match 'has begun|Test will complete|Sending command|Self-test has begun|started') {
            $iniciados += @{ D = $d; Etq = $etq; N = $n }
            Write-Host ("      iniciado en {0}" -f $etq) -ForegroundColor DarkGray
        } else {
            $motivo = 'No se pudo iniciar el autotest (el disco o el adaptador USB no lo permite).'
            if ($r.Text -match 'not supported|Unsupported|Invalid') { $motivo = 'Este dispositivo no admite autotests SMART (es normal en pendrives y algunos adaptadores).' }
            $c += New-Check $S ("smart.t$n") ("Autotest {0}: {1}" -f $nom, $etq) 'NA' $motivo
        }
    }
    if ($iniciados.Count -eq 0) { return $c }

    # Esperar a que terminen
    $t0 = Get-Date
    $pend = @($iniciados)
    Write-Host ("      esperando que terminen ({0} disco/s; máximo {1} min; podés cortar con Ctrl+C: el disco sigue y después se leen los resultados con la opción 3)..." -f $pend.Count, $MaxMin) -ForegroundColor DarkGray
    $ult = -60
    while ($pend.Count -gt 0) {
        $el = ((Get-Date) - $t0).TotalSeconds
        if ($el -ge ($MaxMin * 60)) { break }
        Start-Sleep -Seconds $poll
        $sigue = @()
        foreach ($p in $pend) {
            $q = Invoke-ToolCapture -Exe $sc -Arguments (Get-SmartArgs $p.D '-a') -OutFile (Join-Path $script:Ctx.LogsDir ("smart_estado_{0}.txt" -f $p.N)) -TimeoutSec 60
            if ($q.Text -match '(?i)self-test routine in progress|test in progress|self-test status.{0,80}in progress') { $sigue += $p }
        }
        $pend = $sigue
        if (($el - $ult) -ge 60) { $ult = $el; Write-Host ("      {0} min: quedan {1} disco/s en prueba" -f [int][math]::Floor($el / 60), $pend.Count) -ForegroundColor DarkGray }
    }

    foreach ($p in $iniciados) {
        if ($pend | Where-Object { $_.N -eq $p.N }) {
            $c += New-Check $S ("smart.t$($p.N)") ("Autotest {0}: {1}" -f $nom, $p.Etq) 'NA' ("Seguía en curso a los {0} min. Cuando termine, usar «Leer resultados de autotests» en este menú." -f $MaxMin)
            continue
        }
        $q = Invoke-ToolCapture -Exe $sc -Arguments (Get-SmartArgs $p.D '-l selftest') -OutFile (Join-Path $script:Ctx.LogsDir ("smart_resultado_{0}_{1}.txt" -f $Tipo, $p.N)) -TimeoutSec 60
        $v = Read-SmartAutotestLog -Texto $q.Text
        $c += New-Check $S ("smart.t$($p.N)") ("Autotest {0}: {1}" -f $nom, $p.Etq) $v.Estado $v.Detalle
        Write-Log $v.Estado ("Autotest {0} {1}: {2}" -f $nom, $p.Etq, $v.Detalle)
    }
    return $c
}

function Read-AutotestsSmartExistentes {
    $S = 'Autotests SMART'
    $c = @()
    $sc = Get-Herramienta 'smartctl'
    if (-not $sc) { return @(New-Check $S 'smart.herr' 'smartctl' 'NA' 'smartctl no está en tools.') }
    $n = 0
    foreach ($d in @(Get-SmartDispositivos)) {
        $n++
        $q = Invoke-ToolCapture -Exe $sc -Arguments (Get-SmartArgs $d '-i -l selftest') -OutFile (Join-Path $script:Ctx.LogsDir ("smart_lectura_{0}.txt" -f $n)) -TimeoutSec 60
        $modelo = ''
        if ($q.Text -match '(?m)^(?:Device Model|Model Number|Product):\s*(.+)$') { $modelo = $matches[1].Trim() }
        $etq = $d.Dev; if ($modelo) { $etq = "{0} - {1}" -f $d.Dev, $modelo }
        $v = Read-SmartAutotestLog -Texto $q.Text
        $c += New-Check $S ("smart.lec$n") ("Último autotest: {0}" -f $etq) $v.Estado $v.Detalle
    }
    return $c
}

# =====================================================================================================
# RAM: DIAGNÓSTICO DE MEMORIA DE WINDOWS (reinicia la PC)
# =====================================================================================================
function Get-MemDiagMarca {
    return (Join-Path (Join-Path $script:Ctx.Root 'Reportes') 'memdiag_pendiente.json')
}

function Start-DiagnosticoMemoriaWindows {
    $S = 'RAM'
    Write-Host ''
    Write-Host '=== DIAGNÓSTICO DE MEMORIA DE WINDOWS ===' -ForegroundColor Cyan
    Write-Host 'La PC se va a REINICIAR y Windows prueba la RAM antes de arrancar (varios minutos; puede tardar bastante más en equipos con mucha RAM).' -ForegroundColor Yellow
    Write-Host 'Al volver a Windows, abrí Iniciar.bat de nuevo: el resultado se lee solo y queda en esta carpeta de resultados.' -ForegroundColor Yellow
    Write-Host 'Guardá y cerrá todo antes de seguir. Si el equipo tiene BitLocker puede pedir la clave de recuperación.' -ForegroundColor Yellow
    $bl = $false
    try { $bl = [bool](@(Get-BitLockerVolume -ErrorAction Stop | Where-Object { [string]$_.ProtectionStatus -eq 'On' }).Count) } catch { }
    if ($bl) { Write-Host 'ATENCIÓN: hay unidades con BitLocker activo. Confirmá que tenés la clave de recuperación.' -ForegroundColor Red }
    if (-not (Read-SiNo 'Programar el diagnóstico y reiniciar ahora?' $false)) { return @(New-Check $S 'ram.wmd' 'Diagnóstico de memoria de Windows' 'NA' 'Cancelado por el técnico.') }
    $r = Invoke-ToolCapture -Exe (Join-Path $env:SystemRoot 'System32\bcdedit.exe') -Arguments '/bootsequence {memdiag}' -OutFile (Join-Path $script:Ctx.LogsDir 'bcdedit_memdiag.txt') -TimeoutSec 30
    if ($r.ExitCode -ne 0) {
        return @(New-Check $S 'ram.wmd' 'Diagnóstico de memoria de Windows' 'WARN' 'No se pudo programar el diagnóstico (bcdedit falló). Alternativa: abrir «Diagnóstico de memoria de Windows» (mdsched.exe) a mano. Ver logs\bcdedit_memdiag.txt')
    }
    try {
        $o = [ordered]@{ Equipo = $env:COMPUTERNAME; Inicio = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'); RunDir = $script:Ctx.RunDir }
        $dir = Split-Path -Path (Get-MemDiagMarca) -Parent
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        $o | ConvertTo-Json | Out-File -FilePath (Get-MemDiagMarca) -Encoding UTF8
    } catch { }
    Write-Host 'Programado. Reiniciando en 15 segundos... (cancelar: shutdown /a)' -ForegroundColor Yellow
    try { & (Join-Path $env:SystemRoot 'System32\shutdown.exe') /r /t 15 /c "DinTech-Check: diagnóstico de memoria" } catch { }
    return @(New-Check $S 'ram.wmd' 'Diagnóstico de memoria de Windows' 'INFO' 'Programado: la PC se reinicia para probar la RAM. El resultado se registra al volver a abrir Iniciar.bat.')
}

function Test-DiagnosticoMemoriaPendiente {
    # Se llama al abrir el programa: si había un diagnóstico programado, lee el resultado del registro de eventos.
    try {
        $m = Get-MemDiagMarca
        if (-not (Test-Path -LiteralPath $m)) { return }
        $d = Get-Content -Path $m -Raw -Encoding UTF8 | ConvertFrom-Json
        if (-not $d -or $d.Equipo -ne $env:COMPUTERNAME) { return }
        $desde = [datetime]$d.Inicio
        $ev = @(Get-EventsSafe @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-MemoryDiagnostics-Results'; StartTime = $desde })
        Write-Host ''
        if ($ev.Count -eq 0) {
            Write-Host 'Hay un diagnóstico de memoria de Windows programado, pero todavía no hay resultado (¿la PC no llegó a reiniciar?).' -ForegroundColor Yellow
            return
        }
        $e = $ev | Sort-Object TimeCreated -Descending | Select-Object -First 1
        $msg = ([string]$e.Message) -replace '\s+', ' '
        $estado = 'INFO'
        if ($msg -match 'no detect[oó] errores|no errors|detected no errors|ning[uú]n error') { $estado = 'OK' }
        elseif ($msg -match 'detect[oó] errores|detected errors|memory errors|errores de memoria') { $estado = 'FAIL' }
        $col = 'Gray'; if ($estado -eq 'OK') { $col = 'Green' } elseif ($estado -eq 'FAIL') { $col = 'Red' }
        Write-Host '*** Resultado del Diagnóstico de memoria de Windows ***' -ForegroundColor Cyan
        Write-Host ("    {0}: {1}" -f $e.TimeCreated.ToString('yyyy-MM-dd HH:mm'), $msg) -ForegroundColor $col
        if ($estado -eq 'INFO') { Write-Host '    No pude interpretar el texto: leelo arriba y confirmalo en el Visor de eventos.' -ForegroundColor Yellow }
        if ($d.RunDir -and (Test-Path -LiteralPath $d.RunDir)) {
            $txt = ("DIAGNÓSTICO DE MEMORIA DE WINDOWS`r`nFecha: {0}`r`nResultado: {1}`r`nTexto: {2}`r`n" -f $e.TimeCreated.ToString('yyyy-MM-dd HH:mm'), $estado, $msg)
            Set-Content -Path (Join-Path $d.RunDir 'memdiag_resultado.txt') -Value $txt -Encoding UTF8
            Write-Host ("    Guardado en {0}\memdiag_resultado.txt" -f $d.RunDir) -ForegroundColor DarkGray
        }
        Remove-Item -Path $m -Force -ErrorAction SilentlyContinue
    } catch { }
}

# =====================================================================================================
# RAM: MEMTEST86 (pendrive de arranque aparte)
# =====================================================================================================
function Open-ImageUsbMemtest86 {
    $S = 'RAM'
    $exe = Get-Herramienta 'MemTest86'
    if (-not $exe) { return @(New-Check $S 'ram.mt86' 'MemTest86' 'NA' 'MemTest86 no está en tools. Ejecutar Preparar-Herramientas.bat.') }
    Write-Host ''
    Write-Host 'Se abre imageUSB para grabar MemTest86 en un pendrive.' -ForegroundColor Yellow
    Write-Host 'ATENCIÓN: ESTO BORRA TODO EL PENDRIVE QUE ELIJAS. Usá uno distinto al que tiene este programa.' -ForegroundColor Red
    if (-not (Read-SiNo 'Abrir imageUSB?' $false)) { return @() }
    try { Start-Process -FilePath $exe } catch { Write-Host ('No se pudo abrir imageUSB: ' + $_.Exception.Message) -ForegroundColor Yellow }
    Write-Host 'Después: reiniciá la PC a probar, arrancá desde ese pendrive (menú de arranque) y dejá correr al menos 4 pasadas.' -ForegroundColor Gray
    Write-Host 'Al terminar, volvé a conectar el pendrive acá y usá «Importar reporte de MemTest86».' -ForegroundColor Gray
    return @()
}

function Import-ReporteMemtest86 {
    $S = 'RAM'
    $c = @()
    $propia = ''
    try { $propia = (Split-Path -Path $script:Ctx.Root -Qualifier -ErrorAction SilentlyContinue) } catch { }
    $drives = @(Get-CimSafe -ClassName 'Win32_LogicalDisk' -Filter 'DriveType=2' | Where-Object { $_.DeviceID -ne $propia })
    if ($drives.Count -eq 0) { return @(New-Check $S 'ram.mt86rep' 'Reporte de MemTest86' 'NA' 'No se detectó el pendrive de MemTest86 (conectalo y repetí).') }
    $dest = Join-Path $script:Ctx.RunDir 'memtest86'
    $n = 0
    foreach ($d in $drives) {
        $dir = Join-Path ($d.DeviceID + '\') 'EFI\BOOT'
        $archivos = @()
        if (Test-Path -LiteralPath $dir) { $archivos = @(Get-ChildItem -Path $dir -Filter 'MemTest86-Report*' -ErrorAction SilentlyContinue) }
        foreach ($a in $archivos) {
            if (-not (Test-Path -LiteralPath $dest)) { New-Item -ItemType Directory -Path $dest -Force | Out-Null }
            Copy-Item -LiteralPath $a.FullName -Destination (Join-Path $dest $a.Name) -Force
            $n++
            $estado = 'INFO'
            $det = 'Reporte copiado a memtest86\' + $a.Name + '. Abrilo para ver el resultado detallado.'
            if ($a.Extension -match 'html?|txt') {
                $txt = (Get-Content -LiteralPath $a.FullName -Raw -Encoding UTF8 -ErrorAction SilentlyContinue) -replace '<[^>]+>', ' ' -replace '\s+', ' '
                if ($txt -match '(?i)result\W{0,12}(PASS|FAIL)') {
                    if ($matches[1].ToUpper() -eq 'PASS') { $estado = 'OK'; $det = 'MemTest86 informa: PASS. ' + $det } else { $estado = 'FAIL'; $det = 'MemTest86 informa: FAIL (errores de memoria). ' + $det }
                }
            }
            $c += New-Check $S ("ram.mt86$n") ("Reporte de MemTest86: " + $a.Name) $estado $det
        }
    }
    if ($n -eq 0) { $c += New-Check $S 'ram.mt86rep' 'Reporte de MemTest86' 'NA' 'No encontré reportes (EFI\BOOT\MemTest86-Report-*) en los pendrives conectados.' }
    return $c
}
