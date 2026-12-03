# Preparar-Herramientas.ps1 - DinTech-Check
# Se corre UNA vez, en tu PC con internet. Baja las herramientas portables desde sus sitios oficiales,
# verifica el hash (SHA-256) y las deja en tools\x64, tools\x86 y tools\common.
# Despues copias la carpeta al pendrive y en las PC de los clientes no hace falta internet.
# Compatible con Windows PowerShell 5.0 o superior. Guardar siempre como UTF-8 con BOM.
#
# Uso:
#   Preparar-Herramientas.bat                 -> baja todo lo que falte
#   ... -Solo Prime95,DiskSpd                 -> solo esas herramientas
#   ... -Forzar                               -> vuelve a bajar y reinstalar aunque ya esten
#
# Si una descarga falla (red, antivirus, bloqueo), baja el archivo a mano desde la URL que se muestra
# y copialo en la carpeta "descargas" con el nombre indicado: el script lo detecta y lo verifica igual.

param(
    [string]$Root = $PSScriptRoot,
    [string[]]$Solo = @(),
    [switch]$Forzar
)

$ErrorActionPreference = 'Continue'
if (-not $Root) { $Root = (Get-Location).Path }
. (Join-Path $Root 'lib\Common.ps1')

# Con -File, una lista separada por comas llega como un solo texto: se separa a mano.
$Solo = @($Solo | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })

# Los sitios actuales exigen TLS 1.2 (en Windows 10 viejos no viene activado por defecto).
try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }
$ProgressPreference = 'SilentlyContinue'

$sep = [string][System.IO.Path]::DirectorySeparatorChar
function Convert-Sep { param([string]$p) return ($p -replace '[\\/]', $sep) }

