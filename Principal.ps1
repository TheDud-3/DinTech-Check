# Principal.ps1 - DinTech-Check: punto de entrada (lo lanza Iniciar.bat)
# Flujo: datos del equipo -> revisión previa (Etapa 0) -> menú -> pruebas -> reporte.
# Compatible con Windows PowerShell 5.0 o superior. Guardar siempre como UTF-8 con BOM.

param([string]$Root = $PSScriptRoot)

$ErrorActionPreference = 'Continue'
if (-not $Root) { $Root = (Get-Location).Path }
. (Join-Path $Root 'lib\Common.ps1')
. (Join-Path $Root 'lib\Equipo.ps1')
. (Join-Path $Root 'lib\Servidor.ps1')
. (Join-Path $Root 'lib\Superficie.ps1')
. (Join-Path $Root 'lib\Etapa1.ps1')
. (Join-Path $Root 'lib\Etapa1b.ps1')
. (Join-Path $Root 'lib\Etapa1c.ps1')
. (Join-Path $Root 'lib\Smart.ps1')
. (Join-Path $Root 'lib\Reporte.ps1')
. (Join-Path $Root 'lib\Etapa2.ps1')
. (Join-Path $Root 'lib\Etapa2b.ps1')
. (Join-Path $Root 'lib\GpuPropia.ps1')
. (Join-Path $Root 'lib\Driver.ps1')
. (Join-Path $Root 'lib\Etapa3.ps1')
. (Join-Path $Root 'lib\Etapa4.ps1')
. (Join-Path $Root 'lib\Ficha.ps1')
. (Join-Path $Root 'lib\RamTest.ps1')

$script:Version = 'DinTech-Check 1.6'

function Read-Default {
    param([string]$Prompt, [string]$Default = '')
    $v = Read-Host $Prompt
    if ([string]::IsNullOrWhiteSpace($v)) { return $Default }
    return $v.Trim()
}

function Read-SiNo {
    param([string]$Prompt, [bool]$Default = $false)
    $suf = '[s/N]'
    if ($Default) { $suf = '[S/n]' }
    $v = Read-Host ("{0} {1}" -f $Prompt, $suf)
    if ([string]::IsNullOrWhiteSpace($v)) { return $Default }
    return ($v.Trim().ToLower() -in @('s', 'si', 'sí', 'y', 'yes'))
}

Clear-Host
Write-Host ''
Write-Host '=============================================' -ForegroundColor Cyan
Write-Host '   DinTech-Check  -  verificación pre-entrega' -ForegroundColor Cyan
Write-Host '=============================================' -ForegroundColor Cyan
Write-Host ''

# ---------- 1. Cliente, equipo y carpetas ----------
# Estructura: Reportes\<Cliente>\<Equipo>\<AAAA-MM-DD_HHMM>\ (una carpeta por corrida).
# El equipo se reconoce por el UUID de SMBIOS (o serie, o placa + modelo), nunca por el nombre de la PC.
# Las carpetas viejas (Reportes\<fecha>_<cliente>_<PC>) no se tocan.
$reportesRoot = Join-Path $Root 'Reportes'
try {
    New-Item -ItemType Directory -Path $reportesRoot -Force -ErrorAction Stop | Out-Null
} catch {
    $reportesRoot = Join-Path $env:TEMP 'DinTech-Check\Reportes'
    New-Item -ItemType Directory -Path $reportesRoot -Force | Out-Null
    Write-Host "No pude escribir en el pendrive; los resultados van a: $reportesRoot" -ForegroundColor Yellow
}
$ident = Get-IdentidadEquipo
$indicePath = Join-Path $reportesRoot '_indice.json'
$indice = Read-Indice $indicePath
$entrada = $null
if ($ident.Clave -and $indice.Contains($ident.Clave)) { $entrada = $indice[$ident.Clave] }
if (-not $ident.Clave) {
    Write-Host 'No pude identificar este equipo de forma única (UUID, serie y placa genéricos o sin datos): no se recuerdan cliente ni equipo.' -ForegroundColor Yellow
}

