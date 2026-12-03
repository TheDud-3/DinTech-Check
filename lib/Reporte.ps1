# Reporte.ps1 - Genera el reporte HTML (semáforo), el resumen en texto y el JSON
# v1.5 (Paso 9): banner de veredicto, conclusión hardware/sistema, "Qué hacer", orden y notas,
# resumen de una página para WhatsApp (HTML y PDF experimental con Edge), cobertura de RAM,
# índice de historial por equipo y modo oscuro.
# Compatible con Windows PowerShell 5.0 o superior. Guardar siempre como UTF-8 con BOM.

$script:LibDir = $PSScriptRoot
if (-not $script:LibDir) {
    try { $script:LibDir = Split-Path -Parent $MyInvocation.MyCommand.Path } catch { $script:LibDir = '' }
}

function HE {
    param($Text)
    return [System.Net.WebUtility]::HtmlEncode([string]$Text)
}

function Get-Conteos {
    param($Checks)
    $r = [ordered]@{ OK = 0; WARN = 0; REVISAR = 0; FAIL = 0; NA = 0; INFO = 0; MANUAL = 0 }
    foreach ($c in $Checks) {
        if ($r.Contains($c.Estado)) { $r[$c.Estado] = $r[$c.Estado] + 1 }
    }
    return $r
}

function Get-PeorEstado {
    param($Checks)
    $peor = 'OK'
    foreach ($c in $Checks) {
        if ($c.Estado -eq 'FAIL') { return 'FAIL' }
        if ($c.Estado -eq 'REVISAR') { $peor = 'REVISAR' }
        if ($c.Estado -eq 'WARN' -and $peor -ne 'REVISAR') { $peor = 'WARN' }
    }
    return $peor
}

function Get-Problemas {
    # Fallas, puntos a revisar y avisos, en ese orden (para los resúmenes de texto y de consola).
    param($Checks)
    $orden = @{ FAIL = 0; REVISAR = 1; WARN = 2 }
    return @($Checks | Where-Object { $orden.ContainsKey([string]$_.Estado) } | Sort-Object @{ Expression = { $orden[[string]$_.Estado] } })
}

function Get-IconoHtml {
    param([string]$Estado)
    switch ($Estado) {
        'OK'     { return '&#x2705;' }
        'WARN'   { return '&#x26A0;&#xFE0F;' }
        'REVISAR' { return '&#x1F50E;' }
        'FAIL'   { return '&#x274C;' }
        'NA'     { return '&#x2796;' }
        'INFO'   { return '&#x2139;&#xFE0F;' }
        'MANUAL' { return '&#x2610;' }
    }
    return ''
}

# ------------------------------------------------------------------ Paso 9: utilidades

function Get-Campo {
    # Lee una propiedad de un hashtable o de un objeto (los chequeos pueden venir de memoria o del JSON).
    param($Obj, [string]$Name)
    if ($null -eq $Obj) { return $null }
    if ($Obj -is [System.Collections.IDictionary]) {
        if ($Obj.Contains($Name)) { return $Obj[$Name] }
        return $null
    }
    $p = $Obj.PSObject.Properties[$Name]
    if ($p) { return $p.Value }
    return $null
}

function Remove-Acentos {
    param([string]$Text)
    if (-not $Text) { return '' }
    $norm = $Text.Normalize([System.Text.NormalizationForm]::FormD)
    $buf = New-Object System.Text.StringBuilder
    foreach ($ch in $norm.ToCharArray()) {
        if ([System.Globalization.CharUnicodeInfo]::GetUnicodeCategory($ch) -ne [System.Globalization.UnicodeCategory]::NonSpacingMark) {
            [void]$buf.Append($ch)
        }
    }
    return $buf.ToString().ToLowerInvariant()
}

function Limit-Segmentos {
    # Acorta una lista separada por ' | ' sin cortar un dato a la mitad (agrega ' | ...' si quedó algo afuera).
    param([string]$Text, [int]$Max = 170)
    if (-not $Text) { return '' }
    if ($Text.Length -le $Max) { return $Text }
    $out = ''
    foreach ($seg in ($Text -split '\s\|\s')) {
        $nuevo = $out
        if ($nuevo) { $nuevo += ' | ' }
        $nuevo += $seg
        if ($nuevo.Length -gt $Max) { break }
        $out = $nuevo
    }
    if (-not $out) { return (Limit-Texto $Text $Max) }
    return ($out + ' | …')
}

function Limit-Texto {
    param([string]$Text, [int]$Max = 200)
    if (-not $Text) { return '' }
    $t2 = ($Text -replace '\s+', ' ').Trim()
    if ($t2.Length -le $Max) { return $t2 }
    return ($t2.Substring(0, $Max - 1).TrimEnd() + '…')
}

function Get-Categoria {
    # Separa lo que es hardware de lo que es sistema (Windows y programas). Se decide por el nombre,
    # el id y la sección del chequeo. Devuelve: Hardware, Sistema, Mixto, Prueba u Otro.
    #   Mixto  = eventos y cierres inesperados, que pueden venir de cualquiera de los dos.
    #   Prueba = limitaciones de la prueba en sí (sensores, driver, alimentación), no del equipo.
    param($Check)
    $nom = Remove-Acentos (([string](Get-Campo $Check 'Nombre')) + ' ' + ([string](Get-Campo $Check 'Id')))
    $sec = Remove-Acentos ([string](Get-Campo $Check 'Seccion'))
    $rePrueba = 'sensor|pawnio|herramienta|carga real|uso 3d|alimentacion|e2\.driver'
    $reMixto = 'evento|estabilidad|kernel|bugcheck|minidump|whea|pantallazo|reinicio|cierre inesperado'
    $reSis = 'espacio|\blibre\b|\btrim\b|windows update|actualizacion|dism|\bsfc\b|componentes|defender|antivirus|firma|\bhosts\b|activacion|licencia|zona horaria|\bhora\b|autoruns|\binicio\b|software|programa|controlador|driver|\bdns\b|wifi|\bred\b|internet|firewall|plan de energia|arranque rapido|seguridad'
    $reHw = 'smart|disco|ssd|hdd|nvme|sector|bateria|\bcpu\b|procesador|\bgpu\b|video|\bram\b|memoria|temperatur|termic|calor|ventilador|furmark|prime95|diskspd|estres|frecuencia|energia|pantalla|teclado|touchpad|mouse|audio|camara|\busb\b|puerto'
    if ($nom -match $rePrueba) { return 'Prueba' }
    if (($nom + ' ' + $sec) -match $reMixto) { return 'Mixto' }
    if ($nom -match $reSis) { return 'Sistema' }
    if ($nom -match $reHw) { return 'Hardware' }
    if ($sec -match $reSis) { return 'Sistema' }
    if ($sec -match $reHw) { return 'Hardware' }
    return 'Otro'
}

function Get-Analisis {
    param($Checks)
    $r = New-Object psobject -Property @{
        HwProb = @(); SoProb = @(); MxProb = @(); PrProb = @(); OtProb = @()
        HwOk = 0; SoOk = 0; MxOk = 0; Estres = $false
    }
    foreach ($c in @($Checks)) {
        $est = [string](Get-Campo $c 'Estado')
        $cat = Get-Categoria $c
        $sec = Remove-Acentos ([string](Get-Campo $c 'Seccion'))
        if (($est -in 'OK', 'WARN', 'REVISAR', 'FAIL') -and ($sec -match 'estres|prime95|furmark|diskspd|memtest')) { $r.Estres = $true }
        if ($est -eq 'OK') {
            if ($cat -eq 'Hardware') { $r.HwOk = $r.HwOk + 1 }
            elseif ($cat -eq 'Sistema') { $r.SoOk = $r.SoOk + 1 }
            elseif ($cat -eq 'Mixto') { $r.MxOk = $r.MxOk + 1 }
        } elseif ($est -in 'FAIL', 'REVISAR', 'WARN') {
            if ($cat -eq 'Hardware') { $r.HwProb += $c }
            elseif ($cat -eq 'Sistema') { $r.SoProb += $c }
            elseif ($cat -eq 'Mixto') { $r.MxProb += $c }
            elseif ($cat -eq 'Prueba') { $r.PrProb += $c }
            else { $r.OtProb += $c }
        }
    }
    return $r
}

