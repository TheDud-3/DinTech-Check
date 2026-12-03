# Etapa3.ps1 - Pruebas interactivas (las hace el técnico mirando y tocando el equipo)
# Paso 5 (v1.1): las páginas HTML se sirven desde un mini servidor local (lib\Servidor.ps1) con botones
# Funciona / Falla / No probado; si el servidor no arranca se vuelve al modo consola 1/2/3.
# Compatible con Windows PowerShell 5.0 o superior. Guardar siempre como UTF-8 con BOM.

function Read-Resultado {
    # 1 = funciona, 2 = falla (pide descripción), 3 = no se pudo probar
    param([string]$Texto)
    while ($true) {
        $r = (Read-Host ("{0}`n      1 = Funciona   2 = Falla   3 = No se pudo probar" -f $Texto)).Trim()
        if ($r -eq '1') { return @{ Estado = 'OK'; Nota = '' } }
        if ($r -eq '2') { $n = Read-Host '      Describí la falla (Enter para omitir)'; return @{ Estado = 'FAIL'; Nota = $n.Trim() } }
        if ($r -eq '3') { $n = Read-Host '      Motivo (Enter para omitir)'; return @{ Estado = 'NA'; Nota = $n.Trim() } }
        Write-Host '      Escribí 1, 2 o 3.' -ForegroundColor Yellow
    }
}

function Open-PaginaWeb {
    param([string]$Archivo)
    $p = Join-Path (Join-Path $script:Ctx.Root 'web') $Archivo
    if (-not (Test-Path -LiteralPath $p)) { Write-Host "      No encuentro la página $Archivo en la carpeta web." -ForegroundColor Yellow; return $false }
    try { if (Get-Command Open-ConExplorer -ErrorAction SilentlyContinue) { Open-ConExplorer $p } else { Start-Process -FilePath $p }; return $true } catch { Write-Host ("      No pude abrir el navegador: " + $_.Exception.Message) -ForegroundColor Yellow; return $false }
}