$cliente = ''
$equipoNombre = ''
$defEquipo = ('{0} {1}' -f $ident.Marca, $ident.Modelo).Trim()
if (-not $defEquipo) { $defEquipo = 'Equipo' }
$usarGuardado = $false
if ($entrada) {
    $ult = 'sin corridas con resultado'
    if ($entrada.ultimaCorrida) { $ult = ('{0}, {1}' -f $entrada.ultimaCorrida.fecha, $entrada.ultimaCorrida.resultado) }
    $cTxt = [string]$entrada.cliente
    if (-not $cTxt) { $cTxt = '(sin nombre)' }
    Write-Host ("Equipo conocido: {0} / {1} (última corrida: {2})" -f $cTxt, $entrada.equipo, $ult) -ForegroundColor Green
    $rc = Read-Default 'Enter = usar estos datos, N = cambiarlos' ''
    if ($rc.ToLower() -ne 'n') {
        $usarGuardado = $true
        $cliente = [string]$entrada.cliente
        $equipoNombre = [string]$entrada.equipo
    }
}
if (-not $usarGuardado) {
    $defCliente = ''
    if ($entrada) {
        $defCliente = [string]$entrada.cliente
        if ($entrada.equipo) { $defEquipo = [string]$entrada.equipo }
    }
    if ($defCliente) {
        $cliente = Read-Default ('Nombre del cliente (Enter = {0})' -f $defCliente) $defCliente
    } else {
        $cliente = Read-Default 'Nombre del cliente (Enter para omitir)' ''
    }
    $equipoNombre = Read-Default ('Nombre del equipo (Enter = {0})' -f $defEquipo) $defEquipo
}
$clienteTxt = $cliente
if (-not $clienteTxt) { $clienteTxt = '(sin nombre)' }

$carpetaCliente = Get-NombreCarpeta $cliente 'SinNombre' 30
$carpetaEquipo = Get-NombreCarpeta $equipoNombre 'Equipo' 40
$carpetaEquipo = Resolve-CarpetaEquipo -Indice $indice -Clave ([string]$ident.Clave) -CarpetaCliente $carpetaCliente -CarpetaEquipo $carpetaEquipo
$equipoDir = Join-Path (Join-Path $reportesRoot $carpetaCliente) $carpetaEquipo
New-Item -ItemType Directory -Path $equipoDir -Force | Out-Null

# Estado del trabajo actual (lo usan las funciones de abajo y lib\Equipo.ps1)
$script:Job = @{
    Clave = [string]$ident.Clave; TipoClave = [string]$ident.Tipo; IndicePath = $indicePath; ReportesRoot = $reportesRoot
    Cliente = $cliente; Equipo = $equipoNombre; CarpetaCliente = $carpetaCliente; CarpetaEquipo = $carpetaEquipo; EquipoDir = $equipoDir
    Perfil = ''; PerfilManual = $false; Desde = (Get-Date); DesdeTxt = ''
}

# Nueva corrida o seguir en la última
$stamp = Get-Date -Format 'yyyy-MM-dd_HHmm'
$runDir = Join-Path $equipoDir $stamp
$previas = @(Get-CorridasDir $equipoDir)
if ($previas.Count -gt 0) {
    $ultimaDir = $previas[$previas.Count - 1]
    $rn = Read-Default ('Nueva corrida (Enter) o seguir en la última (S) [{0}]' -f (Format-NombreCorrida $ultimaDir.Name)) ''
    if (@('s', 'si', 'sí') -contains $rn.ToLower()) { $runDir = $ultimaDir.FullName }
}
New-Item -ItemType Directory -Path $runDir -Force | Out-Null
$logsDir = Join-Path $runDir 'logs'
$envDir  = Join-Path $runDir 'entorno'
New-Item -ItemType Directory -Path $logsDir -Force | Out-Null
Set-LogFile -Path (Join-Path $runDir 'principal.log')
Write-Host ("Carpeta de la corrida: {0}" -f $runDir) -ForegroundColor DarkGray
Write-Log 'INFO' ('Equipo: {0} / {1} | clave: {2} ({3})' -f $clienteTxt, $equipoNombre, $ident.Clave, $ident.Tipo)
Save-EquipoIndice -Job $script:Job

# Fecha de referencia del trabajo (reemplaza el aviso viejo de 1 h / 24 h)
$ref = Select-Referencia -EquipoDir $equipoDir
$script:Job.Desde = $ref.Desde
$script:Job.DesdeTxt = $ref.Texto
Update-IndiceHtml -Job $script:Job

$falla = Read-Default 'Falla reportada o notas (Enter para omitir)' ''

# ---------- 2. Revisión previa (Etapa 0) ----------
Write-Host ''
Write-Host 'Primero reviso la PC (unos segundos)...' -ForegroundColor Gray
& (Join-Path $Root 'Preflight.ps1') -Root $Root -OutDir $envDir

