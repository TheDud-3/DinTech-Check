# Equipo.ps1 - Paso 3 (v0.9): identidad del equipo, indice de clientes, carpetas por corrida,
# fecha de referencia por trabajo y perfil Notebook / Escritorio.
# Compatible con Windows PowerShell 5.0 o superior (sin sintaxis de PowerShell 7).
# Requiere Common.ps1 (Write-Log). Guardar siempre como UTF-8 con BOM.

# ---------------------------------------------------------------- utilidades

function Test-ValorGenerico {
    # $true si el valor SMBIOS esta vacio o es un relleno de fabrica (no sirve para identificar un equipo).
    param([string]$Valor)
    if ([string]::IsNullOrWhiteSpace($Valor)) { return $true }
    $t = $Valor.Trim()
    if ($t -match '^[0\-\s]+$') { return $true }
    if ($t -match '^[Ff\-\s]+$') { return $true }
    if ($t -match '^(.)\1*$') { return $true }
    if ($t -match 'to be filled|default string|^default|^none$|not specified|not applicable|system serial|system product|^o\.e\.m|unknown|^n/?a$|1234567890|0123456789|^123456789$') { return $true }
    if ($t -match '^(03000200-0400-0500-0006-000700080009|00020003-0004-0005-0006-000700080009|12345678-1234-5678-90ab-cddeefaabbcc)$') { return $true }
    return $false
}

function Get-CimPrimero {
    param([string]$Clase)
    $r = $null
    try { $r = Get-CimInstance -ClassName $Clase -OperationTimeoutSec 15 -ErrorAction Stop } catch { $r = $null }
    foreach ($item in @($r)) { if ($item) { return $item } }
    return $null
}

function Get-NombreCarpeta {
    # Nombre seguro para carpeta de Windows: sin caracteres prohibidos, espacios como guiones, largo acotado.
    param([string]$Texto, [string]$Vacio = 'SinNombre', [int]$Max = 30)
    $t = [string]$Texto
    $t = $t -replace '[\\/:*?"<>|\x00-\x1f]', ''
    $t = $t -replace '\s+', '-'
    $t = ($t -replace '-{2,}', '-').Trim('-', '.')
    if ($t.Length -gt $Max) { $t = $t.Substring(0, $Max).Trim('-', '.') }
    if (-not $t) { $t = $Vacio }
    return $t
}

function ConvertTo-HtmlTexto {
    param($Texto)
    return [System.Net.WebUtility]::HtmlEncode([string]$Texto)
}

function Read-JsonArchivo {
    param([string]$Ruta)
    if (-not (Test-Path -LiteralPath $Ruta)) { return $null }
    try { return (Get-Content -LiteralPath $Ruta -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json) } catch { return $null }
}

function Write-JsonArchivo {
    # Escribe a un temporal y lo mueve: si se corta la luz no queda un JSON a medias.
    param($Objeto, [string]$Ruta, [int]$Profundidad = 6)
    try {
        $json = $Objeto | ConvertTo-Json -Depth $Profundidad
        $tmp = $Ruta + '.tmp'
        [System.IO.File]::WriteAllText($tmp, $json, (New-Object System.Text.UTF8Encoding($false)))
        Move-Item -LiteralPath $tmp -Destination $Ruta -Force -ErrorAction Stop
        return $true
    } catch {
        return $false
    }
}

function ConvertTo-Dic {
    # PSCustomObject (de ConvertFrom-Json) -> diccionario ordenado editable.
    param($Obj)
    $d = [ordered]@{}
    if ($null -eq $Obj) { return $d }
    foreach ($p in $Obj.PSObject.Properties) {
        $v = $p.Value
        if ($v -is [System.Management.Automation.PSCustomObject]) { $v = ConvertTo-Dic $v }
        $d[$p.Name] = $v
    }
    return $d
}

