# Servidor.ps1 - Paso 5 (v1.1): mini servidor local para las pruebas interactivas.
# Solo escucha en 127.0.0.1, exige un token aleatorio en la URL y valida el encabezado Host.
# Endpoints fijos (la página NUNCA manda comandos ni rutas):
#   GET  /<token>/<pagina>      solo las páginas de la lista blanca, y solo la que está activa
#   POST /<token>/resultado     { prueba, estado, nota }
#   POST /<token>/captura       { prueba, png (base64) }
#   POST /<token>/fin           { pagina }
# Compatible con Windows PowerShell 5.0 o superior. Guardar siempre como UTF-8 con BOM.

$script:PaginasPermitidas = @('pantalla.html', 'teclado.html', 'touchpad.html', 'audio.html', 'camara.html', 'conexiones.html')

function New-TokenSesion {
    $b = New-Object byte[] 16
    $rng = New-Object System.Security.Cryptography.RNGCryptoServiceProvider
    $rng.GetBytes($b)
    $rng.Dispose()
    return (($b | ForEach-Object { $_.ToString('x2') }) -join '')
}

function Test-TokenIgual {
    # Comparación en tiempo constante.
    param([string]$A, [string]$B)
    if ($A.Length -ne $B.Length) { return $false }
    $d = 0
    for ($i = 0; $i -lt $A.Length; $i++) { $d = $d -bor ([int][char]$A[$i] -bxor [int][char]$B[$i]) }
    return ($d -eq 0)
}

function Test-PuertoLocal {
    # Comprueba que el puerto acepte conexiones locales (si un firewall o antivirus lo bloquea, falla).
    param([int]$Puerto)
    $tcp = New-Object System.Net.Sockets.TcpClient
    try {
        $ar = $tcp.BeginConnect('127.0.0.1', $Puerto, $null, $null)
        $ok = $ar.AsyncWaitHandle.WaitOne(2000, $false)
        if ($ok) { $tcp.EndConnect($ar) }
        return $ok
    } catch {
        return $false
    } finally {
        $tcp.Close()
    }
}

function Start-ServidorInteractivo {
    # Devuelve el servidor (hashtable) o $null si no pudo arrancar: en ese caso se vuelve al modo consola.
    param([string]$Perfil = 'Notebook')
    try {
        if (-not [System.Net.HttpListener]::IsSupported) { Write-Log 'WARN' 'Servidor interactivo: HttpListener no está soportado.'; return $null }
        $web = Join-Path $script:Ctx.Root 'web'
        $panel = Join-Path $web 'dt-panel.js'
        if (-not (Test-Path -LiteralPath $panel)) { Write-Log 'WARN' 'Servidor interactivo: falta web\dt-panel.js'; return $null }
        $panelJs = [System.IO.File]::ReadAllText($panel, [System.Text.Encoding]::UTF8)
        $listener = $null
        $puerto = 0
        $ultimoError = ''
        for ($p = 8765; $p -le 8795; $p++) {
            $l = New-Object System.Net.HttpListener
            $l.Prefixes.Add(('http://127.0.0.1:{0}/' -f $p))
            try { $l.Start(); $listener = $l; $puerto = $p; break }
            catch { $ultimoError = $_.Exception.Message; try { $l.Close() } catch { } }
        }
        if (-not $listener) { Write-Log 'WARN' ('Servidor interactivo: no hay puerto libre (8765-8795). ' + $ultimoError); return $null }
        if (-not (Test-PuertoLocal $puerto)) {
            Write-Log 'WARN' ('Servidor interactivo: el puerto {0} no acepta conexiones locales (firewall o antivirus).' -f $puerto)
            try { $listener.Stop(); $listener.Close() } catch { }
            return $null
        }
        $srv = @{
            Listener = $listener; Puerto = $puerto; Token = (New-TokenSesion); Web = $web; PanelJs = $panelJs
            Perfil = $Perfil; Tarea = $null; Actual = $null
            CapDir = (Join-Path (Join-Path $script:Ctx.RunDir 'interactivas') 'capturas')
        }
        Write-Log 'INFO' ('Servidor interactivo en 127.0.0.1:{0}' -f $puerto)
        return $srv
    } catch {
        Write-Log 'WARN' ('Servidor interactivo: no pudo arrancar: ' + $_.Exception.Message)
        return $null
    }
}

function Stop-ServidorInteractivo {
    param($Srv)
    if (-not $Srv) { return }
    try { $Srv.Listener.Stop() } catch { }
    try { $Srv.Listener.Close() } catch { }
    Write-Log 'INFO' 'Servidor interactivo cerrado.'
}