$envJson = Join-Path $envDir 'entorno.json'
$envData = $null
try { $envData = Get-Content -Path $envJson -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json } catch { $envData = $null }
if (-not $envData) {
    Write-Host 'No pude leer el resultado de la revisión previa. No se puede continuar.' -ForegroundColor Red
    exit 1
}
$perfil = [string]$envData.Decision.Perfil
if ($perfil -eq 'Minimo') {
    Write-Host ''
    Write-Host 'Esta PC solo permite el modo mínimo (PowerShell menor a 5.0 o sin PowerShell).' -ForegroundColor Red
    Write-Host 'No se pueden correr las pruebas. Revisá el resumen de arriba.' -ForegroundColor Red
    exit 0
}
if ($perfil -eq 'Restringido') {
    Write-Host ''
    Write-Host 'Atención: perfil Restringido (sin administrador o con lenguaje limitado). Algunas pruebas van a quedar como "no disponibles".' -ForegroundColor Yellow
}

# ---------- Perfil del equipo: Notebook o Escritorio ----------
$tieneBat = $false
if ($envData.Energia) { $tieneBat = [bool]$envData.Energia.TieneBateria }
$det = Get-PerfilDetectado -Chasis ([int]$ident.Chasis) -TieneBateria $tieneBat
$perfilEq = [string]$det.Perfil
$origenPerfil = [string]$det.Origen
if ($entrada -and $entrada.perfilManual -eq $true -and $entrada.perfil) {
    $perfilEq = [string]$entrada.perfil
    $origenPerfil = ('elegido a mano antes; detectado: {0}, {1}' -f $det.Perfil, $det.Origen)
}
Write-Host ''
Write-Host ("Perfil del equipo: {0} ({1})" -f $perfilEq, $origenPerfil) -ForegroundColor Cyan
$rp = (Read-Default 'Enter = aceptar, N = Notebook, E = Escritorio' '').ToLower()
if ($rp -eq 'n') { $perfilEq = 'Notebook' } elseif ($rp -eq 'e') { $perfilEq = 'Escritorio' }
$script:Job.Perfil = $perfilEq
$script:Job.PerfilManual = ($perfilEq -ne [string]$det.Perfil)
Save-EquipoIndice -Job $script:Job
Update-IndiceHtml -Job $script:Job
[void](Write-JsonArchivo -Objeto ([ordered]@{ perfil = $perfilEq; detectado = [string]$det.Perfil; origen = [string]$det.Origen; manual = [bool]$script:Job.PerfilManual; fecha = (Get-Date -Format 'yyyy-MM-dd HH:mm') }) -Ruta (Join-Path $runDir 'perfil.json'))

$script:Ctx.Env = $envData
$script:Ctx.PerfilEquipo = $perfilEq
$script:Ctx.Root = $Root
$script:Ctx.RunDir = $runDir
$script:Ctx.LogsDir = $logsDir
[void](Set-HorasEventos -Job $script:Job)
$script:Ctx.IncluirSfc = $false
# Solo para probar el propio script con tiempos cortos (no usar en trabajo real).
if ($env:DINTECH_ESCALA) { $script:Ctx.Escala = [double]$env:DINTECH_ESCALA; $script:Ctx.IntervaloSeg = 1 }

# ¿Quedó una prueba de estrés sin terminar (apagado o reinicio durante la prueba)?
Test-EstresInterrumpido -Root $Root
# ¿Quedó el driver PawnIO instalado de una corrida anterior?
Test-PawnioPendiente
# ¿Había un diagnóstico de memoria de Windows programado? Se lee el resultado.
Test-DiagnosticoMemoriaPendiente

# Ficha técnica rápida (procesador, placa, RAM, video, discos): se muestra y se guarda desde el principio
$script:Ctx.Ficha = $null
if ($perfil -ne 'Restringido' -or $envData.WMI.Responde) {
    try {
        $script:Ctx.Ficha = Get-FichaTecnica
        Write-Host ''
        Write-Host '=== FICHA RÁPIDA DEL EQUIPO ===' -ForegroundColor Cyan
        Write-Host $script:Ctx.Ficha.Resumen
        Export-FichaTexto -Ficha $script:Ctx.Ficha -Ruta (Join-Path $runDir 'ficha_tecnica.txt')
        Write-Host ("(ficha completa en {0})" -f (Join-Path $runDir 'ficha_tecnica.txt')) -ForegroundColor DarkGray
    } catch { }
}