function Get-Cnt {
    param($Conteos, [string]$Clave)
    $v = $null
    try { $v = $Conteos[$Clave] } catch { $v = $null }
    if ($v) { return [int]$v }
    return 0
}

function Format-NombreCorrida {
    # 2026-11-17_1430 -> 2026-11-17 14:30
    param([string]$Nombre)
    if ($Nombre -match '^(\d{4}-\d{2}-\d{2})_(\d{2})(\d{2})$') { return ('{0} {1}:{2}' -f $Matches[1], $Matches[2], $Matches[3]) }
    return $Nombre
}

# ---------------------------------------------------------------- identidad del equipo

function Get-IdentidadEquipo {
    # Clave = UUID de SMBIOS; si es generico o vacio, numero de serie; si no, placa + modelo.
    # NUNCA el nombre de la PC (cambia al reinstalar Windows). Sin clave: no se recuerda el equipo.
    $id = [ordered]@{ Clave = ''; Tipo = ''; Uuid = ''; Serie = ''; Placa = ''; Marca = ''; Modelo = ''; Chasis = 0 }
    $cs   = Get-CimPrimero 'Win32_ComputerSystem'
    $csp  = Get-CimPrimero 'Win32_ComputerSystemProduct'
    $bios = Get-CimPrimero 'Win32_BIOS'
    $bb   = Get-CimPrimero 'Win32_BaseBoard'
    $enc  = Get-CimPrimero 'Win32_SystemEnclosure'
    if ($cs) {
        if (-not (Test-ValorGenerico ([string]$cs.Manufacturer))) { $id.Marca = ([string]$cs.Manufacturer).Trim() }
        if (-not (Test-ValorGenerico ([string]$cs.Model))) { $id.Modelo = ([string]$cs.Model).Trim() }
    }
    if ($bb -and -not (Test-ValorGenerico ([string]$bb.Product))) { $id.Placa = ([string]$bb.Product).Trim() }
    if ($csp -and -not (Test-ValorGenerico ([string]$csp.UUID))) { $id.Uuid = ([string]$csp.UUID).Trim() }
    if ($csp -and -not (Test-ValorGenerico ([string]$csp.IdentifyingNumber))) {
        $id.Serie = ([string]$csp.IdentifyingNumber).Trim()
    } elseif ($bios -and -not (Test-ValorGenerico ([string]$bios.SerialNumber))) {
        $id.Serie = ([string]$bios.SerialNumber).Trim()
    }
    if ($enc -and $enc.ChassisTypes) { try { $id.Chasis = [int]@($enc.ChassisTypes)[0] } catch { } }

    if ($id.Uuid) {
        $id.Clave = 'uuid:' + $id.Uuid.ToLower(); $id.Tipo = 'UUID de SMBIOS'
    } elseif ($id.Serie) {
        $id.Clave = 'serie:' + $id.Serie.ToUpper(); $id.Tipo = 'número de serie'
    } elseif ($id.Placa -or $id.Modelo) {
        $pm = ('{0}|{1}' -f $id.Placa, $id.Modelo).ToLower() -replace '\s+', ' '
        $id.Clave = 'placa:' + $pm; $id.Tipo = 'placa + modelo'
    }
    return $id
}

# ---------------------------------------------------------------- indice Reportes\_indice.json

function Read-Indice {
    # Devuelve un diccionario ordenado clave -> datos del equipo (vacio si no hay indice).
    param([string]$Ruta)
    $eq = [ordered]@{}
    $raw = Read-JsonArchivo $Ruta
    if ($raw -and $raw.equipos) {
        foreach ($p in $raw.equipos.PSObject.Properties) { $eq[$p.Name] = ConvertTo-Dic $p.Value }
    }
    return $eq
}

function Save-Indice {
    param([string]$Ruta, $Equipos)
    $obj = [ordered]@{ version = 1; actualizado = (Get-Date -Format 'yyyy-MM-dd HH:mm'); equipos = $Equipos }
    return (Write-JsonArchivo -Objeto $obj -Ruta $Ruta -Profundidad 6)
}