function Get-NombresCortos {
    param($Items, [int]$Max = 3)
    $nombres = @()
    foreach ($it in @($Items)) {
        $n1 = [string](Get-Campo $it 'Nombre')
        if ($n1 -and ($nombres -notcontains $n1)) { $nombres += $n1 }
    }
    if ($nombres.Count -eq 0) { return '' }
    $txt = (@($nombres | Select-Object -First $Max) -join ', ')
    if ($nombres.Count -gt $Max) { $txt += (' y {0} más' -f ($nombres.Count - $Max)) }
    return $txt
}

function Get-TextoParte {
    param([string]$Sujeto, [string]$Cierre, $Prob, [int]$Ok)
    $fail = @($Prob | Where-Object { (Get-Campo $_ 'Estado') -eq 'FAIL' })
    $rev = @($Prob | Where-Object { (Get-Campo $_ 'Estado') -eq 'REVISAR' })
    $warn = @($Prob | Where-Object { (Get-Campo $_ 'Estado') -eq 'WARN' })
    if ($fail.Count -gt 0) {
        $t = ('{0}: {1} problema(s) confirmado(s) ({2}). {3}' -f $Sujeto, $fail.Count, (Get-NombresCortos $fail), $Cierre)
        if (($rev.Count + $warn.Count) -gt 0) { $t += (' Además: {0} punto(s) a confirmar y {1} aviso(s).' -f $rev.Count, $warn.Count) }
        return $t
    }
    if ($rev.Count -gt 0) {
        $t = ('{0}: sin fallas confirmadas, pero hay {1} punto(s) a confirmar ({2}).' -f $Sujeto, $rev.Count, (Get-NombresCortos $rev))
        if ($warn.Count -gt 0) { $t += (' Y {0} aviso(s).' -f $warn.Count) }
        return $t
    }
    if ($warn.Count -gt 0) {
        return ('{0}: sin fallas; hay {1} aviso(s) a tener en cuenta ({2}).' -f $Sujeto, $warn.Count, (Get-NombresCortos $warn))
    }
    if ($Ok -gt 0) {
        return ('{0}: sin problemas en las pruebas realizadas ({1} chequeos).' -f $Sujeto, $Ok)
    }
    return ('{0}: no se revisó en esta corrida.' -f $Sujeto)
}

function Get-Conclusion {
    # Conclusión en palabras simples, separando hardware (piezas) de sistema (Windows y programas).
    # $Corrida (opcional): todos los chequeos de la corrida, para saber si el estrés se hizo en otro reporte.
    param($Checks, $Corrida = $null)
    $a = Get-Analisis $Checks
    if (-not $a.Estres -and $Corrida) { $a.Estres = [bool](Get-Analisis $Corrida).Estres }
    $hw = Get-TextoParte -Sujeto 'Hardware (las piezas del equipo)' -Cierre 'Conviene resolverlo antes de entregar.' -Prob $a.HwProb -Ok $a.HwOk
    $so = Get-TextoParte -Sujeto 'Sistema (Windows y programas)' -Cierre 'Se corrige por software.' -Prob $a.SoProb -Ok $a.SoOk
    $hwFail = @($a.HwProb | Where-Object { (Get-Campo $_ 'Estado') -eq 'FAIL' }).Count
    if ($hwFail -eq 0 -and -not $a.Estres) {
        $hw += ' Ojo: no se hicieron pruebas de estrés, así que el hardware no está comprobado a fondo.'
    }
    $mx = ''
    if (@($a.MxProb).Count -gt 0) {
        $mx = ('Registro de eventos: {0} punto(s) ({1}) que pueden venir tanto del hardware como de Windows; mirar el detalle para decidir.' -f @($a.MxProb).Count, (Get-NombresCortos $a.MxProb))
    }
    return New-Object psobject -Property @{ Hardware = $hw; Sistema = $so; Mixto = $mx; Analisis = $a }
}

function Get-Veredicto {
    param($Cnt)
    $v = @{
        Clase = 'v-ok'; Icono = (Get-IconoHtml 'OK'); Etiqueta = 'SIN HALLAZGOS'
        Cliente = 'Tu equipo pasó la revisión'
        Texto = 'Sin hallazgos: no se encontraron problemas en las pruebas realizadas.'
    }
    if ($Cnt['NA'] -gt 0) { $v.Texto += (' Quedaron {0} sin probar o no disponibles.' -f $Cnt['NA']) }
    if ($Cnt['FAIL'] -gt 0) {
        $v.Clase = 'v-fail'; $v.Icono = (Get-IconoHtml 'FAIL'); $v.Etiqueta = 'FALLA CONFIRMADA'
        $v.Cliente = 'Encontramos un problema que hay que resolver'
        $v.Texto = ('Revisar antes de entregar: {0} falla(s) confirmada(s), {1} punto(s) a confirmar y {2} aviso(s).' -f $Cnt['FAIL'], $Cnt['REVISAR'], $Cnt['WARN'])
    } elseif ($Cnt['REVISAR'] -gt 0) {
        $v.Clase = 'v-rev'; $v.Icono = (Get-IconoHtml 'REVISAR'); $v.Etiqueta = 'A CONFIRMAR'
        $v.Cliente = 'Hay puntos que estamos confirmando'
        $v.Texto = ('Hay {0} punto(s) a confirmar (posibles falsos positivos) y {1} aviso(s). No hay fallas confirmadas.' -f $Cnt['REVISAR'], $Cnt['WARN'])
    } elseif ($Cnt['WARN'] -gt 0) {
        $v.Clase = 'v-warn'; $v.Icono = (Get-IconoHtml 'WARN'); $v.Etiqueta = 'CON AVISOS'
        $v.Cliente = 'Tu equipo está bien, con detalles a tener en cuenta'
        $v.Texto = ('Con avisos: {0} punto(s) para revisar. No hay fallas.' -f $Cnt['WARN'])
    }
    return $v
}

function Get-Pl {
    param([int]$N, [string]$Uno, [string]$Varios)
    if ($N -eq 1) { return ('{0} {1}' -f $N, $Uno) }
    return ('{0} {1}' -f $N, $Varios)
}

function Get-EquipoLimpio {
    # Saca los textos de relleno del fabricante y el nombre de la PC: al cliente no le sirven.
    param([string]$Text)
    $t = $Text -replace 'System manufacturer|System Product Name|To Be Filled By O\.E\.M\.|Default string|Not Applicable', ''
    $t = $t -replace '\([A-Za-z0-9_-]{4,}\)', ''
    $t = ($t -replace '\s+', ' ').Trim().Trim('-').Trim()
    return $t
}