$equipoTxt = $env:COMPUTERNAME
if ($envData.Hardware -and $envData.Hardware.Modelo) {
    $equipoTxt = ('{0} {1} ({2})' -f $envData.Hardware.Marca, $envData.Hardware.Modelo, $env:COMPUTERNAME)
}
$equipoTxt = ('{0} - {1}' -f $equipoTxt, $perfilEq)
$winTxt = ''
if ($envData.Windows) { $winTxt = ('{0} {1}, build {2}.{3}, {4} bits' -f $envData.Windows.Nombre, $envData.Windows.Version, $envData.Windows.Build, $envData.Windows.Revision, $envData.Windows.Bits) }

# ---------- 3. Menú ----------
function Show-Menu {
    Write-Host ''
    Write-Host '--------------- MENU ---------------' -ForegroundColor Cyan
    Write-Host '  1) Reporte base            (Etapa 1: Windows, drivers, eventos, seguridad, red...)'
    Write-Host '  2) Pruebas de estrés       (Etapa 2: CPU, GPU, CPU+GPU y disco; EXIGE la PC)'
    Write-Host '  3) Pruebas interactivas    (Etapa 3: pantalla, teclado, touchpad, audio, cámara, USB...)'
    Write-Host '  4) Memoria y discos        (Etapa 4: autotests SMART, RAM)'
    Write-Host '  5) Modo entrega            (reporte base rápido + estrés Rápido de 15 min)'
    Write-Host '  6) Todo seguido            (reporte base + estrés + pruebas interactivas)'
    Write-Host '  0) Salir'
    Write-Host ''
}

function Open-ConExplorer {
    # Abre el reporte con explorer.exe: lo lanza el escritorio del usuario y no este proceso elevado,
    # así el navegador no se abre como administrador.
    param([string]$Ruta)
    try {
        $exp = Join-Path $env:SystemRoot 'explorer.exe'
        Start-Process -FilePath $exp -ArgumentList ('"{0}"' -f $Ruta) -ErrorAction Stop
    } catch {
        try { Start-Process -FilePath $Ruta } catch { }
    }
}

function Publish-Reporte {
    # Arma reporte HTML, resumen de texto y JSON de una etapa, muestra el resultado y abre el reporte.
    param($Checks, [string]$Prefijo, [string]$Titulo, $MetaExtra = $null, [switch]$NoAbrir, $Imagenes = @(), $Graficos = @())
    $meta = [ordered]@{
        Version = $script:Version; Cliente = $clienteTxt; Equipo = $equipoTxt; Configuracion = $script:Ctx.Ficha.Resumen; Falla = $falla
        Fecha = (Get-Date -Format 'yyyy-MM-dd HH:mm'); Windows = $winTxt; Perfil = $perfil; Eventos = ('desde {0}' -f $script:Job.DesdeTxt)
    }
    if ($MetaExtra) { foreach ($k in $MetaExtra.Keys) { $meta[$k] = $MetaExtra[$k] } }
    $htmlPath = Join-Path $runDir ("reporte_{0}.html" -f $Prefijo)
    try { New-ReportHtml -Checks $Checks -Meta $meta -Path $htmlPath -Titulo $Titulo -Imagenes $Imagenes -Graficos $Graficos } catch { Write-Log 'FAIL' ('No se pudo generar el HTML: ' + $_.Exception.Message) }
    try { New-ReportText -Checks $Checks -Meta $meta -Path (Join-Path $runDir ("resumen_{0}.txt" -f $Prefijo)) } catch { }
    try { Save-ResultadosJson -Checks $Checks -Meta $meta -Path (Join-Path $runDir ("resultados_{0}.json" -f $Prefijo)) } catch { }
    $cnt = Get-Conteos $Checks
    Save-Corrida -Job $script:Job -RunDir $runDir -Prefijo $Prefijo -Conteos $cnt
    Write-Host ''
    Write-Host ("=== RESULTADO: {0} ===" -f $Titulo) -ForegroundColor Cyan
    Write-Log 'OK'   ('Pruebas OK: {0}' -f $cnt['OK'])
    if ($cnt['WARN'] -gt 0) { Write-Log 'WARN' ('Avisos: {0}' -f $cnt['WARN']) } else { Write-Log 'INFO' 'Avisos: 0' }
    if ($cnt['REVISAR'] -gt 0) { Write-Log 'REVISAR' ('Por revisar (posibles falsos positivos): {0}' -f $cnt['REVISAR']) }
    if ($cnt['FAIL'] -gt 0) { Write-Log 'FAIL' ('Fallas: {0}' -f $cnt['FAIL']) } else { Write-Log 'INFO' 'Fallas: 0' }
    Write-Log 'NA'   ('No disponibles / no probadas: {0}' -f $cnt['NA'])
    $prob = @(Get-Problemas $Checks)
    if ($prob.Count -gt 0) {
        Write-Host ''
        Write-Host 'Para revisar:' -ForegroundColor Yellow
        foreach ($p in $prob) {
            $lvl = [string]$p.Estado
            Write-Log $lvl ('{0} > {1}: {2}' -f $p.Seccion, $p.Nombre, $p.Detalle)
        }
    }
    Write-Host ''
    Write-Log 'INFO' "Reporte: $htmlPath"
    if (-not $NoAbrir) { Open-ConExplorer $htmlPath }
}