function Resolve-CarpetaEquipo {
    # Si otro equipo (otra clave) del mismo cliente ya usa ese nombre de carpeta, agrega -2, -3...
    param($Indice, [string]$Clave, [string]$CarpetaCliente, [string]$CarpetaEquipo)
    $base = $CarpetaEquipo
    $n = 1
    $libre = $false
    while (-not $libre) {
        $libre = $true
        foreach ($k in @($Indice.Keys)) {
            if ($k -eq $Clave) { continue }
            $e = $Indice[$k]
            if ([string]$e.carpetaCliente -eq $CarpetaCliente -and [string]$e.carpetaEquipo -eq $CarpetaEquipo) { $libre = $false; break }
        }
        if (-not $libre) { $n++; $CarpetaEquipo = ('{0}-{1}' -f $base, $n) }
    }
    return $CarpetaEquipo
}

function Save-EquipoIndice {
    # Registra o actualiza cliente, equipo, carpetas y perfil. Conserva la ultima corrida ya guardada.
    param($Job)
    if (-not $Job.Clave) { return }
    try {
        $idx = Read-Indice $Job.IndicePath
        $e = $null
        if ($idx.Contains($Job.Clave)) { $e = $idx[$Job.Clave] } else { $e = [ordered]@{}; $e['primeraVez'] = (Get-Date -Format 'yyyy-MM-dd HH:mm') }
        $e['cliente'] = [string]$Job.Cliente
        $e['equipo'] = [string]$Job.Equipo
        $e['carpetaCliente'] = [string]$Job.CarpetaCliente
        $e['carpetaEquipo'] = [string]$Job.CarpetaEquipo
        $e['claveTipo'] = [string]$Job.TipoClave
        if ($Job.Perfil) { $e['perfil'] = [string]$Job.Perfil; $e['perfilManual'] = [bool]$Job.PerfilManual }
        $idx[$Job.Clave] = $e
        [void](Save-Indice -Ruta $Job.IndicePath -Equipos $idx)
    } catch {
        Write-Log 'WARN' ('No se pudo actualizar el índice de equipos: ' + $_.Exception.Message)
    }
}

# ---------------------------------------------------------------- carpetas y corridas