function Get-GruposInteractivos {
    # Según el perfil: Notebook incluye touchpad, cámara, teclas Fn, tapa y batería. Escritorio omite esas pruebas
    # (la cámara solo si se avisa que hay una webcam USB; el touchpad no se pide, se prueba el mouse).
    param([bool]$EsNotebook, [bool]$Webcam = $false)
    $g = @()
    $g += @{ Titulo = 'Pantalla'; Pagina = 'pantalla.html'; PanelInicial = 'cerrado'
             Instr = 'Se abre una página negra. Apretá F para pantalla completa y pasá todos los colores con clic o la flecha derecha. Buscá píxeles muertos o siempre encendidos, manchas, bandas, parpadeo, líneas y bordes torcidos. Esc para salir y después contestá en el panel (esquina inferior derecha).'
             Preguntas = @( @{ Id = 'pantalla'; Nombre = 'Pantalla (píxeles, manchas, bandas, parpadeo)'; Texto = '¿La pantalla se ve bien, sin defectos?' } ) }
    $g += @{ Titulo = 'Teclado'; Pagina = 'teclado.html'; PanelInicial = 'cerrado'; Captura = $true; CapturaAuto = $true
             Instr = 'Elegí la distribución del teclado (ES-LA, ES o US) y apretá todas las teclas: las que responden se ponen verdes y las que no, quedan en gris como «no probadas». Una tecla amarilla que no estás apretando está trabada; un clic sobre una tecla la marca con falla. Si no hay teclado numérico, tildá la casilla. Al final abrí el panel (+) y contestá: se guarda sola una captura del teclado y el reporte lista las teclas no probadas o con falla.'
             Preguntas = @( @{ Id = 'teclado'; Nombre = 'Teclado (todas las teclas)'; Texto = '¿Respondieron todas las teclas, sin ninguna trabada ni repetida?' } ) }

    # Touchpad o mouse: selector en la página; la pregunta del otro dispositivo es opcional
    $def = 'mouse'
    if ($EsNotebook) { $def = 'touchpad' }
    $instrTp = 'Equipo de escritorio: se prueba el mouse (clic izquierdo, derecho y medio, rueda y arrastre). El touchpad no se pide.'
    if ($EsNotebook) { $instrTp = 'Notebook: queda elegido «Touchpad» (toque, clic izquierdo y derecho, scroll con dos dedos y arrastre). Si además querés probar un mouse externo, elegí «Mouse de escritorio» en la página y contestá aparte.' }
    $g += @{ Titulo = 'Touchpad y mouse'; Pagina = 'touchpad.html'; Alternativas = $true; DefaultId = $def; Instr = $instrTp; Captura = $true; CapturaAuto = $true
             Preguntas = @(
                @{ Id = 'touchpad'; Nombre = 'Touchpad (toque, clics, scroll con dos dedos, arrastre)'; Texto = '¿El touchpad respondió bien: toque, clic izquierdo y derecho, scroll con dos dedos y arrastre, sin saltos del cursor?'; Opcional = ($def -ne 'touchpad') },
                @{ Id = 'mouse'; Nombre = 'Mouse de escritorio (clics izquierdo, derecho y medio, rueda, arrastre)'; Texto = '¿El mouse respondió bien: clics izquierdo, derecho y medio, rueda y arrastre, sin saltos del cursor?'; Opcional = ($def -ne 'mouse') } ) }

    $g += @{ Titulo = 'Audio'; Pagina = 'audio.html'; Permisos = @('microphone')
             Instr = 'Subí el volumen a un nivel medio. Probá el tono izquierdo, el derecho y el barrido. Después activá el micrófono (aceptá el permiso) y hablá: la barra tiene que moverse. Probá también con auriculares en el jack.'
             Preguntas = @(
                @{ Id = 'parlantes'; Nombre = 'Parlantes y auriculares'; Texto = '¿Cada lado suena por separado, sin ruido ni distorsión?' },
                @{ Id = 'microfono'; Nombre = 'Micrófono'; Texto = '¿La barra se movió al hablar y la grabación se escuchó bien?' } ) }
    if ($EsNotebook -or $Webcam) {
        $g += @{ Titulo = 'Cámara'; Pagina = 'camara.html'; Permisos = @('camera'); Captura = $true
                 Instr = 'Activá la cámara (aceptá el permiso). Revisá nitidez, color, manchas, líneas y fluidez. Con «Guardar captura» del panel se deja una imagen en el reporte. Si la página no la detecta, probá con la app Cámara de Windows.'
                 Preguntas = @( @{ Id = 'camara'; Nombre = 'Cámara'; Texto = '¿La imagen se ve bien y fluida?' } ) }
    }
    $conex = @(
        @{ Id = 'wifi';       Nombre = 'Wi-Fi';                      Texto = 'Conectá a una red Wi-Fi y abrí una página. ¿Conecta y navega bien?' },
        @{ Id = 'bluetooth';  Nombre = 'Bluetooth';                  Texto = 'Emparejá un dispositivo Bluetooth (auriculares, mouse). ¿Funciona?' },
        @{ Id = 'jack';       Nombre = 'Jack de auriculares';        Texto = 'Conectá unos auriculares con ficha. ¿Suenan en los dos lados?' },
        @{ Id = 'video';      Nombre = 'Salida de video (HDMI/DisplayPort)'; Texto = 'Conectá un monitor externo. ¿Da imagen?' },
        @{ Id = 'sd';         Nombre = 'Lector de tarjetas';         Texto = 'Insertá una tarjeta SD. ¿La lee?' }
    )
    if ($EsNotebook) {
        $conex += @{ Id = 'fn';    Nombre = 'Teclas Fn (brillo, volumen, modo avión)'; Texto = 'Probá las teclas Fn de brillo y volumen. ¿Responden?' }
        $conex += @{ Id = 'tapa';  Nombre = 'Suspensión y tapa';   Texto = 'Cerrá la tapa (o suspendé) y volvé a abrir. ¿Despierta bien, sin pantalla negra ni reinicio?' }
        $conex += @{ Id = 'carga'; Nombre = 'Carga de la batería'; Texto = 'Conectá el cargador. ¿Aparece como cargando y el cargador no se calienta de más?' }
    }
    $g += @{ Titulo = 'Conexiones y funciones'; Pagina = 'conexiones.html'
             Instr = 'Para cada punto: probalo y contestá. Si el equipo no tiene esa función, elegí «No probado».'
             Preguntas = $conex }
    return $g
}