function Start-Etapa1 {
    param([switch]$Auto, [switch]$NoAbrir)
    Write-Host ''
    $script:Ctx.IncluirMsinfo = $false
    $script:Ctx.Auto = [bool]$Auto
    if ($Auto) {
        $script:Ctx.IncluirSfc = $false
    } else {
        $script:Ctx.IncluirSfc = Read-SiNo 'Incluir verificación SFC de archivos del sistema (tarda 5 a 15 min)?' $false
        $script:Ctx.IncluirMsinfo = Read-SiNo 'Guardar el inventario completo de Windows (msinfo32, tarda 1 o 2 min)?' $false
    }
    [void](Set-HorasEventos -Job $script:Job)
    Write-Host ("Eventos contados desde: {0}" -f $script:Job.DesdeTxt) -ForegroundColor Gray

    $inicio = Get-Date
    Write-Host ''
    Write-Host '=== ETAPA 1: REPORTE BASE ===' -ForegroundColor Cyan
    Write-Host 'Solo lectura: no cambia nada del equipo.' -ForegroundColor Gray
    $checks = @(Invoke-Etapa1)

    $sfcTxt = 'omitida'
    if ($script:Ctx.IncluirSfc) { $sfcTxt = 'incluida' }
    $meta = [ordered]@{
        Version = $script:Version
        Cliente = $clienteTxt
        Equipo  = $equipoTxt
        Configuracion = $script:Ctx.Ficha.Resumen
        Falla   = $falla
        Fecha   = (Get-Date -Format 'yyyy-MM-dd HH:mm')
        Windows = $winTxt
        Perfil  = $perfil
        Eventos = ('desde {0}' -f $script:Job.DesdeTxt)
        SFC     = $sfcTxt
    }

    $htmlPath = Join-Path $runDir 'reporte.html'
    try { New-ReportHtml -Checks $checks -Meta $meta -Path $htmlPath } catch { Write-Log 'FAIL' ('No se pudo generar el HTML: ' + $_.Exception.Message) }
    try { New-ReportText -Checks $checks -Meta $meta -Path (Join-Path $runDir 'resumen.txt') } catch { Write-Log 'WARN' ('No se pudo generar resumen.txt: ' + $_.Exception.Message) }
    try { Save-ResultadosJson -Checks $checks -Meta $meta -Path (Join-Path $runDir 'resultados.json') } catch { Write-Log 'WARN' ('No se pudo generar resultados.json: ' + $_.Exception.Message) }

    $cnt = Get-Conteos $checks
    Save-Corrida -Job $script:Job -RunDir $runDir -Prefijo 'base' -Conteos $cnt
    $dur = (Get-Date) - $inicio
    Write-Host ''
    Write-Host '=== RESULTADO ===' -ForegroundColor Cyan
    Write-Log 'INFO' ('Duración: {0} min {1} s' -f [int]$dur.TotalMinutes, $dur.Seconds)
    Write-Log 'OK'   ('Pruebas OK: {0}' -f $cnt['OK'])
    if ($cnt['WARN'] -gt 0) { Write-Log 'WARN' ('Avisos: {0}' -f $cnt['WARN']) } else { Write-Log 'INFO' 'Avisos: 0' }
    if ($cnt['REVISAR'] -gt 0) { Write-Log 'REVISAR' ('Por revisar (posibles falsos positivos): {0}' -f $cnt['REVISAR']) }
    if ($cnt['FAIL'] -gt 0) { Write-Log 'FAIL' ('Fallas: {0}' -f $cnt['FAIL']) } else { Write-Log 'INFO' 'Fallas: 0' }
    Write-Log 'NA'   ('No disponibles: {0}' -f $cnt['NA'])

    $prob = @(Get-Problemas $checks)
    if ($prob.Count -gt 0) {
        Write-Host ''
        Write-Host 'Para revisar:' -ForegroundColor Yellow
        foreach ($p in $prob) {
            $lvl = [string]$p.Estado
            Write-Log $lvl ('{0} > {1}' -f $p.Seccion, $p.Nombre)
        }
    }
    Write-Host ''
    Write-Log 'INFO' "Reporte: $htmlPath"
    Write-Log 'INFO' "Carpeta de resultados: $runDir"
    if (-not $NoAbrir) { Open-ConExplorer $htmlPath }
}