function Get-CorridasDir {
    # Carpetas de corrida del equipo (AAAA-MM-DD_HHMM), de la mas vieja a la mas nueva.
    param([string]$EquipoDir)
    if (-not (Test-Path -LiteralPath $EquipoDir)) { return @() }
    $l = @(Get-ChildItem -LiteralPath $EquipoDir -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^\d{4}-\d{2}-\d{2}_\d{4}$' } | Sort-Object Name)
    return $l
}

function Get-ResultadoGlobal {
    param($Etapas)
    if (-not $Etapas -or @($Etapas.Keys).Count -eq 0) { return 'sin resultados' }
    $f = 0; $r = 0; $a = 0
    foreach ($k in @($Etapas.Keys)) {
        $f += [int]$Etapas[$k]['FALLA']; $r += [int]$Etapas[$k]['REVISAR']; $a += [int]$Etapas[$k]['AVISO']
    }
    if ($f -gt 0) { return 'FALLA' }
    if ($r -gt 0) { return 'REVISAR' }
    if ($a -gt 0) { return 'AVISO' }
    return 'OK'
}

function Save-Corrida {
    # Guarda corrida.json (resultado por etapa), actualiza la ultima corrida del indice y rehace index.html del equipo.
    param($Job, [string]$RunDir, [string]$Prefijo, $Conteos)
    try {
        $ruta = Join-Path $RunDir 'corrida.json'
        $prev = Read-JsonArchivo $ruta
        $etapas = [ordered]@{}
        if ($prev -and $prev.etapas) {
            foreach ($p in $prev.etapas.PSObject.Properties) { $etapas[$p.Name] = ConvertTo-Dic $p.Value }
        }
        $etapas[$Prefijo] = [ordered]@{
            fecha   = (Get-Date -Format 'yyyy-MM-dd HH:mm')
            OK      = (Get-Cnt $Conteos 'OK')
            AVISO   = (Get-Cnt $Conteos 'WARN')
            REVISAR = (Get-Cnt $Conteos 'REVISAR')
            FALLA   = (Get-Cnt $Conteos 'FAIL')
            NA      = (Get-Cnt $Conteos 'NA')
        }
        $res = Get-ResultadoGlobal $etapas
        $nombre = Split-Path -Leaf $RunDir
        $obj = [ordered]@{
            corrida     = $nombre
            fecha       = (Format-NombreCorrida $nombre)
            resultado   = $res
            perfil      = [string]$Job.Perfil
            contarDesde = [string]$Job.DesdeTxt
            etapas      = $etapas
        }
        [void](Write-JsonArchivo -Objeto $obj -Ruta $ruta)
        if ($Job.Clave) {
            $idx = Read-Indice $Job.IndicePath
            if ($idx.Contains($Job.Clave)) {
                $idx[$Job.Clave]['ultimaCorrida'] = [ordered]@{ fecha = (Format-NombreCorrida $nombre); carpeta = $nombre; resultado = $res }
                [void](Save-Indice -Ruta $Job.IndicePath -Equipos $idx)
            }
        }
        Update-IndiceHtml -Job $Job
    } catch {
        Write-Log 'WARN' ('No se pudo guardar el resultado de la corrida: ' + $_.Exception.Message)
    }
}

function Update-IndiceHtml {
    # index.html del equipo: lista de corridas con su resultado y enlaces a los reportes.
    param($Job)
    try {
        $dir = $Job.EquipoDir
        $ref = Read-JsonArchivo (Join-Path $dir 'referencia.json')
        $refTxt = '(sin definir)'
        if ($ref -and $ref.desde) { $refTxt = [string]$ref.desde }
        $sb = New-Object System.Text.StringBuilder
        $cli = [string]$Job.Cliente
        if (-not $cli) { $cli = '(sin nombre)' }
        [void]$sb.AppendLine('<!DOCTYPE html><html lang="es"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">')
        [void]$sb.AppendLine('<title>DinTech-Check - ' + (ConvertTo-HtmlTexto $cli) + ' / ' + (ConvertTo-HtmlTexto $Job.Equipo) + '</title>')
        [void]$sb.AppendLine('<style>:root{color-scheme:light dark}body{font-family:Segoe UI,Arial,sans-serif;margin:24px;max-width:1000px}table{border-collapse:collapse;width:100%}th,td{border-bottom:1px solid #8884;padding:8px;text-align:left;vertical-align:top}.b{display:inline-block;padding:2px 10px;border-radius:10px;color:#fff;font-weight:600}.OK{background:#2e7d32}.AVISO{background:#b26a00}.REVISAR{background:#7b1fa2}.FALLA{background:#c62828}.sin{background:#757575}a{margin-right:10px}</style></head><body>')
        [void]$sb.AppendLine('<h1>' + (ConvertTo-HtmlTexto $cli) + ' / ' + (ConvertTo-HtmlTexto $Job.Equipo) + '</h1>')
        [void]$sb.AppendLine('<p>Tipo de equipo: <b>' + (ConvertTo-HtmlTexto $Job.Perfil) + '</b> &middot; Eventos contados desde: <b>' + (ConvertTo-HtmlTexto $refTxt) + '</b></p>')
        [void]$sb.AppendLine('<table><tr><th>Corrida</th><th>Resultado</th><th>Detalle</th><th>Reportes</th></tr>')
        $dirs = @(Get-CorridasDir $dir)
        [array]::Reverse($dirs)
        $reps = @(
            @('reporte.html', 'Base'), @('reporte_estres.html', 'Estrés'),
            @('reporte_interactivo.html', 'Interactivas'), @('reporte_memoria_discos.html', 'Memoria y discos'),
            @('resumen_cliente.html', 'Resumen cliente'), @('resumen_cliente.pdf', 'PDF')
        )
        foreach ($d in $dirs) {
            $c = Read-JsonArchivo (Join-Path $d.FullName 'corrida.json')
            $res = 'sin resultados'
            $det = ''
            if ($c -and $c.resultado) {
                $res = [string]$c.resultado
                $tot = @{ OK = 0; AVISO = 0; REVISAR = 0; FALLA = 0 }
                if ($c.etapas) {
                    foreach ($p in $c.etapas.PSObject.Properties) {
                        foreach ($k in @('OK', 'AVISO', 'REVISAR', 'FALLA')) { $tot[$k] += [int]$p.Value.$k }
                    }
                }
                $det = ('{0} OK, {1} avisos, {2} por revisar, {3} fallas' -f $tot['OK'], $tot['AVISO'], $tot['REVISAR'], $tot['FALLA'])
            }
            $cls = $res
            if ($res -eq 'sin resultados') { $cls = 'sin' }
            $links = ''
            foreach ($r in $reps) {
                if (Test-Path -LiteralPath (Join-Path $d.FullName $r[0])) {
                    $links += ('<a href="{0}/{1}">{2}</a>' -f $d.Name, $r[0], (ConvertTo-HtmlTexto $r[1]))
                }
            }
            if (-not $links) { $links = '-' }
            [void]$sb.AppendLine(('<tr><td>{0}</td><td><span class="b {1}">{2}</span></td><td>{3}</td><td>{4}</td></tr>' -f (ConvertTo-HtmlTexto (Format-NombreCorrida $d.Name)), $cls, (ConvertTo-HtmlTexto $res), (ConvertTo-HtmlTexto $det), $links))
        }
        [void]$sb.AppendLine('</table></body></html>')
        [System.IO.File]::WriteAllText((Join-Path $dir 'index.html'), $sb.ToString(), (New-Object System.Text.UTF8Encoding($true)))
    } catch {
        Write-Log 'WARN' ('No se pudo generar index.html del equipo: ' + $_.Exception.Message)
    }
}

# ---------------------------------------------------------------- fecha de referencia por trabajo

function Select-Referencia {
    # Pregunta desde cuando contar eventos y lo guarda en <equipo>\referencia.json (por trabajo, no por hardware).
    param([string]$EquipoDir)
    $ruta = Join-Path $EquipoDir 'referencia.json'
    $fmt = 'yyyy-MM-dd HH:mm'
    $ci = [System.Globalization.CultureInfo]::InvariantCulture
    $ahora = Get-Date
    $guardada = $null
    $ref = Read-JsonArchivo $ruta
    if ($ref -and $ref.desde) {
        $dt = [datetime]::MinValue
        if ([datetime]::TryParseExact([string]$ref.desde, $fmt, $ci, [System.Globalization.DateTimeStyles]::None, [ref]$dt)) {
            $guardada = @{ Desde = $dt; Modo = [string]$ref.modo }
        }
    }
    $etiquetas = @{ ahora = 'ahora, recién reparado'; ultimos7 = 'últimos 7 días'; fecha = 'fecha elegida' }

    Write-Host ''
    Write-Host '¿Contar eventos desde?' -ForegroundColor Cyan
    Write-Host '  1) ahora (recién reparado)'
    Write-Host '  2) últimos 7 días'
    Write-Host '  3) otra fecha'
    $desde = $null
    $modo = ''
    if ($guardada) {
        $et = [string]$etiquetas[$guardada.Modo]
        if (-not $et) { $et = 'guardada' }
        $op = (Read-Host ('Elegí 1, 2 o 3 (Enter = mantener la guardada: {0}, {1})' -f $guardada.Desde.ToString($fmt), $et)).Trim()
        if (-not $op) { $desde = $guardada.Desde; $modo = $guardada.Modo }
    } else {
        $op = (Read-Host 'Elegí 1, 2 o 3 (Enter = 1)').Trim()
        if (-not $op) { $op = '1' }
    }
    if (-not $desde) {
        if ($op -eq '2') {
            $desde = $ahora.AddDays(-7); $modo = 'ultimos7'
        } elseif ($op -eq '3') {
            $formatos = [string[]]@('yyyy-MM-dd HH:mm', 'yyyy-MM-dd', 'dd/MM/yyyy HH:mm', 'dd/MM/yyyy', 'd/M/yyyy HH:mm', 'd/M/yyyy')
            for ($i = 0; $i -lt 3; $i++) {
                $t = (Read-Host 'Fecha (AAAA-MM-DD, o AAAA-MM-DD HH:mm)').Trim()
                if (-not $t) { break }
                $dt2 = [datetime]::MinValue
                if ([datetime]::TryParseExact($t, $formatos, $ci, [System.Globalization.DateTimeStyles]::None, [ref]$dt2)) {
                    if ($dt2 -le $ahora) { $desde = $dt2; $modo = 'fecha'; break }
                    Write-Host 'Esa fecha es futura.' -ForegroundColor Yellow
                } else {
                    Write-Host 'No entendí la fecha.' -ForegroundColor Yellow
                }
            }
            if (-not $desde) { Write-Host 'Sin fecha válida: uso "ahora".' -ForegroundColor Yellow }
        }
        if (-not $desde) { $desde = $ahora; $modo = 'ahora' }
        [void](Write-JsonArchivo -Objeto ([ordered]@{ desde = $desde.ToString($fmt); modo = $modo; definida = $ahora.ToString($fmt) }) -Ruta $ruta)
    }
    $etq = [string]$etiquetas[$modo]
    if (-not $etq) { $etq = 'guardada' }
    return @{ Desde = $desde; Modo = $modo; Texto = ('{0} ({1})' -f $desde.ToString($fmt), $etq) }
}

function Set-HorasEventos {
    # Puente con Etapa 1: los modulos de eventos filtran por horas (Ctx.HorasEventos); ademas se deja la fecha exacta en Ctx.DesdeEventos.
    param($Job)
    $h = [int][math]::Ceiling(((Get-Date) - $Job.Desde).TotalHours)
    if ($h -lt 1) { $h = 1 }
    $script:Ctx.HorasEventos = $h
    $script:Ctx.DesdeEventos = $Job.Desde
    return $h
}

# ---------------------------------------------------------------- perfil Notebook / Escritorio

function Get-PerfilDetectado {
    # Win32_SystemEnclosure.ChassisTypes manda; la bateria desempata cuando el chasis no es concluyente
    # (una bateria en un chasis de escritorio suele ser un UPS, por eso no lo cambia).
    param([int]$Chasis = 0, [bool]$TieneBateria = $false)
    $nb  = @(8, 9, 10, 11, 12, 14, 30, 31, 32)
    $esc = @(3, 4, 5, 6, 7, 13, 15, 16, 35, 36)
    $bat = 'sin batería'
    if ($TieneBateria) { $bat = 'con batería' }
    if ($nb -contains $Chasis)  { return @{ Perfil = 'Notebook';   Origen = ('chasis {0}, {1}' -f $Chasis, $bat) } }
    if ($esc -contains $Chasis) { return @{ Perfil = 'Escritorio'; Origen = ('chasis {0}, {1}' -f $Chasis, $bat) } }
    $p = 'Escritorio'
    if ($TieneBateria) { $p = 'Notebook' }
    return @{ Perfil = $p; Origen = ('chasis {0} no concluyente, {1}' -f $Chasis, $bat) }
}