function Get-Accion {
    param([string]$Estado, [string]$Cat, [string]$Nombre, [switch]$Cliente)
    $esDisco = ((Remove-Acentos $Nombre) -match 'smart|sector|disco|ssd|hdd|nvme')
    if ($Cat -eq 'Prueba') {
        if ($Cliente) { return 'Es una limitación de la prueba, no del equipo.' }
        return 'Es una limitación de la prueba, no del equipo: ver el detalle y repetir si hace falta.'
    }
    if ($Estado -eq 'FAIL') {
        if ($Cat -eq 'Hardware') {
            if ($esDisco) {
                if ($Cliente) { return 'Conviene respaldar tus archivos cuanto antes y cambiar el disco.' }
                return 'Avisar al cliente y respaldar sus datos cuanto antes; probar el disco en otro equipo o cambiarlo.'
            }
            if ($Cliente) { return 'Hay una pieza con falla: hay que repararla o cambiarla.' }
            return 'Confirmar con otra prueba o herramienta y definir reparación o cambio de la pieza antes de entregar.'
        }
        if ($Cat -eq 'Sistema') {
            if ($Cliente) { return 'Se corrige con una reparación de Windows.' }
            return 'Corregir por software (reparación de Windows, reinstalar o restaurar) y repetir la prueba.'
        }
        if ($Cliente) { return 'Estamos revisando el origen del problema.' }
        return 'Revisar el detalle para ver si el origen es hardware o Windows; repetir la prueba después de corregir.'
    }
    if ($Estado -eq 'REVISAR') {
        if ($Cliente) { return 'Lo estamos confirmando: puede ser una falsa alarma.' }
        return 'Confirmar a mano o repetir la prueba (modo Extendido): puede ser un falso positivo. No dar la falla hasta confirmarlo.'
    }
    if ($Cliente) { return 'No es grave, pero conviene tenerlo en cuenta.' }
    if ($Cat -eq 'Hardware') { return 'Tenerlo en cuenta, avisar al cliente y vigilarlo en próximas revisiones.' }
    if ($Cat -eq 'Sistema') { return 'Corregirlo si es simple (o explicárselo al cliente) y dejarlo anotado.' }
    return 'Tenerlo en cuenta y anotarlo en las notas.'
}

function Get-QueHacer {
    # Lista ordenada: fallas primero, después puntos a confirmar y avisos; dentro de cada uno, hardware antes que sistema.
    param($Checks)
    $ordEst = @{ FAIL = 0; REVISAR = 1; WARN = 2 }
    $ordCat = @{ Hardware = 0; Mixto = 1; Sistema = 2; Prueba = 3; Otro = 4 }
    $items = @()
    $idx = 0
    foreach ($c in @($Checks)) {
        $idx++
        $est = [string](Get-Campo $c 'Estado')
        if (-not $ordEst.ContainsKey($est)) { continue }
        $cat = Get-Categoria $c
        $nom = [string](Get-Campo $c 'Nombre')
        $items += New-Object psobject -Property @{
            Estado = $est; Cat = $cat; Nombre = $nom
            Detalle = [string](Get-Campo $c 'Detalle')
            Accion = (Get-Accion -Estado $est -Cat $cat -Nombre $nom)
            AccionCliente = (Get-Accion -Estado $est -Cat $cat -Nombre $nom -Cliente)
            K1 = $ordEst[$est]; K2 = $ordCat[$cat]; K3 = $idx
        }
    }
    return @($items | Sort-Object K1, K2, K3)
}

function Get-TagEstado {
    param([string]$Estado)
    if ($Estado -eq 'FAIL') { return 'FALLA' }
    if ($Estado -eq 'REVISAR') { return 'A CONFIRMAR' }
    return 'AVISO'
}

function Get-OrdenNotas {
    # Número de orden y notas del técnico: orden_notas.json en la carpeta de la corrida (lo escribe
    # Resumen-Cliente.ps1) o, si no existe, Meta.Orden / Meta.Notas.
    param([string]$Carpeta, $Meta)
    $o = [string](Get-Campo $Meta 'Orden')
    $n = [string](Get-Campo $Meta 'Notas')
    if ($Carpeta) {
        $f = Join-Path $Carpeta 'orden_notas.json'
        if (Test-Path -LiteralPath $f) {
            try {
                $j = Get-Content -LiteralPath $f -Raw -Encoding UTF8 | ConvertFrom-Json
                if ($j.Orden) { $o = [string]$j.Orden }
                if ($j.Notas) { $n = [string]$j.Notas }
            } catch { }
        }
    }
    return @{ Orden = $o; Notas = $n }
}

function Set-CoberturaRam {
    # La prueba de RAM llama a esto al terminar: Set-CoberturaRam -Carpeta $RunDir -ProbadaMB 5600 -Fuente 'RAM en Windows (propia)'
    # Guarda cuánta memoria se verificó. La instalada se lee del equipo (suma de módulos) si no se pasa.
    param([string]$Carpeta, [double]$ProbadaMB, [double]$InstaladaMB = 0, [string]$Fuente = '')
    try {
        if ($InstaladaMB -le 0) {
            $tot = 0.0
            foreach ($m in @(Get-CimInstance -ClassName Win32_PhysicalMemory -ErrorAction Stop)) { $tot += ([double]$m.Capacity / 1MB) }
            $InstaladaMB = $tot
        }
        if ($InstaladaMB -le 0) { return $false }
        $obj = [ordered]@{ ProbadaMB = [math]::Round($ProbadaMB, 0); InstaladaMB = [math]::Round($InstaladaMB, 0); Fuente = $Fuente; Fecha = (Get-Date -Format 'yyyy-MM-dd HH:mm') }
        $utf8bom = New-Object System.Text.UTF8Encoding($true)
        [System.IO.File]::WriteAllText((Join-Path $Carpeta 'ram_cobertura.json'), ($obj | ConvertTo-Json), $utf8bom)
        return $true
    } catch { return $false }
}

function Get-CoberturaRam {
    param([string]$Carpeta)
    if (-not $Carpeta) { return $null }
    $f = Join-Path $Carpeta 'ram_cobertura.json'
    if (-not (Test-Path -LiteralPath $f)) { return $null }
    try {
        $j = Get-Content -LiteralPath $f -Raw -Encoding UTF8 | ConvertFrom-Json
        $p = [double]$j.ProbadaMB; $i = [double]$j.InstaladaMB
        if ($i -le 0 -or $p -le 0) { return $null }
        $pct = [math]::Round(($p / $i) * 100, 1)
        if ($pct -gt 100) { $pct = 100 }
        $txt = ('Memoria RAM: se verificó el {0}% de la instalada ({1} de {2} GB)' -f ([string]$pct).Replace('.', ','), ([string][math]::Round($p / 1024, 1)).Replace('.', ','), ([string][math]::Round($i / 1024, 1)).Replace('.', ','))
        if ($j.Fuente) { $txt += (' con ' + [string]$j.Fuente) }
        $txt += '.'
        if ($pct -lt 95) { $txt += ' Desde Windows no se puede probar el 100%: el sistema ocupa una parte. MemTest86 cubre más.' }
        return New-Object psobject -Property @{ Pct = $pct; Texto = $txt; ProbadaMB = $p; InstaladaMB = $i }
    } catch { return $null }
}