function Wait-PedidoServidor {
    # Espera un pedido hasta $Ms milisegundos; devuelve el contexto o $null.
    param($Srv, [int]$Ms = 400)
    if (-not $Srv.Tarea) { $Srv.Tarea = $Srv.Listener.GetContextAsync() }
    if (-not $Srv.Tarea.Wait($Ms)) { return $null }
    $c = $Srv.Tarea.Result
    $Srv.Tarea = $null
    return $c
}

function Read-CuerpoLimitado {
    # Lee el cuerpo de un POST con tope de tamaño. Devuelve $null si lo supera.
    param($Req, [int]$Max)
    if ($Req.ContentLength64 -gt $Max) { return $null }
    $ms = New-Object System.IO.MemoryStream
    $buf = New-Object byte[] 8192
    $total = 0
    $ent = $Req.InputStream
    while (($n = $ent.Read($buf, 0, $buf.Length)) -gt 0) {
        $total += $n
        if ($total -gt $Max) { return $null }
        $ms.Write($buf, 0, $n)
    }
    return [System.Text.Encoding]::UTF8.GetString($ms.ToArray())
}

function Send-Respuesta {
    param($Ctx, [int]$Codigo, [string]$Texto = '', [string]$Tipo = 'text/plain; charset=utf-8', [byte[]]$Bytes = $null)
    $r = $Ctx.Response
    try {
        $r.StatusCode = $Codigo
        $r.ContentType = $Tipo
        $r.AddHeader('Cache-Control', 'no-store')
        $r.AddHeader('X-Content-Type-Options', 'nosniff')
        $r.AddHeader('Referrer-Policy', 'no-referrer')
        $r.AddHeader('Cross-Origin-Resource-Policy', 'same-origin')
        if ($Tipo -like 'text/html*') {
            $r.AddHeader('Content-Security-Policy', "default-src 'self' 'unsafe-inline' data: blob:; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'")
            $r.AddHeader('Permissions-Policy', 'camera=(self), microphone=(self), fullscreen=(self)')
        }
        if ($null -eq $Bytes) { $Bytes = [System.Text.Encoding]::UTF8.GetBytes($Texto) }
        $r.ContentLength64 = $Bytes.Length
        $r.OutputStream.Write($Bytes, 0, $Bytes.Length)
    } catch {
    } finally {
        try { $r.OutputStream.Close() } catch { }
        try { $r.Close() } catch { }
    }
}