function Resolve-ResultadosGrupo {
    # Convierte lo que mandó la página (o la consola) en checks. Lo no respondido queda «No probado».
    # Las preguntas opcionales sin respuesta (el otro dispositivo del selector) no se piden ni se informan.
    param($Gr, $Act)
    $S = 'Pruebas interactivas'
    $out = @()
    $alguna = $false
    foreach ($q in $Gr.Preguntas) { if ($Act.Resp.ContainsKey([string]$q.Id)) { $alguna = $true } }
    foreach ($q in $Gr.Preguntas) {
        $id = [string]$q.Id
        $estado = ''
        $nota = ''
        $auto = ''
        if ($Act.Resp.ContainsKey($id)) {
            $estado = [string]$Act.Resp[$id].Estado
            $nota = [string]$Act.Resp[$id].Nota
            if ($Act.Resp[$id].ContainsKey('Detalle')) { $auto = [string]$Act.Resp[$id].Detalle }
        } else {
            if ($q.Opcional) { continue }
            if ($Gr.Alternativas -and $alguna) { continue }
            if ($Act.Saltada) { $estado = 'NA'; $nota = 'Se salteó esta prueba.' }
            elseif ($Act.Consola) {
                $r = Read-Resultado ('  ' + $q.Texto)
                $estado = $r.Estado; $nota = $r.Nota
            } else { $estado = 'NA'; $nota = 'Se cerró la página sin responder: queda como No probado.' }
        }
        $det = ''
        switch ($estado) {
            'OK'   { $det = 'Confirmado por el técnico.' }
            'FAIL' { $det = 'Falla informada por el técnico.'; if ($nota) { $det += ' ' + $nota } }
            default { $det = 'No se pudo probar.'; if ($nota) { $det += ' ' + $nota } }
        }
        if ($auto) { $det += ' ' + $auto }
        $caps = @($Act.Capturas | Where-Object { $_.Id -eq $id } | ForEach-Object { $_.Archivo })
        if ($caps.Count -gt 0) {
            $det += (' Captura incluida más abajo, en «Capturas de pantalla» ({0} archivo(s) en interactivas\capturas).' -f $caps.Count)
            # a la galería va la última captura de cada prueba (la más reciente muestra el estado final); todas quedan en disco
            $ult = [string]$caps[$caps.Count - 1]
            $hora = ''
            if ($ult -match '_(\d{2})(\d{2})(\d{2})_\d+\.png$') { $hora = (' - {0}:{1}:{2}' -f $Matches[1], $Matches[2], $Matches[3]) }
            if (-not $script:Ctx.ImagenesInteractivas) { $script:Ctx.ImagenesInteractivas = New-Object System.Collections.ArrayList }
            [void]$script:Ctx.ImagenesInteractivas.Add(@{ Archivo = ('interactivas\capturas\' + $ult); Titulo = ($q.Nombre + $hora) })
        }
        $out += New-Check $S ('int.' + $id) $q.Nombre $estado $det
        Write-Log $estado ("{0}: {1}" -f $q.Nombre, $det)
    }
    return $out
}

# =====================================================================================================
# PRUEBA DE PUERTOS USB (con OTRO pendrive: el del programa no se usa)
# =====================================================================================================
function Invoke-PruebaUsbPuerto {
    param([string]$Letra, [int]$Mb = 64)
    $res = @{ Estado = 'OK'; Detalle = ''; Escritura = $null; Lectura = $null }
    $dir = $Letra + '\'
    $file = Join-Path $dir ('dintech_test_' + [guid]::NewGuid().ToString('N') + '.bin')
    $buf = New-Object byte[] (1MB)
    (New-Object System.Random).NextBytes($buf)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $fs = New-Object System.IO.FileStream($file, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None, 1048576, [System.IO.FileOptions]::WriteThrough)
        for ($i = 0; $i -lt $Mb; $i++) {
            $fs.Write($buf, 0, $buf.Length)
            [void]$sha.TransformBlock($buf, 0, $buf.Length, $null, 0)
        }
        $fs.Flush(); $fs.Close()
        [void]$sha.TransformFinalBlock((New-Object byte[] 0), 0, 0)
        $hEsc = [System.BitConverter]::ToString($sha.Hash)
        $sw.Stop()
        $res.Escritura = [math]::Round($Mb / [math]::Max($sw.Elapsed.TotalSeconds, 0.001), 1)

        $sha2 = [System.Security.Cryptography.SHA256]::Create()
        $sw.Restart()
        $fr = New-Object System.IO.FileStream($file, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::Read, 1048576, [System.IO.FileOptions]::SequentialScan)
        $b2 = New-Object byte[] (1MB)
        while (($n = $fr.Read($b2, 0, $b2.Length)) -gt 0) { [void]$sha2.TransformBlock($b2, 0, $n, $null, 0) }
        $fr.Close()
        [void]$sha2.TransformFinalBlock((New-Object byte[] 0), 0, 0)
        $sw.Stop()
        $res.Lectura = [math]::Round($Mb / [math]::Max($sw.Elapsed.TotalSeconds, 0.001), 1)
        $hLec = [System.BitConverter]::ToString($sha2.Hash)
        if ($hEsc -ne $hLec) {
            $res.Estado = 'FAIL'; $res.Detalle = 'Los datos leídos NO coinciden con los escritos: el puerto o el pendrive corrompe datos.'
        } else {
            $res.Detalle = ("Escritura {0} MB/s, lectura {1} MB/s (la lectura puede venir de la caché de Windows). Datos verificados." -f $res.Escritura, $res.Lectura)
            if ($res.Escritura -lt 5) { $res.Estado = 'WARN'; $res.Detalle += ' Velocidad baja: probar con otro pendrive para descartar que sea el pendrive.' }
        }
    } catch {
        $res.Estado = 'FAIL'; $res.Detalle = 'Error al escribir o leer: ' + $_.Exception.Message
    } finally {
        try { Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue } catch { }
    }
    return $res
}

function Invoke-PruebaUsb {
    $S = 'Pruebas interactivas'
    $c = @()
    Write-Host ''
    Write-Host '--- Puertos USB ---' -ForegroundColor Cyan
    Write-Host 'Hace falta OTRO pendrive (no el que tiene este programa). Se escribe y lee un archivo de 64 MB y se borra.' -ForegroundColor Gray
    $n = 0
    $txt = Read-Host 'Cuántos puertos USB querés probar (Enter o 0 = omitir)'
    if (-not [int]::TryParse($txt, [ref]$n) -or $n -lt 1) { return @(New-Check $S 'int.usb' 'Puertos USB' 'NA' 'No se probaron los puertos USB.') }
    $propia = ''
    try { $propia = (Split-Path -Path $script:Ctx.Root -Qualifier -ErrorAction SilentlyContinue) } catch { }
    for ($i = 1; $i -le $n; $i++) {
        $nombre = "Puerto USB $i"
        $k = Read-Host ("Conectá el pendrive en el puerto {0} y apretá Enter (escribí 0 para omitir este puerto)" -f $i)
        if ($k.Trim() -eq '0') { $c += New-Check $S "int.usb$i" $nombre 'NA' 'No se probó.'; continue }
        Start-Sleep -Seconds 3
        $rem = @(Get-CimSafe -ClassName 'Win32_LogicalDisk' -Filter 'DriveType=2' | Where-Object { $_.DeviceID -ne $propia })
        if ($rem.Count -eq 0) {
            $r = Read-Resultado ("      No se detecta ninguna unidad nueva. ¿El pendrive estaba bien conectado en el puerto {0}?" -f $i)
            if ($r.Estado -eq 'FAIL' -or $r.Estado -eq 'OK') { $c += New-Check $S "int.usb$i" $nombre 'FAIL' 'El puerto no reconoce el pendrive (confirmado como bien conectado).' }
            else { $c += New-Check $S "int.usb$i" $nombre 'NA' 'No se detectó el pendrive; prueba no concluyente.' }
            continue
        }
        $letra = [string]$rem[0].DeviceID
        $m = Invoke-PruebaUsbPuerto -Letra $letra
        $c += New-Check $S "int.usb$i" $nombre $m.Estado ("Unidad {0}: {1}" -f $letra, $m.Detalle)
        Write-Log $m.Estado ("{0}: {1}" -f $nombre, $m.Detalle)
    }
    return $c
}

# =====================================================================================================
# ORQUESTADOR
# =====================================================================================================
function Invoke-Etapa3 {
    param([bool]$EsNotebook = $false)
    $S = 'Pruebas interactivas'
    $checks = @()
    $script:Ctx.ImagenesInteractivas = New-Object System.Collections.ArrayList
    $perfil = 'Escritorio'
    if ($EsNotebook) { $perfil = 'Notebook' }
    $webcam = $false
    if (-not $EsNotebook) { $webcam = Read-SiNo 'Equipo de escritorio: ¿hay una webcam USB para probar? (si no, se omite la cámara)' $false }
    $grupos = Get-GruposInteractivos -EsNotebook $EsNotebook -Webcam $webcam
    Write-Host ''
    Write-Host ('Perfil del equipo: {0}. Se hacen solo las pruebas que corresponden.' -f $perfil) -ForegroundColor Gray
    $srv = Start-ServidorInteractivo -Perfil $perfil
    $srvInicial = $srv
    if ($srv) {
        Write-Host ('Las pruebas se abren en el navegador desde http://127.0.0.1:{0} (solo este equipo; el servidor se cierra solo al terminar).' -f $srv.Puerto) -ForegroundColor Gray
        Write-Host 'En cada página contestás con los botones Funciona / Falla / No probado; no hace falta escribir nada acá.' -ForegroundColor Gray
    } else {
        Write-Host 'No pude iniciar el servidor local (puerto o firewall): se usa el modo consola de siempre (1 = funciona, 2 = falla, 3 = no se pudo probar).' -ForegroundColor Yellow
        Write-Host 'Para cada prueba se abre una página (si corresponde) y después te pregunto el resultado.' -ForegroundColor Gray
        Write-Host 'Cuando termines de probar, cerrá la página y volvé a esta ventana.' -ForegroundColor Gray
    }

    try {
        foreach ($gr in $grupos) {
            Write-Host ''
            Write-Host ("=== {0} ===" -f $gr.Titulo) -ForegroundColor Cyan
            Write-Host $gr.Instr
            if ($gr.Permisos) {
                Write-Host '      Permisos: el navegador pregunta al activar la cámara o el micrófono; elegí «Permitir» (conviene «Permitir siempre» para http://127.0.0.1).' -ForegroundColor Gray
                Write-Host '      Para verificarlos: candado (o ajustes) a la izquierda de la dirección → Cámara / Micrófono. En Windows: Configuración → Privacidad y seguridad → Cámara / Micrófono. El panel de la página muestra el estado.' -ForegroundColor Gray
            }
            $salto = (Read-Host 'Enter para empezar (escribí S para saltar esta prueba)').Trim().ToLower()
            $act = $null
            if ($salto -eq 's') {
                $act = @{ Saltada = $true; Consola = $false; Resp = @{}; Capturas = @() }
            } elseif ($srv -and $gr.Pagina) {
                $act = Invoke-GrupoWeb -Srv $srv -Gr $gr
                if ($null -eq $act) {
                    Write-Host '      El servidor local falló: sigo en modo consola.' -ForegroundColor Yellow
                    $srv = $null
                }
            }
            if ($null -eq $act) {
                if ($gr.Pagina -and $gr.Pagina -ne 'conexiones.html') { [void](Open-PaginaWeb -Archivo $gr.Pagina) }
                $act = @{ Saltada = $false; Consola = $true; Resp = @{}; Capturas = @() }
            }
            $checks += @(Resolve-ResultadosGrupo -Gr $gr -Act $act)
        }
    } finally {
        Stop-ServidorInteractivo $srvInicial
    }
    $checks += @(Invoke-PruebaUsb)
    return $checks
}