function Start-Etapa2 {
    param([string]$ModoPredef = '', [string[]]$FasesPredef = @())
    Write-Host ''
    Write-Host '=== ETAPA 2: PRUEBAS DE ESTRÉS ===' -ForegroundColor Cyan
    Write-Host 'Esta etapa EXIGE la PC al máximo: ruido de ventiladores y calor.' -ForegroundColor Yellow
    Write-Host '  - Conectá el cargador y no tapes la ventilación.' -ForegroundColor Yellow
    Write-Host '  - Cerrá los demás programas. No uses la PC mientras corre.' -ForegroundColor Yellow
    Write-Host '  - Si algo sale mal podés cortar con Ctrl+C: el script cierra las herramientas.' -ForegroundColor Yellow

    $clave = $ModoPredef
    if (-not $clave) {
        Write-Host ''
        foreach ($k in $script:ModosEstres.Keys) {
            $m = $script:ModosEstres[$k]
            $tot = $m.CpuMin + $m.GpuMin + $m.ComboMin + [math]::Ceiling($m.DiscoSeg / 60)
            Write-Host ("  {0}) {1} - aprox. {2} min" -f $k, $m.Nombre, $tot)
        }
        $clave = Read-Default 'Elegí el modo (Enter = 2, Estándar)' '2'
    }
    if (-not $script:ModosEstres.Contains($clave)) { Write-Host 'Modo no válido.' -ForegroundColor Yellow; return }
    $modo = $script:ModosEstres[$clave]

    $fases = $FasesPredef
    if ($fases.Count -eq 0) {
        Write-Host ''
        Write-Host '  1) Todas las fases   2) Solo CPU   3) Solo GPU   4) Solo CPU+GPU   5) Solo disco'
        Write-Host '  6) Solo prueba de GPU y VRAM (opcional: llena y verifica la memoria de video de una placa dedicada)'
        $f = Read-Default 'Fases (Enter = todas)' '1'
        switch ($f) {
            '2' { $fases = @('CPU') }
            '3' { $fases = @('GPU') }
            '4' { $fases = @('COMBO') }
            '5' { $fases = @('DISCO') }
            '6' {
                $fases = @('GPUPROPIA')
                $mbt = (Read-Host ('MB de memoria de video a verificar (Enter = {0})' -f $script:GpuPropiaMB)).Trim()
                $mbn = 0
                if ($mbt -and [int]::TryParse($mbt, [ref]$mbn) -and $mbn -ge 64 -and $mbn -le 8192) { $script:GpuPropiaMB = $mbn }
            }
            default {
                $fases = @('CPU', 'GPU', 'COMBO', 'DISCO')
                # la prueba de GPU y VRAM es opcional: solo entra en «todas» si está instalada
                try { if ((Test-GpuPropiaDisponible).Ok) { $fases = @('CPU', 'GPU', 'GPUPROPIA', 'COMBO', 'DISCO') } } catch { }
            }
        }
    }
    $min = 0
    if ($fases -contains 'CPU') { $min += $modo.CpuMin }
    if ($fases -contains 'GPU') { $min += $modo.GpuMin }
    if ($fases -contains 'GPUPROPIA') { $min += [math]::Min($modo.GpuMin, 10) }
    if ($fases -contains 'COMBO') { $min += $modo.ComboMin }
    if ($fases -contains 'DISCO') { $min += [math]::Ceiling($modo.DiscoSeg / 60) }
    if (-not $ModoPredef) {
        Write-Host ''
        if (-not (Read-SiNo ("Se va a exigir la PC durante unos {0} minutos. Continuar?" -f $min) $false)) { Write-Host 'Cancelado.'; return }
    }

    $script:Ctx.Auto = [bool]$ModoPredef
    $inicio = Get-Date
    $res = Invoke-Etapa2 -Modo $modo -Fases $fases
    $checks = @($res.Checks)

    $sensTxt = ''
    $sc = @($checks | Where-Object { $_.Id -eq 'e2.sensores' })
    if ($sc.Count -gt 0) { $sensTxt = $sc[0].Detalle }
    $meta = [ordered]@{
        Version = $script:Version
        Cliente = $clienteTxt
        Equipo  = $equipoTxt
        Configuracion = $script:Ctx.Ficha.Resumen
        Falla   = $falla
        Fecha   = (Get-Date -Format 'yyyy-MM-dd HH:mm')
        Windows = $winTxt
        Perfil  = $perfil
        Modo    = $modo.Nombre
        Sensores = $sensTxt
        Eventos = ('desde {0}' -f $script:Job.DesdeTxt)
    }
    $htmlPath = Join-Path $runDir 'reporte_estres.html'
    try { New-ReportHtml -Checks $checks -Meta $meta -Path $htmlPath -Graficos $res.Graficos -Imagenes $res.Imagenes -Titulo 'Reporte de pruebas de estrés' } catch { Write-Log 'FAIL' ('No se pudo generar el HTML: ' + $_.Exception.Message) }
    try { New-ReportText -Checks $checks -Meta $meta -Path (Join-Path $runDir 'resumen_estres.txt') } catch { }
    try { Save-ResultadosJson -Checks $checks -Meta $meta -Path (Join-Path $runDir 'resultados_estres.json') } catch { }

    $cnt = Get-Conteos $checks
    Save-Corrida -Job $script:Job -RunDir $runDir -Prefijo 'estres' -Conteos $cnt
    $dur = (Get-Date) - $inicio
    Write-Host ''
    Write-Host '=== RESULTADO DEL ESTRÉS ===' -ForegroundColor Cyan
    Write-Log 'INFO' ('Duración: {0} min {1} s' -f [int]$dur.TotalMinutes, $dur.Seconds)
    Write-Log 'OK'   ('Pruebas OK: {0}' -f $cnt['OK'])
    if ($cnt['WARN'] -gt 0) { Write-Log 'WARN' ('Avisos: {0}' -f $cnt['WARN']) } else { Write-Log 'INFO' 'Avisos: 0' }
    if ($cnt['REVISAR'] -gt 0) { Write-Log 'REVISAR' ('Por revisar (posibles falsos positivos): {0}' -f $cnt['REVISAR']) }
    if ($cnt['FAIL'] -gt 0) { Write-Log 'FAIL' ('Fallas: {0}' -f $cnt['FAIL']) } else { Write-Log 'INFO' 'Fallas: 0' }
    Write-Log 'NA'   ('No disponibles: {0}' -f $cnt['NA'])
    $prob = @(Get-Problemas $checks)
    if ($prob.Count -gt 0) {
        Write-Host ''
        Write-Host 'Para revisar:' -ForegroundColor Yellow
        foreach ($p in $prob) {
            $lvl = [string]$p.Estado
            Write-Log $lvl ('{0} > {1}: {2}' -f $p.Seccion, $p.Nombre, $p.Detalle)
        }
    }
    Write-Host ''
    Write-Log 'INFO' "Reporte: $htmlPath"
    Open-ConExplorer $htmlPath
}