function Get-PaginaConPanel {
    # Lee la página de la carpeta web (ruta fija, nunca la que pida el navegador) e inyecta la configuración y el panel.
    param($Srv, [string]$Pagina)
    $ruta = Join-Path $Srv.Web $Pagina
    if (-not (Test-Path -LiteralPath $ruta)) { return $null }
    $html = [System.IO.File]::ReadAllText($ruta, [System.Text.Encoding]::UTF8)
    $gr = $Srv.Actual.Grupo
    $pregs = @()
    foreach ($q in $gr.Preguntas) {
        $o = [ordered]@{ id = [string]$q.Id; nombre = [string]$q.Nombre; texto = [string]$q.Texto; opcional = [bool]$q.Opcional }
        if ($gr.Alternativas) { $o['dispositivo'] = [string]$q.Id }
        $pregs += , $o
    }
    $perm = @()
    if ($gr.Permisos) { $perm = @($gr.Permisos) }
    $panelIni = 'abierto'
    if ($gr.PanelInicial) { $panelIni = [string]$gr.PanelInicial }
    $cfg = [ordered]@{
        base = ('/{0}/' -f $Srv.Token); pagina = $Pagina; grupo = [string]$gr.Titulo; instr = [string]$gr.Instr
        perfil = [string]$Srv.Perfil; panelInicial = $panelIni; permisos = $perm; preguntas = $pregs
        dispositivoInicial = [string]$gr.DefaultId; captura = [bool]$gr.Captura; capturaAuto = [bool]$gr.CapturaAuto
    }
    $json = ($cfg | ConvertTo-Json -Depth 6 -Compress).Replace('<', '\u003c').Replace('>', '\u003e').Replace([string][char]0x2028, '\u2028').Replace([string][char]0x2029, '\u2029')
    $scrCfg = '<script>window.DT=' + $json + ';</script>'
    $scrPanel = '<script>' + $Srv.PanelJs.Replace('</script', '<\/script') + '</script>'
    # configuración al principio del <head> y panel antes de </body> (inserción por posición, sin expresiones regulares)
    $m = [regex]::Match($html, '<head[^>]*>', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if ($m.Success) { $html = $html.Insert($m.Index + $m.Length, $scrCfg) } else { $html = $scrCfg + $html }
    $i = $html.LastIndexOf('</body>', [System.StringComparison]::OrdinalIgnoreCase)
    if ($i -ge 0) { $html = $html.Insert($i, $scrPanel) } else { $html = $html + $scrPanel }
    return [System.Text.Encoding]::UTF8.GetBytes($html)
}

function Invoke-AtenderPedido {
    param($Srv, $Ctx)
    $req = $Ctx.Request
    try {
        if (-not [System.Net.IPAddress]::IsLoopback($req.RemoteEndPoint.Address)) { Send-Respuesta $Ctx 403 'Prohibido'; return }
        # Anti DNS-rebinding: el Host tiene que ser exactamente 127.0.0.1:<puerto>
        if ([string]$req.Headers['Host'] -ne ('127.0.0.1:{0}' -f $Srv.Puerto)) { Send-Respuesta $Ctx 400 'Host no permitido'; return }
        $partes = $req.Url.AbsolutePath.Trim('/').Split('/')
        if ($partes.Count -ne 2 -or -not (Test-TokenIgual $partes[0] $Srv.Token)) { Send-Respuesta $Ctx 404 'No encontrado'; return }
        $nombre = $partes[1]
        $act = $Srv.Actual

        if ($req.HttpMethod -eq 'GET') {
            if ($script:PaginasPermitidas -notcontains $nombre) { Send-Respuesta $Ctx 404 'No encontrado'; return }
            if (-not $act -or $act.Pagina -ne $nombre) { Send-Respuesta $Ctx 410 'Esta prueba ya no está activa. Volvé a la ventana del programa.'; return }
            $bytes = Get-PaginaConPanel -Srv $Srv -Pagina $nombre
            if ($null -eq $bytes) { Send-Respuesta $Ctx 404 'No encontrado'; return }
            Send-Respuesta $Ctx 200 '' 'text/html; charset=utf-8' $bytes
            return
        }

        if ($req.HttpMethod -ne 'POST') { Send-Respuesta $Ctx 405 'Método no permitido'; return }
        $origen = [string]$req.Headers['Origin']
        if ($origen -and $origen -ne ('http://127.0.0.1:{0}' -f $Srv.Puerto)) { Send-Respuesta $Ctx 403 'Origen no permitido'; return }
        if (-not $act) { Send-Respuesta $Ctx 410 'Sin prueba activa'; return }
        $json = 'application/json; charset=utf-8'

        if ($nombre -eq 'resultado') {
            $cuerpo = Read-CuerpoLimitado $req 8192
            if ($null -eq $cuerpo) { Send-Respuesta $Ctx 413 'Demasiado grande'; return }
            $o = $null
            try { $o = $cuerpo | ConvertFrom-Json } catch { Send-Respuesta $Ctx 400 'JSON inválido'; return }
            $id = [string]$o.prueba
            $est = [string]$o.estado
            $mapa = @{ funciona = 'OK'; falla = 'FAIL'; no_probado = 'NA' }
            if ($act.Ids -notcontains $id -or -not $mapa.ContainsKey($est)) { Send-Respuesta $Ctx 400 'Datos no válidos'; return }
            $nota = ([string]$o.nota) -replace '[\x00-\x1F\x7F]+', ' '
            if ($nota.Length -gt 500) { $nota = $nota.Substring(0, 500) }
            # resumen automático que arma la página (teclas no probadas, zonas del touchpad…): mismo saneamiento que la nota
            $deta = ([string]$o.detalle) -replace '[\x00-\x1F\x7F]+', ' '
            if ($deta.Length -gt 900) { $deta = $deta.Substring(0, 900) }
            $act.Resp[$id] = @{ Estado = $mapa[$est]; Nota = $nota.Trim(); Detalle = $deta.Trim() }
            Write-Log 'INFO' ('Interactiva {0}: {1}' -f $id, $mapa[$est])
            Send-Respuesta $Ctx 200 '{"ok":true}' $json
            return
        }

        if ($nombre -eq 'captura') {
            $cuerpo = Read-CuerpoLimitado $req 6000000
            if ($null -eq $cuerpo) { Send-Respuesta $Ctx 413 'Demasiado grande'; return }
            $o = $null
            try { $o = $cuerpo | ConvertFrom-Json } catch { Send-Respuesta $Ctx 400 'JSON inválido'; return }
            $id = [string]$o.prueba
            if ($act.Ids -notcontains $id) { Send-Respuesta $Ctx 400 'Datos no válidos'; return }
            if ($act.Capturas.Count -ge 10) { Send-Respuesta $Ctx 429 'Demasiadas capturas'; return }
            $png = $null
            try { $png = [Convert]::FromBase64String([string]$o.png) } catch { Send-Respuesta $Ctx 400 'Imagen inválida'; return }
            if ($png.Length -lt 16 -or $png.Length -gt 4500000) { Send-Respuesta $Ctx 413 'Imagen fuera de tamaño'; return }
            $firma = @(0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A)
            for ($k = 0; $k -lt 8; $k++) { if ($png[$k] -ne $firma[$k]) { Send-Respuesta $Ctx 400 'No es un PNG'; return } }
            if (-not (Test-Path -LiteralPath $Srv.CapDir)) { New-Item -ItemType Directory -Path $Srv.CapDir -Force | Out-Null }
            # el nombre del archivo lo decide el programa (id de la lista blanca + hora), nunca la página
            $arch = '{0}_{1}_{2}.png' -f $id, (Get-Date -Format 'yyyyMMdd_HHmmss'), ($act.Capturas.Count + 1)
            [System.IO.File]::WriteAllBytes((Join-Path $Srv.CapDir $arch), $png)
            [void]$act.Capturas.Add(@{ Id = $id; Archivo = $arch })
            Write-Log 'INFO' ('Captura guardada: ' + $arch)
            Send-Respuesta $Ctx 200 '{"ok":true}' $json
            return
        }

        if ($nombre -eq 'fin') {
            $cuerpo = Read-CuerpoLimitado $req 1024
            if ($null -eq $cuerpo) { Send-Respuesta $Ctx 413 'Demasiado grande'; return }
            $o = $null
            try { $o = $cuerpo | ConvertFrom-Json } catch { Send-Respuesta $Ctx 400 'JSON inválido'; return }
            # un aviso de cierre de una página anterior no termina la prueba actual
            if ([string]$o.pagina -eq $act.Pagina) { $act.Fin = $true }
            Send-Respuesta $Ctx 200 '{"ok":true}' $json
            return
        }

        Send-Respuesta $Ctx 404 'No encontrado'
    } catch {
        Write-Log 'WARN' ('Servidor interactivo, error al atender un pedido: ' + $_.Exception.Message)
        try { Send-Respuesta $Ctx 500 'Error' } catch { }
    }
}

function Get-TeclaConsola {
    # Tecla pulsada en la ventana del programa (sin esperar), en minúscula; '' si no hay.
    try {
        if ($Host.UI.RawUI.KeyAvailable) {
            $k = $Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown')
            return ([string]$k.Character).ToLower()
        }
    } catch { }
    return ''
}

function Open-UrlNavegador {
    param([string]$Url)
    try {
        if (Get-Command Open-ConExplorer -ErrorAction SilentlyContinue) { Open-ConExplorer $Url } else { Start-Process -FilePath $Url }
        return $true
    } catch { return $false }
}

function Invoke-GrupoWeb {
    # Abre la página del grupo y espera los resultados que manda el panel. Termina con «Terminar y seguir»,
    # al cerrar la pestaña, o con S (saltar) / C (contestar por consola) en la ventana del programa.
    # Devuelve el estado de la prueba, o $null si el servidor falló (el que llama sigue en modo consola).
    param($Srv, $Gr)
    try {
        $act = @{
            Pagina = [string]$Gr.Pagina; Grupo = $Gr; Fin = $false; Saltada = $false; Consola = $false
            Ids = @($Gr.Preguntas | ForEach-Object { [string]$_.Id })
            Resp = @{}; Capturas = (New-Object System.Collections.ArrayList)
        }
        $Srv.Actual = $act
        $url = 'http://127.0.0.1:{0}/{1}/{2}' -f $Srv.Puerto, $Srv.Token, $Gr.Pagina
        [void](Open-UrlNavegador $url)
        Write-Host ('      Si no se abrió el navegador, copiá esta dirección: ' + $url) -ForegroundColor DarkGray
        Write-Host '      Contestá en el panel de la página. Al terminar apretá «Terminar y seguir» (o cerrá la pestaña).' -ForegroundColor Gray
        Write-Host '      En esta ventana: S = saltar la prueba, C = contestar por acá.' -ForegroundColor Gray
        try { $Host.UI.RawUI.FlushInputBuffer() } catch { }
        while ($true) {
            $c = Wait-PedidoServidor $Srv 400
            if ($c) { Invoke-AtenderPedido $Srv $c }
            if ($act.Fin) { break }
            $t = Get-TeclaConsola
            if ($t -eq 's') { $act.Saltada = $true; break }
            if ($t -eq 'c') { $act.Consola = $true; break }
        }
        $Srv.Actual = $null
        return $act
    } catch {
        Write-Log 'WARN' ('Servidor interactivo falló en mitad de la prueba: ' + $_.Exception.Message)
        $Srv.Actual = $null
        return $null
    }
}