function Get-CssComun {
    return @'
:root{color-scheme:light dark;--bg:#f4f5f7;--fg:#1c1e21;--card:#fff;--mut:#5a6169;--line:#eceef1;--line2:#dcdfe4;--thead:#f1f2f5;--link:#2457a6;--det:#444;--na:#7b828a;--okb:#e3f6e8;--okf:#0f5a25;--wab:#fff3d6;--waf:#7a5200;--fab:#fde4e4;--faf:#8a1111;--reb:#efe6fb;--ref:#4b2a8a;--chip:#b79be0}
@media (prefers-color-scheme:dark){:root{--bg:#15171a;--fg:#e6e8eb;--card:#1f2226;--mut:#9aa3ad;--line:#2b3036;--line2:#3a4048;--thead:#262a30;--link:#8ab4f8;--det:#c3c8ce;--na:#8a929b;--okb:#12341d;--okf:#8fe0a6;--wab:#3a2e0c;--waf:#f0c967;--fab:#451616;--faf:#ff9b9b;--reb:#2c2147;--ref:#cdb6ff;--chip:#6d55a3}}
@media print{:root{color-scheme:light;--bg:#fff;--fg:#1c1e21;--card:#fff;--mut:#5a6169;--line:#eceef1;--line2:#dcdfe4;--thead:#f1f2f5;--link:#2457a6;--det:#444;--na:#7b828a;--okb:#e3f6e8;--okf:#0f5a25;--wab:#fff3d6;--waf:#7a5200;--fab:#fde4e4;--faf:#8a1111;--reb:#efe6fb;--ref:#4b2a8a;--chip:#b79be0}}
body{font-family:Segoe UI,Arial,sans-serif;margin:0;background:var(--bg);color:var(--fg)}
.wrap{max-width:980px;margin:0 auto;padding:24px}
h1{font-size:22px;margin:0 0 4px}
h2{font-size:17px;margin:28px 0 8px;display:flex;align-items:center;gap:8px}
.sub{color:var(--mut);font-size:13px}
.meta{background:var(--card);border-radius:10px;padding:14px 18px;margin:16px 0;display:grid;grid-template-columns:repeat(auto-fit,minmax(260px,1fr));gap:6px 24px;font-size:14px}
.meta b{color:var(--mut);font-weight:600}
.banner{border-radius:12px;padding:16px 18px;margin:16px 0}
.banner .b1{font-size:22px;font-weight:700;letter-spacing:.3px}
.banner .b2{font-size:15px;margin-top:4px}
.v-ok{background:var(--okb);color:var(--okf)}.v-warn{background:var(--wab);color:var(--waf)}.v-fail{background:var(--fab);color:var(--faf)}.v-rev{background:var(--reb);color:var(--ref)}
.concl{background:var(--card);border-radius:10px;padding:12px 18px;margin:12px 0;font-size:14px;line-height:1.45}
.concl h3{font-size:15px;margin:0 0 6px}
.concl p{margin:5px 0}
.ram{margin-top:8px;color:var(--mut)}
ol.todo{background:var(--card);border-radius:10px;margin:8px 0;padding:10px 18px 10px 38px;font-size:14px}
ol.todo li{margin:8px 0;line-height:1.4}
.tag{display:inline-block;font-size:11px;font-weight:700;border-radius:6px;padding:1px 7px;margin-right:6px}
.t-fail{background:var(--fab);color:var(--faf)}.t-rev{background:var(--reb);color:var(--ref)}.t-warn{background:var(--wab);color:var(--waf)}
.acc{color:var(--mut);font-size:13px;margin-top:2px}
.pend{font-size:13px;color:var(--mut);margin:6px 0}
.orden{background:var(--card);border-radius:10px;padding:12px 18px;margin:12px 0;font-size:14px}
.orden label{display:block;font-weight:600;color:var(--mut);margin:6px 0 3px}
input.f,textarea.f{background:var(--bg);color:var(--fg);border:1px solid var(--line2);border-radius:6px;padding:6px 8px;font:inherit;width:100%;box-sizing:border-box}
.leyenda{font-size:12px;color:var(--mut);margin:6px 0 0}
table.t2{margin-top:8px;font-size:12px;border:1px solid var(--line2)}
table.t2 th{background:var(--thead);text-align:left;padding:5px 8px;font-size:12px}
table.t2 td{padding:5px 8px;font-size:12px;width:auto}
.rev td.n{color:var(--ref)}
.chips{display:flex;gap:10px;flex-wrap:wrap;margin:8px 0 4px}
.chip{background:var(--card);border-radius:999px;padding:6px 14px;font-size:14px;border:1px solid var(--line2)}
table{width:100%;border-collapse:collapse;background:var(--card);border-radius:10px;overflow:hidden}
td{padding:9px 12px;border-bottom:1px solid var(--line);vertical-align:top;font-size:14px}
tr:last-child td{border-bottom:none}
td.i{width:34px;text-align:center}
td.n{width:34%;font-weight:600}
details{margin-top:6px;color:var(--det)}
summary{cursor:pointer;color:var(--link);font-size:13px}
a{color:var(--link)}
ul{margin:6px 0 0 18px;padding:0;font-size:13px}
.na td{color:var(--na)}
.foot{color:var(--mut);font-size:12px;margin:28px 0 8px}
.chart{background:#fff;color:#1c1e21;border-radius:10px;padding:10px 12px;margin:10px 0}
.ct{font-weight:600;margin:0 0 6px;font-size:14px}
.gal{display:grid;grid-template-columns:repeat(auto-fill,minmax(260px,1fr));gap:12px}
.gal img{width:100%;border-radius:8px;border:1px solid var(--line2)}
.gal div{font-size:12px;color:var(--mut);margin-top:2px}
@media print{body{background:#fff}.wrap{padding:0}details{display:block}}
'@
}

function Get-ScriptNotas {
    # Guarda orden y notas escritas en la página (solo en este navegador).
    param([string]$Clave)
    $k = ($Clave -replace '[^A-Za-z0-9_-]', '_')
    $js = @'
<script>(function(){var k='dintech:__KEY__',o=document.getElementById('orden'),n=document.getElementById('notas');if(!o||!n)return;
try{var s=JSON.parse(localStorage.getItem(k)||'null');if(s){if(s.o&&!o.value)o.value=s.o;if(s.n&&!n.value)n.value=s.n;}}catch(e){}
function g(){try{localStorage.setItem(k,JSON.stringify({o:o.value,n:n.value}));}catch(e){}}
o.addEventListener('input',g);n.addEventListener('input',g);})();</script>
'@
    return $js.Replace('__KEY__', $k)
}

# ------------------------------------------------------------------ Reporte completo

function New-ReportHtml {
    param($Checks, $Meta, [string]$Path, $Graficos = @(), $Imagenes = @(), [string]$Titulo = 'Reporte de verificación de software')

    $cnt = Get-Conteos $Checks
    $secs = @()
    foreach ($c in $Checks) { if ($secs -notcontains $c.Seccion) { $secs += $c.Seccion } }

    $ver = Get-Veredicto $cnt
    $carpeta = Split-Path -Parent $Path
    $enCorrida = @()
    try { $enCorrida = @((Get-DatosCorrida $carpeta).Checks) } catch { }
    $concl = Get-Conclusion $Checks ($enCorrida + @($Checks))
    $todo = @(Get-QueHacer $Checks)
    $on = Get-OrdenNotas -Carpeta $carpeta -Meta $Meta
    $ram = Get-CoberturaRam -Carpeta $carpeta
    $claveNotas = (Split-Path -Leaf $carpeta) + '_' + [string](Get-Campo $Meta 'Cliente')

    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('<!DOCTYPE html>')
    [void]$sb.AppendLine('<html lang="es"><head><meta charset="utf-8">')
    [void]$sb.AppendLine('<meta name="viewport" content="width=device-width, initial-scale=1">')
    [void]$sb.AppendLine('<meta name="color-scheme" content="light dark">')
    [void]$sb.AppendLine('<title>' + (HE $Titulo) + ' - ' + (HE $Meta.Cliente) + '</title>')
    [void]$sb.AppendLine('<style>')
    [void]$sb.AppendLine((Get-CssComun))
    [void]$sb.AppendLine('</style>')
    [void]$sb.AppendLine('</head><body><div class="wrap">')
    [void]$sb.AppendLine('<h1>' + (HE $Titulo) + '</h1>')
    [void]$sb.AppendLine('<div class="sub">' + (HE $Meta.Version) + '</div>')

    # Banner de veredicto (arriba de todo)
    [void]$sb.AppendLine('<div class="banner ' + $ver.Clase + '"><div class="b1">' + $ver.Icono + ' ' + (HE $ver.Etiqueta) + '</div><div class="b2">' + (HE $ver.Texto) + '</div></div>')

    [void]$sb.AppendLine('<div class="meta">')
    foreach ($k in @('Cliente', 'Equipo', 'Configuracion', 'Falla', 'Fecha', 'Windows', 'Perfil', 'Eventos', 'SFC', 'Modo', 'Sensores')) {
        if ($Meta.Contains($k) -and $Meta[$k]) {
            $label = $k
            if ($k -eq 'Falla') { $label = 'Falla reportada / notas' }
            if ($k -eq 'Eventos') { $label = 'Eventos revisados' }
            if ($k -eq 'SFC') { $label = 'Verificación SFC' }
            if ($k -eq 'Modo') { $label = 'Modo de prueba' }
            if ($k -eq 'Configuracion') { $label = 'Configuración' }
            [void]$sb.AppendLine('<div><b>' + (HE $label) + ':</b> ' + (HE $Meta[$k]) + '</div>')
        }
    }
    [void]$sb.AppendLine('</div>')

    # Conclusión en palabras simples
    [void]$sb.AppendLine('<div class="concl"><h3>En palabras simples</h3>')
    [void]$sb.AppendLine('<p>' + (HE $concl.Hardware) + '</p>')
    [void]$sb.AppendLine('<p>' + (HE $concl.Sistema) + '</p>')
    if ($concl.Mixto) { [void]$sb.AppendLine('<p>' + (HE $concl.Mixto) + '</p>') }
    if ($ram) { [void]$sb.AppendLine('<p class="ram">&#x1F9E0; ' + (HE $ram.Texto) + '</p>') }
    [void]$sb.AppendLine('</div>')

    # Qué hacer (fallas primero)
    [void]$sb.AppendLine('<h2>&#x1F6E0;&#xFE0F; Qué hacer</h2>')
    if ($todo.Count -eq 0) {
        [void]$sb.AppendLine('<div class="concl">Nada pendiente: no hay fallas, puntos a confirmar ni avisos.</div>')
    } else {
        [void]$sb.AppendLine('<ol class="todo">')
        foreach ($t in $todo) {
            $tc = 't-warn'
            if ($t.Estado -eq 'FAIL') { $tc = 't-fail' }
            if ($t.Estado -eq 'REVISAR') { $tc = 't-rev' }
            [void]$sb.AppendLine('<li><span class="tag ' + $tc + '">' + (Get-TagEstado $t.Estado) + '</span><b>' + (HE $t.Nombre) + '</b> &mdash; ' + (HE (Limit-Texto $t.Detalle 300)) + '<div class="acc">&rarr; ' + (HE $t.Accion) + '</div></li>')
        }
        [void]$sb.AppendLine('</ol>')
    }
    $na = @($Checks | Where-Object { $_.Estado -eq 'NA' })
    $man = @($Checks | Where-Object { $_.Estado -eq 'MANUAL' })
    if ($na.Count -gt 0) { [void]$sb.AppendLine('<div class="pend">Quedó sin probar o no disponible (' + $na.Count + '): ' + (HE (Get-NombresCortos $na 6)) + '.</div>') }
    if ($man.Count -gt 0) { [void]$sb.AppendLine('<div class="pend">Pruebas manuales por hacer: ' + $man.Count + '.</div>') }

    # Orden y notas del técnico
    [void]$sb.AppendLine('<div class="orden"><label for="orden">N.º de orden</label><input class="f" id="orden" type="text" value="' + (HE $on.Orden) + '">')
    [void]$sb.AppendLine('<label for="notas">Notas del técnico</label><textarea class="f" id="notas" rows="3">' + (HE $on.Notas) + '</textarea></div>')

    [void]$sb.AppendLine('<div class="chips">')
    [void]$sb.AppendLine('<span class="chip">' + (Get-IconoHtml 'OK') + ' OK: ' + $cnt['OK'] + '</span>')
    [void]$sb.AppendLine('<span class="chip">' + (Get-IconoHtml 'WARN') + ' Avisos: ' + $cnt['WARN'] + '</span>')
    [void]$sb.AppendLine('<span class="chip" style="border-color:var(--chip)">' + (Get-IconoHtml 'REVISAR') + ' Por revisar: ' + $cnt['REVISAR'] + '</span>')
    [void]$sb.AppendLine('<span class="chip">' + (Get-IconoHtml 'FAIL') + ' Fallas: ' + $cnt['FAIL'] + '</span>')
    [void]$sb.AppendLine('<span class="chip">' + (Get-IconoHtml 'NA') + ' No disponibles: ' + $cnt['NA'] + '</span>')
    [void]$sb.AppendLine('<span class="chip">' + (Get-IconoHtml 'MANUAL') + ' Manuales: ' + $cnt['MANUAL'] + '</span>')
    [void]$sb.AppendLine('</div>')
    [void]$sb.AppendLine('<div class="leyenda"><b>Leyenda:</b> ' + (Get-IconoHtml 'OK') + ' OK &middot; ' + (Get-IconoHtml 'WARN') + ' Aviso: algo a tener en cuenta &middot; ' + (Get-IconoHtml 'REVISAR') + ' Por revisar: posible falso positivo o a confirmar &middot; ' + (Get-IconoHtml 'FAIL') + ' Falla: evidencia confirmada &middot; ' + (Get-IconoHtml 'NA') + ' No disponible &middot; ' + (Get-IconoHtml 'INFO') + ' Informativo</div>')

    if (@($Graficos).Count -gt 0) {
        [void]$sb.AppendLine('<h2>&#x1F4C8; Gráficos</h2>')
        foreach ($gr in $Graficos) {
            [void]$sb.AppendLine('<div class="chart"><div class="ct">' + (HE $gr.Titulo) + '</div>' + $gr.Svg + '</div>')
        }
    }

    foreach ($s in $secs) {
        $items = @($Checks | Where-Object { $_.Seccion -eq $s })
        $peor = Get-PeorEstado $items
        [void]$sb.AppendLine('<h2>' + (Get-IconoHtml $peor) + ' ' + (HE $s) + '</h2>')
        [void]$sb.AppendLine('<table>')
        foreach ($c in $items) {
            $cls = ''
            if ($c.Estado -eq 'NA') { $cls = ' class="na"' }
            if ($c.Estado -eq 'REVISAR') { $cls = ' class="rev"' }
            $icono = Get-IconoHtml $c.Estado
            if ($c.Estado -eq 'MANUAL') { $icono = '<input type="checkbox">' }
            $det = HE $c.Detalle
            $extra = @($c.Extra | Where-Object { $_ })
            if ($extra.Count -gt 0) {
                $det += '<details><summary>ver detalle (' + $extra.Count + ')</summary><ul>'
                foreach ($x in $extra) { $det += '<li>' + (HE $x) + '</li>' }
                $det += '</ul></details>'
            }
            if ($c.Tabla -and $c.Tabla.Cols -and @($c.Tabla.Filas).Count -gt 0) {
                $det += '<table class="t2"><tr>'
                foreach ($col in @($c.Tabla.Cols)) { $det += '<th>' + (HE $col) + '</th>' }
                $det += '</tr>'
                foreach ($fila in @($c.Tabla.Filas)) {
                    $det += '<tr>'
                    foreach ($cel in @($fila)) { $det += '<td>' + (HE $cel) + '</td>' }
                    $det += '</tr>'
                }
                $det += '</table>'
            }
            [void]$sb.AppendLine('<tr' + $cls + '><td class="i">' + $icono + '</td><td class="n">' + (HE $c.Nombre) + '</td><td>' + $det + '</td></tr>')
        }
        [void]$sb.AppendLine('</table>')
    }

    if (@($Imagenes).Count -gt 0) {
        [void]$sb.AppendLine('<h2>&#x1F4F7; Capturas de pantalla</h2><div class="gal">')
        foreach ($im in $Imagenes) {
            $src = (HE (([string]$im.Archivo) -replace '\\', '/'))
            [void]$sb.AppendLine('<div><a href="' + $src + '" target="_blank"><img src="' + $src + '" alt="' + (HE $im.Titulo) + '"></a><div>' + (HE $im.Titulo) + '</div></div>')
        }
        [void]$sb.AppendLine('</div>')
    }

    $enlaces = '<a href="resumen_cliente.html">Resumen para el cliente</a>'
    if (Get-EquipoDir $carpeta) { $enlaces += ' &middot; <a href="../index.html">Historial del equipo</a>' }
    [void]$sb.AppendLine('<div class="foot">' + $enlaces + '<br>El semáforo es una ayuda para decidir, no un veredicto: la decisión de entregar es del técnico. Los archivos de evidencia (CSV y textos en logs; capturas de las pruebas interactivas en interactivas\capturas) están junto a este reporte.</div>')
    [void]$sb.AppendLine((Get-ScriptNotas $claveNotas))
    [void]$sb.AppendLine('</div></body></html>')

    $utf8bom = New-Object System.Text.UTF8Encoding($true)
    [System.IO.File]::WriteAllText($Path, $sb.ToString(), $utf8bom)

    # Paso 9: deja al día el resumen para el cliente y el historial (nunca debe romper el reporte)
    try { [void](Update-PaqueteCliente -CarpetaCorrida $carpeta) } catch { }
}

function New-ReportText {
    param($Checks, $Meta, [string]$Path)
    $cnt = Get-Conteos $Checks
    $l = New-Object System.Collections.ArrayList
    [void]$l.Add('REPORTE DE VERIFICACIÓN DE SOFTWARE - ' + $Meta.Version)
    [void]$l.Add('Cliente: ' + $Meta.Cliente)
    [void]$l.Add('Equipo: ' + $Meta.Equipo)
    if ($Meta.Falla) { [void]$l.Add('Falla reportada / notas: ' + $Meta.Falla) }
    [void]$l.Add('Fecha: ' + $Meta.Fecha)
    [void]$l.Add('Windows: ' + $Meta.Windows)
    [void]$l.Add('')
    [void]$l.Add(('Resultado: {0} OK, {1} avisos, {2} por revisar, {3} fallas, {4} no disponibles' -f $cnt['OK'], $cnt['WARN'], $cnt['REVISAR'], $cnt['FAIL'], $cnt['NA']))
    [void]$l.Add('')
    $prob = @(Get-Problemas $Checks)
    if ($prob.Count -eq 0) {
        [void]$l.Add('Sin fallas, puntos a revisar ni avisos.')
    } else {
        foreach ($p in $prob) {
            $tag = 'AVISO'
            if ($p.Estado -eq 'FAIL') { $tag = 'FALLA' }
            if ($p.Estado -eq 'REVISAR') { $tag = 'REVISAR' }
            [void]$l.Add(('[{0}] {1} > {2}: {3}' -f $tag, $p.Seccion, $p.Nombre, $p.Detalle))
        }
    }
    $utf8bom = New-Object System.Text.UTF8Encoding($true)
    [System.IO.File]::WriteAllText($Path, (($l -join "`r`n") + "`r`n"), $utf8bom)
}
function Save-ResultadosJson {
    param($Checks, $Meta, [string]$Path)
    $cnt = Get-Conteos $Checks
    $obj = [ordered]@{ Meta = $Meta; Resumen = $cnt; Pruebas = @($Checks) }
    $obj | ConvertTo-Json -Depth 6 | Out-File -FilePath $Path -Encoding UTF8
    # Paso 9: con el JSON ya guardado, el resumen del cliente queda completo
    try { [void](Update-PaqueteCliente -CarpetaCorrida (Split-Path -Parent $Path)) } catch { }
}

# ------------------------------------------------------------------ Datos de una corrida

function Get-DatosCorrida {
    # Junta todos los resultados*.json de la carpeta de la corrida (base, estrés, interactivas, memoria).
    param([string]$Carpeta)
    $res = @{ Checks = @(); Meta = @{}; Archivos = @() }
    $files = @(Get-ChildItem -LiteralPath $Carpeta -Filter 'resultados*.json' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime)
    $vistos = @{}
    $orden = New-Object System.Collections.ArrayList
    foreach ($f in $files) {
        $j = $null
        try { $j = Get-Content -LiteralPath $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $j = $null }
        if (-not $j) { continue }
        $res.Archivos += $f.Name
        if ($j.Meta) {
            foreach ($p in $j.Meta.PSObject.Properties) {
                if ($null -ne $p.Value -and [string]$p.Value -ne '') { $res.Meta[$p.Name] = $p.Value }
            }
        }
        foreach ($c in @($j.Pruebas)) {
            if (-not $c) { continue }
            $clave = [string](Get-Campo $c 'Id')
            if (-not $clave) { $clave = [string](Get-Campo $c 'Seccion') + '|' + [string](Get-Campo $c 'Nombre') }
            if (-not $vistos.ContainsKey($clave)) { [void]$orden.Add($clave) }
            $vistos[$clave] = $c
        }
    }
    $lista = @()
    foreach ($k in $orden) { $lista += $vistos[$k] }
    $res.Checks = $lista
    return $res
}

function Get-EquipoDir {
    # Con la estructura Reportes\Cliente\Equipo\Corrida devuelve la carpeta del equipo; si no, $null.
    param([string]$Carpeta)
    try {
        $eq = Split-Path -Parent $Carpeta
        $cli = Split-Path -Parent $eq
        $rep = Split-Path -Parent $cli
        if ($eq -and $cli -and $rep -and ((Split-Path -Leaf $rep) -eq 'Reportes')) { return $eq }
    } catch { }
    return $null
}

# ------------------------------------------------------------------ Resumen de una página

function New-ResumenCliente {
    param($Checks, $Meta, [string]$Carpeta, [string]$Path)
    # Al cliente no se le cuentan las limitaciones de la prueba (sensores, driver, carga): solo lo que es del equipo
    $chk = @($Checks | Where-Object { (Get-Categoria $_) -ne 'Prueba' })
    $cnt = Get-Conteos $chk
    $ver = Get-Veredicto $cnt
    $concl = Get-Conclusion $chk
    $todo = @(Get-QueHacer $chk)
    $on = Get-OrdenNotas -Carpeta $Carpeta -Meta $Meta
    $ram = Get-CoberturaRam -Carpeta $Carpeta
    $cliente = [string](Get-Campo $Meta 'Cliente')
    $equipo = Limit-Texto (Get-EquipoLimpio ([string](Get-Campo $Meta 'Equipo'))) 90
    $config = Limit-Segmentos ([string](Get-Campo $Meta 'Configuracion')) 170
    $fecha = [string](Get-Campo $Meta 'Fecha')
    $vers = [string](Get-Campo $Meta 'Version')
    if ($vers -match '(\d+(\.\d+)+)') { $vers = 'DinTech-Check ' + $Matches[1] } else { $vers = 'DinTech-Check' }
    $total = [int]$cnt['OK'] + [int]$cnt['WARN'] + [int]$cnt['REVISAR'] + [int]$cnt['FAIL']
    $a = $concl.Analisis

    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('<!DOCTYPE html>')
    [void]$sb.AppendLine('<html lang="es"><head><meta charset="utf-8">')
    [void]$sb.AppendLine('<meta name="viewport" content="width=device-width, initial-scale=1">')
    [void]$sb.AppendLine('<meta name="color-scheme" content="light dark">')
    [void]$sb.AppendLine('<title>Resumen para el cliente - ' + (HE $cliente) + '</title>')
    [void]$sb.AppendLine('<style>')
    [void]$sb.AppendLine((Get-CssComun))
    [void]$sb.AppendLine(@'
.page{max-width:720px;margin:0 auto;padding:18px}
.top{display:flex;justify-content:space-between;align-items:baseline;border-bottom:2px solid var(--line2);padding-bottom:8px}
.marca{font-size:24px;font-weight:700}
.doc{font-size:14px;color:var(--mut);text-align:right}
.datos{display:grid;grid-template-columns:1fr 1fr;gap:3px 16px;font-size:14px;margin:10px 0}
.datos b{color:var(--mut)}
.res h2{font-size:15px;margin:14px 0 4px;display:block}
.res p{margin:3px 0;font-size:14px;line-height:1.4}
.res ol{margin:4px 0 0 20px;padding:0;font-size:14px}
.res li{margin:4px 0;line-height:1.35}
.res .banner{margin:10px 0}
.res .banner .b1{font-size:20px}
.pie{font-size:11px;color:var(--mut);margin-top:12px}
.nota{border:1px solid var(--line2);border-radius:8px;padding:6px 10px;margin-top:10px;font-size:13px}
.nota label{font-weight:600;color:var(--mut)}
@page{size:A4;margin:12mm}
@media print{.page{padding:0;max-width:none}body{font-size:12.5px}.res li,.res p{font-size:12.5px}input.f,textarea.f{border:none;padding:0}}
@media (max-width:520px){.datos{grid-template-columns:1fr}}
'@)
    [void]$sb.AppendLine('</style></head><body><div class="page res">')
    $ordTxt = ''
    if ($on.Orden) { $ordTxt = '<br>Orden n.º ' + (HE $on.Orden) }
    [void]$sb.AppendLine('<div class="top"><div class="marca">DinTech</div><div class="doc">Resultado de la revisión de tu equipo' + $ordTxt + '</div></div>')
    [void]$sb.AppendLine('<div class="datos"><div><b>Cliente:</b> ' + (HE $cliente) + '</div><div><b>Fecha:</b> ' + (HE $fecha) + '</div><div style="grid-column:1/-1"><b>Equipo:</b> ' + (HE $equipo) + '</div>' + $(if ($config) { '<div style="grid-column:1/-1"><b>Configuración:</b> ' + (HE $config) + '</div>' } else { '' }) + '</div>')
    [void]$sb.AppendLine('<div class="banner ' + $ver.Clase + '"><div class="b1">' + $ver.Icono + ' ' + (HE $ver.Cliente) + '</div></div>')

    [void]$sb.AppendLine('<h2>En palabras simples</h2>')
    [void]$sb.AppendLine('<p>' + (HE $concl.Hardware) + '</p>')
    [void]$sb.AppendLine('<p>' + (HE $concl.Sistema) + '</p>')
    if ($concl.Mixto) { [void]$sb.AppendLine('<p>' + (HE $concl.Mixto) + '</p>') }
    if ($ram) { [void]$sb.AppendLine('<p>&#x1F9E0; ' + (HE $ram.Texto) + '</p>') }

    [void]$sb.AppendLine('<h2>Qué hacer</h2>')
    if ($todo.Count -eq 0) {
        [void]$sb.AppendLine('<p>Nada pendiente: no hay nada que corregir.</p>')
    } else {
        [void]$sb.AppendLine('<ol>')
        $max = 6
        $n1 = 0
        foreach ($t in $todo) {
            $n1++
            if ($n1 -gt $max) { break }
            [void]$sb.AppendLine('<li><span class="tag ' + $(if ($t.Estado -eq 'FAIL') { 't-fail' } elseif ($t.Estado -eq 'REVISAR') { 't-rev' } else { 't-warn' }) + '">' + (Get-TagEstado $t.Estado) + '</span><b>' + (HE $t.Nombre) + '</b> &mdash; ' + (HE $t.AccionCliente) + '</li>')
        }
        [void]$sb.AppendLine('</ol>')
        if ($todo.Count -gt $max) { [void]$sb.AppendLine('<p>Y ' + ($todo.Count - $max) + ' punto(s) más en el reporte completo.</p>') }
    }

    $estTxt = 'sí'
    if (-not $a.Estres) { $estTxt = 'no' }
    [void]$sb.AppendLine('<h2>Qué se revisó</h2>')
    [void]$sb.AppendLine('<p>' + $total + ' chequeos: ' + $cnt['OK'] + ' sin problemas, ' + (Get-Pl $cnt['WARN'] 'aviso' 'avisos') + ', ' + $cnt['REVISAR'] + ' a confirmar y ' + (Get-Pl $cnt['FAIL'] 'falla' 'fallas') + '; ' + $cnt['NA'] + ' no se pudieron probar. Pruebas de estrés: ' + $estTxt + '.</p>')

    [void]$sb.AppendLine('<div class="nota"><label for="notas">Notas del técnico</label><textarea class="f" id="notas" rows="3">' + (HE $on.Notas) + '</textarea></div>')
    [void]$sb.AppendLine('<input id="orden" type="hidden" value="' + (HE $on.Orden) + '">')
    [void]$sb.AppendLine('<div class="pie">Resumen generado automáticamente por ' + (HE $vers) + ' y revisado por el técnico. Detalle completo en el reporte adjunto.</div>')
    [void]$sb.AppendLine((Get-ScriptNotas ((Split-Path -Leaf $Carpeta) + '_' + $cliente)))
    [void]$sb.AppendLine('</div></body></html>')

    $utf8bom = New-Object System.Text.UTF8Encoding($true)
    [System.IO.File]::WriteAllText($Path, $sb.ToString(), $utf8bom)
}

# ------------------------------------------------------------------ PDF con Edge (experimental)

function Get-NavegadoresPdf {
    # Busca los navegadores basados en Chromium instalados (Edge, Chrome, Brave, Vivaldi, Chromium) que pueden imprimir
    # a PDF sin ventana. Pone primero el navegador predeterminado del usuario. Firefox no sirve para esto.
    # Se puede forzar uno con la variable de entorno DINTECH_NAVEGADOR_PDF (ruta al .exe).
    $defs = @(
        @{ Nombre = 'Edge';     Exe = 'msedge.exe';   Rel = 'Microsoft\Edge\Application\msedge.exe';              ProgId = 'MSEdgeHTM' },
        @{ Nombre = 'Chrome';   Exe = 'chrome.exe';   Rel = 'Google\Chrome\Application\chrome.exe';               ProgId = 'ChromeHTML' },
        @{ Nombre = 'Brave';    Exe = 'brave.exe';    Rel = 'BraveSoftware\Brave-Browser\Application\brave.exe';  ProgId = 'BraveHTML' },
        @{ Nombre = 'Vivaldi';  Exe = 'vivaldi.exe';  Rel = 'Vivaldi\Application\vivaldi.exe';                    ProgId = 'VivaldiHTM' },
        @{ Nombre = 'Chromium'; Exe = 'chromium.exe'; Rel = 'Chromium\Application\chrome.exe';                    ProgId = 'ChromiumHTM' }
    )
    $predet = ''
    try { $predet = [string](Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\Shell\Associations\UrlAssociations\https\UserChoice' -ErrorAction Stop).ProgId } catch { }
    $res = @()
    if ($env:DINTECH_NAVEGADOR_PDF -and (Test-Path -LiteralPath $env:DINTECH_NAVEGADOR_PDF)) {
        $res += (New-Object psobject -Property @{ Nombre = 'Navegador indicado'; Ruta = [string]$env:DINTECH_NAVEGADOR_PDF; Predeterminado = $true })
    }
    foreach ($d in $defs) {
        $cand = @()
        foreach ($hive in @('HKLM', 'HKCU')) {
            try {
                $v = (Get-ItemProperty -Path ('{0}:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\{1}' -f $hive, $d.Exe) -ErrorAction Stop).'(default)'
                if ($v) { $cand += ([string]$v).Trim('"') }
            } catch { }
        }
        foreach ($base in @($env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:LocalAppData)) {
            if ($base) { $cand += (Join-Path $base $d.Rel) }
        }
        $ruta = ''
        foreach ($c in $cand) { if ($c -and (Test-Path -LiteralPath $c)) { $ruta = $c; break } }
        if ($ruta) {
            $esPred = ($predet -and $predet -like ($d.ProgId + '*'))
            $res += (New-Object psobject -Property @{ Nombre = $d.Nombre; Ruta = $ruta; Predeterminado = [bool]$esPred })
        }
    }
    # Predeterminado primero; el resto en el orden de arriba (Edge viene con Windows 10/11)
    $pred1 = @($res | Where-Object { $_.Predeterminado })
    $otros = @($res | Where-Object { -not $_.Predeterminado })
    return @($pred1 + $otros)
}

function Export-ResumenPdf {
    # EXPERIMENTAL: imprime el HTML a PDF con el primer navegador Chromium que lo logre, sin ventana.
    # Nunca lanza excepción. Deja <resumen>_pdf_diagnostico.txt con lo que se probó.
    param([string]$Html, [int]$TimeoutSec = 40)
    $r = New-Object psobject -Property @{ Ok = $false; Ruta = ''; Nota = ''; Navegador = '' }
    $diag = New-Object System.Collections.ArrayList
    $diagFile = [System.IO.Path]::ChangeExtension($Html, '.pdf').Replace('.pdf', '_pdf_diagnostico.txt')
    $pdf = [System.IO.Path]::ChangeExtension($Html, '.pdf')
    $navs = @(Get-NavegadoresPdf)
    [void]$diag.Add(('Navegadores Chromium encontrados: {0}' -f $(if ($navs.Count -gt 0) { (($navs | ForEach-Object { $_.Nombre + ' (' + $_.Ruta + ')' + $(if ($_.Predeterminado) { ' [predeterminado]' } else { '' }) }) -join '; ') } else { 'ninguno' })))
    if ($navs.Count -eq 0) {
        $r.Nota = 'No encontré Edge, Chrome, Brave ni Vivaldi (Firefox no sirve para esto): no se generó el PDF. Abrí el HTML y usá Imprimir > Guardar como PDF (Ctrl+P).'
        try { Set-Content -Path $diagFile -Value $diag -Encoding UTF8 } catch { }
        return $r
    }
    $url = ([System.Uri]$Html).AbsoluteUri
    foreach ($nav in $navs) {
        foreach ($modo in @('--headless', '--headless=new')) {
            $prof = Join-Path ([System.IO.Path]::GetTempPath()) ('dintech_pdf_' + [guid]::NewGuid().ToString('N'))
            $errF = $prof + '_err.txt'
            try {
                if (Test-Path -LiteralPath $pdf) { Remove-Item -LiteralPath $pdf -Force -ErrorAction SilentlyContinue }
                $argu = ('{0} --disable-gpu --no-first-run --disable-extensions --no-pdf-header-footer --print-to-pdf-no-header --user-data-dir="{1}" --print-to-pdf="{2}" "{3}"' -f $modo, $prof, $pdf, $url)
                [void]$diag.Add(('[{0} {1}] {2}' -f $nav.Nombre, $modo, $argu))
                $p = Start-Process -FilePath $nav.Ruta -ArgumentList $argu -PassThru -WindowStyle Hidden -RedirectStandardError $errF
                try { [void]$p.Handle } catch { }
                $salio = $p.WaitForExit($TimeoutSec * 1000)
                if (-not $salio) { try { & taskkill.exe /PID $p.Id /T /F 2>&1 | Out-Null } catch { } }
                for ($i = 0; $i -lt 10; $i++) {
                    if ((Test-Path -LiteralPath $pdf) -and ((Get-Item -LiteralPath $pdf).Length -gt 0)) { break }
                    Start-Sleep -Milliseconds 500
                }
                $cod = ''
                try { if ($p.HasExited) { $cod = $p.ExitCode } } catch { }
                [void]$diag.Add(('    terminó solo: {0} | código de salida: {1}' -f $salio, $cod))
                try { foreach ($l in @(Get-Content -LiteralPath $errF -TotalCount 6 -ErrorAction SilentlyContinue)) { [void]$diag.Add('    stderr: ' + $l) } } catch { }
                if ((Test-Path -LiteralPath $pdf) -and ((Get-Item -LiteralPath $pdf).Length -gt 0)) {
                    $r.Ok = $true; $r.Ruta = $pdf; $r.Navegador = $nav.Nombre
                    $r.Nota = ('PDF generado con {0} (experimental): revisá que entre en una página.' -f $nav.Nombre)
                    [void]$diag.Add('    RESULTADO: PDF generado')
                    break
                }
                [void]$diag.Add('    RESULTADO: no generó el PDF')
            } catch {
                [void]$diag.Add('    ERROR: ' + $_.Exception.Message)
            } finally {
                try { if (Test-Path -LiteralPath $prof) { Remove-Item -LiteralPath $prof -Recurse -Force -ErrorAction SilentlyContinue } } catch { }
                try { if (Test-Path -LiteralPath $errF) { Remove-Item -LiteralPath $errF -Force -ErrorAction SilentlyContinue } } catch { }
            }
        }
        if ($r.Ok) { break }
    }
    if (-not $r.Ok) {
        $r.Nota = ('Probé {0} y ninguno generó el PDF (detalle en {1}). Abrí el HTML y usá Imprimir > Guardar como PDF (Ctrl+P).' -f (($navs | ForEach-Object { $_.Nombre }) -join ', '), (Split-Path -Leaf $diagFile))
    }
    try { Set-Content -Path $diagFile -Value $diag -Encoding UTF8 } catch { }
    return $r
}

function Test-ConfigPdf {
    # config.json de la raíz del kit: "PdfResumen": true para generar el PDF automáticamente (por defecto, no).
    try {
        if (-not $script:LibDir) { return $false }
        $f = Join-Path (Split-Path -Parent $script:LibDir) 'config.json'
        if (-not (Test-Path -LiteralPath $f)) { return $false }
        $j = Get-Content -LiteralPath $f -Raw -Encoding UTF8 | ConvertFrom-Json
        return ($j.PdfResumen -eq $true)
    } catch { return $false }
}

# ------------------------------------------------------------------ Orquestador

function Update-PaqueteCliente {
    # Genera resumen_cliente.html (+ PDF si se pide o si config.json lo activa) y el historial del equipo.
    param([string]$CarpetaCorrida, [switch]$Pdf)
    $dat = Get-DatosCorrida $CarpetaCorrida
    if (@($dat.Checks).Count -eq 0) { return $null }
    $out = New-Object psobject -Property @{ Resumen = ''; Historial = ''; Pdf = $null }
    $ruta = Join-Path $CarpetaCorrida 'resumen_cliente.html'
    New-ResumenCliente -Checks $dat.Checks -Meta $dat.Meta -Carpeta $CarpetaCorrida -Path $ruta
    $out.Resumen = $ruta
    $eq = Get-EquipoDir $CarpetaCorrida
    # El historial por equipo es el index.html del Paso 3 (Equipo.ps1, Update-IndiceHtml): no se genera otro
    if ($eq -and (Test-Path -LiteralPath (Join-Path $eq 'index.html'))) { $out.Historial = (Join-Path $eq 'index.html') }
    if ($Pdf -or (Test-ConfigPdf)) { $out.Pdf = Export-ResumenPdf -Html $ruta }
    return $out
}