function Start-Etapa3 {
    param([switch]$NoAbrir)
    Write-Host ''
    Write-Host '=== ETAPA 3: PRUEBAS INTERACTIVAS ===' -ForegroundColor Cyan
    Write-Host 'Pruebas que hacés vos mirando y tocando el equipo. Se abren páginas en el navegador y después te pregunto el resultado.' -ForegroundColor Gray
    $esNb = ($script:Ctx.PerfilEquipo -eq 'Notebook')
    Write-Host ("Perfil del equipo: {0}" -f $script:Ctx.PerfilEquipo) -ForegroundColor Gray
    $checks = @(Invoke-Etapa3 -EsNotebook $esNb)
    Publish-Reporte -Checks $checks -Prefijo 'interactivo' -Titulo 'Reporte de pruebas interactivas' -NoAbrir:$NoAbrir -Imagenes @($script:Ctx.ImagenesInteractivas)
}

function Start-Etapa4 {
    Write-Host ''
    Write-Host '=== ETAPA 4: MEMORIA Y DISCOS ===' -ForegroundColor Cyan
    $acum = @()
    $script:Ctx.GraficosSuperficie = New-Object System.Collections.ArrayList
    $fin = $false
    while (-not $fin) {
        Write-Host ''
        Write-Host '  1) Autotest SMART corto de los discos       (unos minutos)'
        Write-Host '  2) Autotest SMART extendido                 (puede tardar horas)'
        Write-Host '  3) Leer resultados de autotests SMART       (los ya hechos)'
        Write-Host '  4) RAM dentro de Windows                    (prueba propia con patrones; sin pendrive)'
        Write-Host '  5) Diagnóstico de memoria de Windows        (REINICIA la PC; sin pendrive; prueba toda la RAM)'
        Write-Host '  6) MemTest86: preparar pendrive / importar reporte'
        Write-Host '  7) RAM: Prime95 con FFT grandes             (exige el controlador de memoria)'
        Write-Host '  8) Superficie de un disco                   (solo lectura: sectores ilegibles o lentos; muestreo o completo)'
        Write-Host '  0) Terminar y generar el reporte'
        $o = (Read-Host 'Elegí una opción').Trim()
        switch ($o) {
            '1' { $acum += @(Invoke-AutotestSmart -Tipo 'short' -MaxMin 20) }
            '2' {
                $h = Read-Default 'Máximo de horas a esperar (Enter = 4)' '4'
                $hn = 4
                if (-not [int]::TryParse($h, [ref]$hn) -or $hn -lt 1) { $hn = 4 }
                $acum += @(Invoke-AutotestSmart -Tipo 'long' -MaxMin ($hn * 60))
            }
            '3' { $acum += @(Read-AutotestsSmartExistentes) }
            '4' {
                $m = Read-Default 'Minutos de prueba de RAM (Enter = 15)' '15'
                $mn = 15
                if (-not [int]::TryParse($m, [ref]$mn) -or $mn -lt 1) { $mn = 15 }
                Write-Host 'Reserva el 70% de la memoria libre: cerrá los demás programas antes de empezar.' -ForegroundColor Yellow
                if (Read-SiNo ("Se va a exigir la RAM durante unos {0} minutos. Continuar?" -f $mn) $false) {
                    $script:Ctx.Estres = @{ Inicio = (Get-Date); Muestras = (New-Object System.Collections.ArrayList); Fases = (New-Object System.Collections.ArrayList); Capturas = (New-Object System.Collections.ArrayList) }
                    $acum += @(Invoke-RamTestPropio -Minutos $mn -Porcentaje 70)
                    Clear-EstadoEstres
                }
            }
            '7' {
                $m = Read-Default 'Minutos de prueba con Prime95 (Enter = 15)' '15'
                $mn = 15
                if (-not [int]::TryParse($m, [ref]$mn) -or $mn -lt 1) { $mn = 15 }
                $modoRam = @{ Id = 'Ram'; Nombre = 'RAM en Windows (Prime95)'; CpuMin = 0; GpuMin = 0; ComboMin = 0; DiscoSeg = 0; RamMin = $mn }
                if (Read-SiNo ("Se va a exigir la PC durante unos {0} minutos. Continuar?" -f $mn) $false) {
                    $res = Invoke-Etapa2 -Modo $modoRam -Fases @('RAM') -SinDriver
                    $acum += @($res.Checks)
                }
            }
            '5' { $acum += @(Start-DiagnosticoMemoriaWindows) }
            '8' { $acum += @(Invoke-SuperficieDisco) }
            '6' {
                Write-Host '  1) Preparar el pendrive de MemTest86 (abre imageUSB; BORRA ese pendrive)'
                Write-Host '  2) Importar el reporte de MemTest86 desde el pendrive'
                $s = (Read-Host 'Elegí una opción').Trim()
                if ($s -eq '1') { $acum += @(Open-ImageUsbMemtest86) }
                elseif ($s -eq '2') { $acum += @(Import-ReporteMemtest86) }
            }
            '0' { $fin = $true }
            default { Write-Host 'Opción no válida.' -ForegroundColor Yellow }
        }
    }
    if ($acum.Count -gt 0) {
        Publish-Reporte -Checks $acum -Prefijo 'memoria_discos' -Titulo 'Reporte de memoria y discos' -Graficos @($script:Ctx.GraficosSuperficie)
    } else {
        Write-Host 'No se hizo ninguna prueba.' -ForegroundColor Gray
    }
}

$salir = $false
while (-not $salir) {
    Show-Menu
    $op = Read-Host 'Elegí una opción'
    switch ($op.Trim()) {
        '1' { Start-Etapa1 }
        '2' { Start-Etapa2 }
        '3' { Start-Etapa3 }
        '4' { Start-Etapa4 }
        '5' {
            Write-Host 'Modo entrega: reporte base rápido (sin SFC) y estrés Rápido de 15 minutos.' -ForegroundColor Gray
            Start-Etapa1 -Auto -NoAbrir
            Start-Etapa2 -ModoPredef '1' -FasesPredef @('CPU', 'GPU', 'COMBO', 'DISCO')
        }
        '6' {
            Start-Etapa1 -NoAbrir
            Start-Etapa2
            Start-Etapa3
        }
        '0' { $salir = $true }
        default { Write-Host 'Opción no válida.' -ForegroundColor Yellow }
    }
}
Write-Host ''