$toolsDir = Join-Path $Root 'tools'
$cacheDir = Join-Path $Root 'descargas'
foreach ($d in @($toolsDir, $cacheDir)) {
    if (-not (Test-Path -Path $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
}
Set-LogFile -Path (Join-Path $toolsDir 'preparar.log')

# ---------------------------------------------------------------------------------------------
# Catalogo. Cada herramienta tiene version fija + hash oficial cuando existe uno publicado.
#   Map     : archivos puntuales a extraer (From admite comodines, To es el nombre final)
#   Exclude : patrones de archivos que NO se copian
#   Check   : archivo que tiene que existir al terminar
# Para actualizar una herramienta: cambiar Url y Sha256 (el hash sale de la pagina oficial).
# ---------------------------------------------------------------------------------------------
$catalogo = @(
    @{
        Id = 'Prime95'; Nombre = 'Prime95'; Version = '30.19 build 20'
        Fuente = 'https://www.mersenne.org/download/'
        Uso = 'Estres de CPU y RAM'
        Items = @(
            @{ Arch = 'x64'; Cache = 'p95v3019b20.win64.zip'
               Url = 'https://download.mersenne.ca/gimps/v30/30.19/p95v3019b20.win64.zip'
               Sha256 = 'd9475f2ff3f4a6a701abc49a86a66126cb48abd10bda6fa87039d98fa8756bca'
               Dest = 'tools\x64\Prime95'; Check = 'prime95.exe' },
            @{ Arch = 'x86'; Cache = 'p95v3019b20.win32.zip'
               Url = 'https://download.mersenne.ca/gimps/v30/30.19/p95v3019b20.win32.zip'
               Sha256 = 'a77c9297bd80dffcb7e2e7e6e89db674126c06a2fe8e769dcec06da2e66e8516'
               Dest = 'tools\x86\Prime95'; Check = 'prime95.exe' }
        )
    },
    @{
        Id = 'FurMark'; Nombre = 'FurMark 2'; Version = '2.10.2'
        Fuente = 'https://geeks3d.com/furmark/'
        Uso = 'Estres de GPU'
        Items = @(
            @{ Arch = 'x64'; Cache = 'FurMark_2.10.2_win64.zip'
               Url = 'https://gpumagick.com/downloads/files/2025/fm2/2_10_dbc69dd0a08da5ff09169a4fc759ddaa/FurMark_2.10.2_win64.zip'
               Sha256 = '27AB2E723E2E65DF720BCAFEA681D2104744EDA4A1E0A0374D7E61EAA820E63B'
               Dest = 'tools\x64\FurMark2'; Check = 'furmark.exe' },
            @{ Arch = 'x86'; Cache = 'FurMark_2.10.2_win32.zip'
               Url = 'https://gpumagick.com/downloads/files/2025/fm2/2_10_dbc69dd0a08da5ff09169a4fc759ddaa/FurMark_2.10.2_win32.zip'
               Sha256 = 'E9231D78A1AE7192DE811D0B3E0F4A7D7FCF404679BE150DA438C1F86B681614'
               Dest = 'tools\x86\FurMark2'; Check = 'furmark.exe' }
        )
    },
    @{
        Id = 'DiskSpd'; Nombre = 'DiskSpd'; Version = '2.3 (64 bits) / 2.2 (32 bits)'
        Fuente = 'https://github.com/microsoft/diskspd'
        Uso = 'Prueba de disco'
        Items = @(
            @{ Arch = 'x64'; Cache = 'DiskSpd-2.3.zip'
               Url = 'https://github.com/microsoft/diskspd/releases/download/v2.3/DiskSpd.zip'
               Sha256 = '18609981e8b04b4f645f1fd182ad0541615fe71722de36a9a933c54f747218a3'
               Map = @( @{ From = 'amd64/diskspd.exe'; To = 'diskspd.exe' }, @{ From = 'EULA'; To = 'EULA.txt' } )
               Dest = 'tools\x64\DiskSpd'; Check = 'diskspd.exe' },
            # La 2.3 ya no trae 32 bits; para esos equipos se usa la 2.2.
            @{ Arch = 'x86'; Cache = 'DiskSpd-2.2.zip'
               Url = 'https://github.com/microsoft/diskspd/releases/download/v2.2/DiskSpd.zip'
               Sha256 = '496df11e6375c1d564af3f8f2990734d9afc2b558469fd57b1bffa9313a5a6ce'
               Map = @( @{ From = 'x86/diskspd.exe'; To = 'diskspd.exe' }, @{ From = 'EULA'; To = 'EULA.txt' } )
               Dest = 'tools\x86\DiskSpd'; Check = 'diskspd.exe' }
        )
    },
    @{
        Id = 'LibreHardwareMonitor'; Nombre = 'LibreHardwareMonitor'; Version = '0.9.6'
        Fuente = 'https://github.com/LibreHardwareMonitor/LibreHardwareMonitor'
        Uso = 'Sensores (temperaturas, clocks, potencia)'
        Items = @(
            @{ Arch = 'common'; Cache = 'LibreHardwareMonitor-0.9.6.zip'
               Url = 'https://github.com/LibreHardwareMonitor/LibreHardwareMonitor/releases/download/v0.9.6/LibreHardwareMonitor.zip'
               Sha256 = '086d9f1b5a99e643edc2cfaaac16051685b551e4c5ac0b32a57c58c0e529c001'
               Exclude = @('*.pdb', '*.xml')
               Dest = 'tools\common\LibreHardwareMonitor'; Check = 'LibreHardwareMonitorLib.dll' }
        )
    },
    @{
        Id = 'Autoruns'; Nombre = 'Autoruns (autorunsc)'; Version = 'ultima de Sysinternals'
        Fuente = 'https://learn.microsoft.com/sysinternals/downloads/autoruns'
        Uso = 'Programas de inicio'
        Items = @(
            # Sin hash fijado (Microsoft actualiza el mismo archivo): se verifica la firma digital.
            @{ Arch = 'x64'; Cache = 'Autoruns.zip'
               Url = 'https://download.sysinternals.com/files/Autoruns.zip'
               Sha256 = $null; FirmaEsperada = 'Microsoft'
               Map = @( @{ From = '*autorunsc64.exe'; To = 'autorunsc64.exe' } )
               Dest = 'tools\x64\Autoruns'; Check = 'autorunsc64.exe' },
            @{ Arch = 'x86'; Cache = 'Autoruns.zip'
               Url = 'https://download.sysinternals.com/files/Autoruns.zip'
               Sha256 = $null; FirmaEsperada = 'Microsoft'
               Map = @( @{ From = '*autorunsc.exe'; To = 'autorunsc.exe' } )
               Dest = 'tools\x86\Autoruns'; Check = 'autorunsc.exe' }
        )
    },
    @{
        Id = 'PawnIO'; Nombre = 'PawnIO (driver de sensores)'; Version = '2.2.0'
        Fuente = 'https://github.com/namazso/PawnIO.Setup'
        Uso = 'Permite leer la temperatura de CPU (solo Windows 10 1809 o superior de 64 bits)'
        Items = @(
            # Es un instalador .exe (no un zip): se guarda tal cual. Lo instala y desinstala el propio programa, con tu permiso.
            @{ Arch = 'common'; Tipo = 'archivo'; Cache = 'PawnIO_setup-2.2.0.exe'
               Url = 'https://github.com/namazso/PawnIO.Setup/releases/download/2.2.0/PawnIO_setup.exe'
               Sha256 = '1f519a22e47187f70a1379a48ca604981c4fcf694f4e65b734aaa74a9fba3032'
               Dest = 'tools\common\PawnIO'; Check = 'PawnIO_setup.exe' }
        )
    },
    @{
        Id = 'smartmontools'; Nombre = 'smartmontools (smartctl)'; Version = '7.5'
        Fuente = 'https://www.smartmontools.org/'
        Uso = 'SMART y autotests de los discos'
        Items = @(
            # El instalador oficial se abre con 7-Zip (no hay versión portable): hace falta 7-Zip en TU PC al preparar.
            @{ Arch = 'x64'; Tipo = 'nsis'; Cache = 'smartmontools-7.5.win32-setup.exe'
               Url = 'https://github.com/smartmontools/smartmontools/releases/download/RELEASE_7_5/smartmontools-7.5.win32-setup.exe'
               Sha256 = '896337fcc253220614cf8cdbd5cf2321c5aa326a37a04160a672a281e6104c70'
               Map = @( @{ From = 'bin/smartctl.exe'; To = 'smartctl.exe' }, @{ From = 'bin/drivedb.h'; To = 'drivedb.h' } )
               Dest = 'tools\x64\smartmontools'; Check = 'smartctl.exe' },
            @{ Arch = 'x86'; Tipo = 'nsis'; Cache = 'smartmontools-7.5.win32-setup.exe'
               Url = 'https://github.com/smartmontools/smartmontools/releases/download/RELEASE_7_5/smartmontools-7.5.win32-setup.exe'
               Sha256 = '896337fcc253220614cf8cdbd5cf2321c5aa326a37a04160a672a281e6104c70'
               Map = @( @{ From = 'bin32/smartctl.exe'; To = 'smartctl.exe' }, @{ From = 'bin/drivedb.h'; To = 'drivedb.h' } )
               Dest = 'tools\x86\smartmontools'; Check = 'smartctl.exe' }
        )
    },
    @{
        Id = 'MemTest86'; Nombre = 'MemTest86 (Free Edition)'; Version = 'la ultima publicada'
        Fuente = 'https://www.memtest86.com/'
        Uso = 'Prueba de RAM reiniciando desde un pendrive (hace falta OTRO pendrive)'
        Items = @(
            # El archivo se actualiza en el mismo enlace: no hay hash fijo (se muestra el calculado).
            @{ Arch = 'common'; Cache = 'memtest86-usb.zip'
               Url = 'https://www.memtest86.com/downloads/memtest86-usb.zip'
               Sha256 = $null; FirmaEsperada = 'PassMark'; FirmaSoloAviso = $true
               Dest = 'tools\common\MemTest86'; Check = 'imageUSB.exe' }
        )
    },
    @{
        Id = 'CPU-Z'; Nombre = 'CPU-Z'; Version = '3.01'
        Fuente = 'https://www.cpuid.com/softwares/cpu-z.html'
        Uso = 'Ficha técnica: detalle de la RAM (SPD), placa y procesador'
        Items = @(
            # Versión fijada según el catálogo de winget. No pude verificar el enlace del zip desde mi entorno:
            # si falla, bajá el zip portable desde cpuid.com y guardalo en descargas con el nombre indicado.
            @{ Arch = 'common'; Cache = 'cpu-z_3.01-en.zip'
               Url = 'https://download.cpuid.com/cpu-z/cpu-z_3.01-en.zip'
               Sha256 = $null; FirmaEsperada = 'CPUID'; FirmaSoloAviso = $true
               Dest = 'tools\common\CPU-Z'; Check = 'cpuz_x64.exe' }
        )
    },
    @{
        Id = 'GpuTest'; Nombre = 'Prueba de GPU propia (Python portable + wgpu + estres.py de OpenSTD Test)'; Version = 'Python 3.12.16 / wgpu 0.31.1'
        Fuente = 'https://github.com/astral-sh/python-build-standalone | https://pypi.org/project/wgpu/ | OpenSTD Test (MIT)'
        Uso = 'OPCIONAL: verifica la memoria de video de placas dedicadas con Direct3D 12 (solo Windows 10/11 de 64 bits)'
        Items = @(
            # Python portable (build de python-build-standalone; hash igual al de SHA256SUMS de la publicación 20261124).
            # Se extrae con tar.exe (viene con Windows 10 1803 o superior). Va primero: las ruedas se copian dentro.
            @{ Arch = 'x64'; Tipo = 'targz'; Cache = 'cpython-3.12.16-20261124-windows-x86_64.tar.gz'
               Url = 'https://github.com/astral-sh/python-build-standalone/releases/download/20261124/cpython-3.12.16%2B20261124-x86_64-pc-windows-msvc-install_only_stripped.tar.gz'
               Sha256 = '96694b50dcfde13d56e40346ddaa552a9cd650290e9b933cecf83c1d82226960'
               Dest = 'tools\x64\GpuTest'; Check = 'python.exe' },
            # Ruedas (.whl = zip) de PyPI: se copian a site-packages sin instalar nada en esta PC.
            @{ Arch = 'x64'; Cache = 'wgpu-0.31.1-py3-none-win_amd64.whl'; Marker = '.version-wgpu'; NoLimpiar = $true
               Url = 'https://files.pythonhosted.org/packages/85/54/bb02cee059e1ddb669b89f859b1f0c1b0fbe0eb78d49acfd7c4946bd2ba7/wgpu-0.31.1-py3-none-win_amd64.whl'
               Sha256 = 'a3027b118e52d94e26c4057fab8859b6235ca988530b484e6c559bc00f3b9ef7'
               Dest = 'tools\x64\GpuTest\python\Lib\site-packages'; Check = 'wgpu_native-release.dll' },
            @{ Arch = 'x64'; Cache = 'cffi-2.1.1-cp312-cp312-win_amd64.whl'; Marker = '.version-cffi'; NoLimpiar = $true
               Url = 'https://files.pythonhosted.org/packages/d9/79/615cc094e2fb508cade7de88d3b4f6c4ec2bab695c97bce9153dc65aadf5/cffi-2.1.1-cp312-cp312-win_amd64.whl'
               Sha256 = 'f53e442b08449d42821fa4a4fba000095af9f62742a500f978a9f557ec44339a'
               Dest = 'tools\x64\GpuTest\python\Lib\site-packages'; Check = '_cffi_backend.cp312-win_amd64.pyd' },
            @{ Arch = 'x64'; Cache = 'pycparser-3.12-py3-none-any.whl'; Marker = '.version-pycparser'; NoLimpiar = $true
               Url = 'https://files.pythonhosted.org/packages/b6/ae/315bbeee126a769cbde43cf4908acb4b40408d8bf8bbf334dd7368d8dadf/pycparser-3.12-py3-none-any.whl'
               Sha256 = 'a076f3f489b39b43ed13563a1dafe42447445bec2e294154ec5c57fcdda4c85e'
               Dest = 'tools\x64\GpuTest\python\Lib\site-packages'; Check = 'c_parser.py' }
        )
    }
)

# ---------------------------------------------------------------------------------------------
# Funciones
# ---------------------------------------------------------------------------------------------
function Get-Sha256 {
    param([string]$Path)
    return ((Get-FileHash -Path $Path -Algorithm SHA256 -ErrorAction Stop).Hash).ToLower()
}

function Get-FileWithRetry {
    param([string]$Url, [string]$OutFile, [int]$Retries = 2)
    for ($i = 1; $i -le ($Retries + 1); $i++) {
        try {
            Invoke-WebRequest -Uri $Url -OutFile $OutFile -UseBasicParsing -UserAgent 'DinTech-Check/1.0' -TimeoutSec 600 -ErrorAction Stop
            if ((Test-Path -Path $OutFile) -and ((Get-Item -Path $OutFile).Length -gt 0)) { return $true }
        } catch {
            Write-Log 'WARN' ('   intento {0} falló: {1}' -f $i, $_.Exception.Message)
            Start-Sleep -Seconds 2
        }
    }
    if (Test-Path -Path $OutFile) { Remove-Item -Path $OutFile -Force -ErrorAction SilentlyContinue }
    return $false
}

function Expand-ZipSafe {
    # Extrae un zip normalizando barras (algunos zips usan \) y bloqueando rutas que se salgan del destino.
    param(
        [string]$ZipPath,
        [string]$Destination,
        $Map = $null,
        [string[]]$Exclude = @()
    )
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $destFull = [System.IO.Path]::GetFullPath($Destination)
    $prefix = $destFull.TrimEnd('\', '/') + $sep
    if (-not (Test-Path -Path $destFull)) { New-Item -ItemType Directory -Path $destFull -Force | Out-Null }
    $count = 0
    $zip = [System.IO.Compression.ZipFile]::OpenRead($ZipPath)
    try {
        foreach ($entry in $zip.Entries) {
            $name = ($entry.FullName -replace '\\', '/')
            if ($name.EndsWith('/')) { continue }
            $leaf = $name.Substring($name.LastIndexOf('/') + 1)
            $target = $null
            if ($Map) {
                foreach ($m in $Map) {
                    if ($name -like $m.From) {
                        if ($m.To) { $target = $m.To } else { $target = $leaf }
                        break
                    }
                }
                if (-not $target) { continue }
            } else {
                $skip = $false
                foreach ($ex in $Exclude) { if ($leaf -like $ex) { $skip = $true; break } }
                if ($skip) { continue }
                $target = $name
            }
            $outPath = [System.IO.Path]::GetFullPath((Join-Path $destFull ($target -replace '/', $sep)))
            if (-not $outPath.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)) {
                Write-Log 'WARN' "   se ignoró una ruta sospechosa dentro del zip: $name"
                continue
            }
            $dir = [System.IO.Path]::GetDirectoryName($outPath)
            if (-not (Test-Path -Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
            [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $outPath, $true)
            $count++
        }
    } finally {
        $zip.Dispose()
    }
    return $count
}

function Get-7zPath {
    foreach ($n in @('7z.exe', '7z')) {
        $c = Get-Command -Name $n -ErrorAction SilentlyContinue
        if ($c) { return $c.Source }
    }
    foreach ($d in @($env:ProgramFiles, ${env:ProgramFiles(x86)})) {
        if ($d) {
            $p = Join-Path $d '7-Zip\7z.exe'
            if (Test-Path -LiteralPath $p) { return $p }
        }
    }
    return $null
}

function Install-Item {
    # Devuelve un objeto con el resultado de una herramienta+arquitectura. Nunca corta el script.
    param($Tool, $Item)
    $res = New-Object psobject -Property @{
        Herramienta = $Tool.Nombre
        Arch        = $Item.Arch
        Version     = $Tool.Version
        Estado      = 'FALLA'
        Detalle     = ''
        Sha256      = ''
        Url         = $Item.Url
        Cache       = $Item.Cache
    }
    try {
        $dest = Join-Path $Root (Convert-Sep $Item.Dest)
        $markerName = '.version'
        if ($Item.Marker) { $markerName = [string]$Item.Marker }
        $marker = Join-Path $dest $markerName

        if ((Test-Path -Path $marker) -and -not $Forzar) {
            $res.Estado = 'YA ESTABA'
            $res.Detalle = 'ya instalada (usar -Forzar para reinstalar)'
            $res.Sha256 = ([string](Get-Content -Path $marker -ErrorAction SilentlyContinue | Select-Object -First 1)).Trim()
            return $res
        }

        $cachePath = Join-Path $cacheDir $Item.Cache
        $expected = $null
        if ($Item.Sha256) { $expected = ([string]$Item.Sha256).ToLower() }

        # 1) Archivo ya presente en "descargas" (bajado antes o puesto a mano): se verifica igual.
        if (Test-Path -Path $cachePath) {
            $h = Get-Sha256 -Path $cachePath
            if ($expected -and $h -ne $expected) {
                Write-Log 'WARN' ("   {0} en descargas no coincide con el hash oficial; se descarta" -f $Item.Cache)
                Remove-Item -Path $cachePath -Force -ErrorAction SilentlyContinue
            }
        }

        # 2) Descarga si hace falta
        if (-not (Test-Path -Path $cachePath)) {
            Write-Log 'INFO' ("   bajando {0}" -f $Item.Url)
            if (-not (Get-FileWithRetry -Url $Item.Url -OutFile $cachePath)) {
                $res.Detalle = "no se pudo descargar. Bajalo a mano desde $($Item.Url) y guardalo como descargas\$($Item.Cache)"
                return $res
            }
        }

        # 3) Verificacion del hash
        $hash = Get-Sha256 -Path $cachePath
        $res.Sha256 = $hash
        if ($expected) {
            if ($hash -ne $expected) {
                Remove-Item -Path $cachePath -Force -ErrorAction SilentlyContinue
                $res.Detalle = "el hash NO coincide con el oficial (esperado $expected, obtenido $hash). No se usa."
                return $res
            }
        }

        # 4) Extraccion
        if ($Forzar -and -not $Item.NoLimpiar -and (Test-Path -Path $dest)) { Remove-Item -Path $dest -Recurse -Force -ErrorAction SilentlyContinue }
        $exclude = @()
        if ($Item.Exclude) { $exclude = @($Item.Exclude) }
        $n = 0
        if ($Item.Tipo -eq 'archivo') {
            # Archivo suelto (por ejemplo un instalador): se copia tal cual
            if (-not (Test-Path -Path $dest)) { New-Item -ItemType Directory -Path $dest -Force | Out-Null }
            Copy-Item -Path $cachePath -Destination (Join-Path $dest $Item.Check) -Force
            $n = 1
        } elseif ($Item.Tipo -eq 'targz') {
            # .tar.gz con tar.exe de Windows (no instala nada); el hash ya se verificó arriba
            $tar = Get-Command -Name 'tar.exe' -ErrorAction SilentlyContinue
            if (-not $tar) { $res.Detalle = 'hace falta tar.exe (viene con Windows 10 versión 1803 o superior)'; return $res }
            if (-not (Test-Path -Path $dest)) { New-Item -ItemType Directory -Path $dest -Force | Out-Null }
            $o = & $tar.Source -xzf $cachePath -C $dest 2>&1
            if ($LASTEXITCODE -ne 0) { $res.Detalle = 'tar.exe no pudo extraer el archivo: ' + (($o | Out-String).Trim()); return $res }
            $n = @(Get-ChildItem -Path $dest -Recurse -File -ErrorAction SilentlyContinue).Count
            if ($n -eq 0) { $res.Detalle = 'tar.exe no extrajo archivos'; return $res }
        } elseif ($Item.Tipo -eq 'nsis') {
            # Instalador NSIS: se abre con 7-Zip sin instalar nada en esta PC
            $sz = Get-7zPath
            if (-not $sz) {
                $res.Detalle = 'hace falta 7-Zip (gratis, 7-zip.org) en esta PC para sacar smartctl del instalador oficial. Instalalo y volvé a correr este script.'
                return $res
            }
            $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('dintech_nsis_' + [guid]::NewGuid().ToString('N'))
            try {
                New-Item -ItemType Directory -Path $tmp -Force | Out-Null
                $o = & $sz x $cachePath ("-o" + $tmp) -y 2>&1
                if (-not (Test-Path -Path $dest)) { New-Item -ItemType Directory -Path $dest -Force | Out-Null }
                foreach ($m in $Item.Map) {
                    $src = Join-Path $tmp ($m.From -replace '/', $sep)
                    if (Test-Path -LiteralPath $src) { Copy-Item -LiteralPath $src -Destination (Join-Path $dest $m.To) -Force; $n++ }
                }
            } finally {
                Remove-Item -Path $tmp -Recurse -Force -ErrorAction SilentlyContinue
            }
            if ($n -eq 0) { $res.Detalle = '7-Zip no encontró los archivos esperados dentro del instalador'; return $res }
        } else {
            $n = Expand-ZipSafe -ZipPath $cachePath -Destination $dest -Map $Item.Map -Exclude $exclude
            if ($n -eq 0) { $res.Detalle = 'el zip no contenía los archivos esperados'; return $res }
        }

        $found = Get-ChildItem -Path $dest -Recurse -Filter $Item.Check -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not $found) { $res.Detalle = "terminó de extraer pero falta $($Item.Check)"; return $res }

        # 5) Firma digital para lo que no tiene hash fijado
        if ($Item.FirmaEsperada) {
            $sig = Invoke-Safe { Get-AuthenticodeSignature -FilePath $found.FullName } $null
            $okSig = $false
            if ($sig -and $sig.Status -eq 'Valid' -and $sig.SignerCertificate -and $sig.SignerCertificate.Subject -match $Item.FirmaEsperada) { $okSig = $true }
            if (-not $okSig) {
                if ($Item.FirmaSoloAviso) {
                    $res.Detalle = 'AVISO: no pude confirmar la firma digital; revisá el hash que se muestra contra el sitio oficial. '
                } else {
                    Remove-Item -Path $dest -Recurse -Force -ErrorAction SilentlyContinue
                    $res.Detalle = 'la firma digital no es válida o no es la esperada. No se usa.'
                    return $res
                }
            }
        }

        Set-Content -Path $marker -Value @($hash, $Tool.Version, (Get-Date -Format 'yyyy-MM-dd HH:mm')) -Encoding ASCII
        $res.Estado = 'OK'
        if ($expected) { $res.Detalle = $res.Detalle + "hash verificado, $n archivo(s)" } else { $res.Detalle = $res.Detalle + "firma/hash revisados, $n archivo(s)" }
        return $res
    } catch {
        $res.Detalle = 'error inesperado: ' + $_.Exception.Message
        return $res
    }
}

# ---------------------------------------------------------------------------------------------
# Comprobacion de la prueba de GPU y credito en NOTICE.txt
# ---------------------------------------------------------------------------------------------
function Test-GpuTestInstalado {
    # Comprueba que Python portable cargue wgpu y cffi. Solo informa: nunca corta el script.
    $py = Join-Path $Root 'tools\x64\GpuTest\python\python.exe'
    if (-not (Test-Path -LiteralPath $py)) { return }
    try {
        $o = & $py -I -B -c 'import wgpu, cffi; print("wgpu", wgpu.__version__, "- cffi", cffi.__version__)' 2>&1
        if ($LASTEXITCODE -eq 0) { Write-Log 'OK' ('   GpuTest: Python portable carga wgpu correctamente (' + (($o | Out-String).Trim()) + ')') }
        else { Write-Log 'WARN' ('   GpuTest: Python no pudo cargar wgpu: ' + (($o | Out-String).Trim()) + '. La prueba de GPU propia dara NA; el resto del kit no se afecta.') }
    } catch {
        Write-Log 'WARN' ('   GpuTest: no se pudo comprobar Python: ' + $_.Exception.Message)
    }
}

function Add-NoticeGpu {
    # Deja el credito de OpenSTD Test y de las librerias en NOTICE.txt (sin duplicar si ya esta).
    $ruta = Join-Path $Root 'NOTICE.txt'
    $txt = ''
    if (Test-Path -LiteralPath $ruta) { $txt = [string](Get-Content -LiteralPath $ruta -Raw -ErrorAction SilentlyContinue) }
    if ($txt -match 'OpenSTD Test') { return }
    $bloque = @(
        '',
        'Prueba de GPU propia (opcional)',
        '  estres.py (tools\common\GpuTest): de OpenSTD Test, licencia MIT. Se usa sin cambios.',
        '  Python portable 3.12: build de python-build-standalone (astral-sh); Python con licencia PSF.',
        '  wgpu-py 0.31.1 (BSD-2-Clause) con wgpu-native (Apache-2.0 / MIT), cffi (MIT) y pycparser (BSD-3-Clause), de PyPI.',
        '  Se descargan con version y hash fijos (ver Preparar-Herramientas.ps1).'
    )
    try { Add-Content -LiteralPath $ruta -Value $bloque -Encoding UTF8 } catch { }
}

# ---------------------------------------------------------------------------------------------
# Principal
# ---------------------------------------------------------------------------------------------
Write-Host ''
Write-Host '=== DinTech-Check | Preparar herramientas portables ===' -ForegroundColor Cyan
Write-Host ''

if (Test-Internet) {
    Write-Log 'OK' 'Hay conexión a internet'
} else {
    Write-Log 'WARN' 'No detecto internet. Solo se van a usar los archivos que ya estén en la carpeta descargas.'
}

foreach ($n in $Solo) {
    if (-not (@($catalogo | ForEach-Object { $_.Id }) -contains $n)) {
        Write-Log 'WARN' ("-Solo: no conozco '{0}'. Opciones: {1}" -f $n, ((@($catalogo | ForEach-Object { $_.Id })) -join ', '))
    }
}

$resultados = @()
foreach ($tool in $catalogo) {
    if ($Solo.Count -gt 0 -and ($Solo -notcontains $tool.Id)) { continue }
    Write-Log 'INFO' ("--- {0} {1} ({2}) ---" -f $tool.Nombre, $tool.Version, $tool.Uso)
    foreach ($item in $tool.Items) {
        Write-Log 'INFO' ("[{0}]" -f $item.Arch)
        $r = Install-Item -Tool $tool -Item $item
        $resultados += $r
        switch ($r.Estado) {
            'OK'         { Write-Log 'OK'   ("{0} {1}: {2}" -f $tool.Nombre, $item.Arch, $r.Detalle) }
            'YA ESTABA'  { Write-Log 'NA'   ("{0} {1}: {2}" -f $tool.Nombre, $item.Arch, $r.Detalle) }
            default      { Write-Log 'FAIL' ("{0} {1}: {2}" -f $tool.Nombre, $item.Arch, $r.Detalle) }
        }
    }
    if ($tool.Id -eq 'GpuTest') {
        $okG = @($resultados | Where-Object { $_.Herramienta -eq $tool.Nombre -and $_.Estado -eq 'FALLA' }).Count -eq 0
        if ($okG) { Test-GpuTestInstalado; Add-NoticeGpu }
    }
}

# ---------- Resumen y manifiesto ----------
Write-Host ''
Write-Host '=== Resumen ===' -ForegroundColor Cyan
foreach ($r in $resultados) {
    $lvl = 'FAIL'
    if ($r.Estado -eq 'OK') { $lvl = 'OK' } elseif ($r.Estado -eq 'YA ESTABA') { $lvl = 'NA' }
    Write-Log $lvl ('{0,-24} {1,-7} {2}' -f $r.Herramienta, $r.Arch, $r.Estado)
}

try {
    $resultados | Select-Object Herramienta, Arch, Version, Estado, Detalle, Sha256, Url |
        ConvertTo-Json -Depth 4 | Out-File -FilePath (Join-Path $toolsDir 'herramientas.json') -Encoding UTF8
} catch { }

$nota = @(
    'HERRAMIENTAS QUE NO SE BAJAN SOLAS Y COSAS A TENER EN CUENTA',
    '------------------------------------------------------------',
    '1) smartctl: se saca del instalador oficial de smartmontools con 7-Zip (no se instala nada en tu PC).',
    '   Si no tenés 7-Zip, instalalo (gratis) y volvé a correr este script.',
    '   Sin smartctl, el script usa Get-PhysicalDisk y Get-StorageReliabilityCounter de Windows,',
    '   pero NO puede lanzar los autotests SMART de la Etapa 4.',
    '',
    '2) FurMark 2 portable necesita el "Visual C++ Redistributable 2015-2022" en la PC donde se corra',
    '   (x64 o x86 segun el Windows). Los Windows 10/11 con actualizaciones suelen tenerlo; las LTSC viejas',
    '   o sin parches pueden no tenerlo. Si FurMark no abre, es lo primero a revisar.',
    '',
    '3) Temperatura de CPU: LibreHardwareMonitor necesita el driver PawnIO (Windows 10 1809+ de 64 bits).',
    '   El instalador oficial queda en tools\common\PawnIO. Antes de las pruebas de estres el programa',
    '   te pregunta si lo instala y, si aceptas, lo desinstala al terminar (se cambia en config.json).',
    '',
    '3b) MemTest86 (RAM): queda el paquete oficial en tools\common\MemTest86. Hace falta OTRO pendrive:',
    '   la opcion de Memoria y discos abre imageUSB para grabarlo (BORRA ese pendrive).',
    '',
    '4) Antivirus: FurMark, Prime95 y LibreHardwareMonitor a veces se marcan como sospechosos',
    '   (son herramientas de estres/hardware). Si pasa, agregar la carpeta tools como exclusion',
    '   en TU PC o en el pendrive; este script no toca la configuracion del antivirus.',
    '',
    '4b) Prueba de GPU propia (opcional): Python portable + wgpu + estres.py de OpenSTD Test (MIT) en tools\x64\GpuTest',
    '   y tools\common\GpuTest. Solo sirve en Windows 10/11 de 64 bits y para placas dedicadas. Si falta, el programa',
    '   informa NA con el motivo y sigue. Para volver a bajarla: Preparar-Herramientas.bat -Solo GpuTest',
    '',
    '5) La carpeta "descargas" guarda los zips originales. Se puede borrar para liberar espacio',
    '   (se vuelven a bajar o se usan para reinstalar sin internet).'
)
try { $nota | Out-File -FilePath (Join-Path $toolsDir 'LEEME-herramientas.txt') -Encoding UTF8 } catch { }

Write-Host ''
$fallas = @($resultados | Where-Object { $_.Estado -eq 'FALLA' })
if ($fallas.Count -eq 0) {
    Write-Log 'OK' 'Listo. Copiá la carpeta DinTech-Check completa al pendrive.'
} else {
    Write-Log 'WARN' ('{0} descarga(s) fallaron. Revisá el detalle de arriba o bajalas a mano a la carpeta descargas y volvé a correr este script.' -f $fallas.Count)
}
Write-Log 'INFO' 'Notas importantes: tools\LEEME-herramientas.txt'
Write-Host ''
