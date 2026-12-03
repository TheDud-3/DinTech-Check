# Common.ps1 - Funciones compartidas de DinTech-Check
# Compatible con Windows PowerShell 5.0 o superior (sin sintaxis de PowerShell 7).
# Guardar siempre como UTF-8 con BOM.

$script:LogFile = $null

function Set-LogFile {
    param([string]$Path)
    $script:LogFile = $Path
}

function Write-Log {
    # Niveles: OK, WARN, FAIL, REVISAR (a confirmar), NA (no disponible), INFO
    param(
        [string]$Level = 'INFO',
        [string]$Message
    )
    $tag = '[INFO] '
    $color = 'Gray'
    switch ($Level) {
        'OK'   { $tag = '[OK]   '; $color = 'Green' }
        'WARN' { $tag = '[AVISO]'; $color = 'Yellow' }
        'FAIL' { $tag = '[FALLA]'; $color = 'Red' }
        'REVISAR' { $tag = '[REVISAR]'; $color = 'Magenta' }
        'NA'   { $tag = '[--]   '; $color = 'DarkGray' }
    }
    $line = "$tag $Message"
    Write-Host $line -ForegroundColor $color
    if ($script:LogFile) {
        try {
            Add-Content -Path $script:LogFile -Value ('{0} {1}' -f (Get-Date -Format 'HH:mm:ss'), $line) -Encoding UTF8
        } catch { }
    }
}

function Invoke-Safe {
    # Ejecuta un bloque; si falla devuelve $Default en vez de cortar el script.
    param(
        [scriptblock]$Script,
        $Default = $null
    )
    try {
        $out = & $Script
        return $out
    } catch {
        return $Default
    }
}

function Test-Internet {
    # Usa el mismo endpoint que Windows para detectar conexión (NCSI).
    param([int]$TimeoutMs = 4000)
    try {
        $req = [System.Net.WebRequest]::Create('http://www.msftconnecttest.com/connecttest.txt')
        $req.Timeout = $TimeoutMs
        $req.Method = 'GET'
        $res = $req.GetResponse()
        $ok = ($res.StatusCode -eq [System.Net.HttpStatusCode]::OK)
        $res.Close()
        return $ok
    } catch {
        return $false
    }
}

function Get-WingetPath {
    # Devuelve la ruta de winget.exe o $null si no existe en este Windows.
    $cmd = Get-Command -Name 'winget.exe' -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $alias = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\winget.exe'
    if (Test-Path -LiteralPath $alias) { return $alias }
    return $null
}

function Invoke-WingetSafe {
    # Ejecuta winget con tiempo límite. NUNCA lanza excepción: siempre devuelve un objeto de resultado.
    #   Available : winget existe en este equipo
    #   Ran       : terminó dentro del tiempo límite
    #   ExitCode  : código de salida (si terminó)
    #   TimedOut  : se canceló por tiempo
    #   Output    : texto de salida
    #   Note      : explicación legible si algo no se pudo
    param(
        [string]$Arguments,
        [int]$TimeoutSec = 60
    )
    $r = New-Object psobject -Property @{
        Available = $false
        Ran       = $false
        ExitCode  = $null
        TimedOut  = $false
        Output    = ''
        Note      = ''
    }
    $wg = Get-WingetPath
    if (-not $wg) {
        $r.Note = 'winget no está instalado en este Windows'
        return $r
    }
    $r.Available = $true
    $tmpOut = [System.IO.Path]::GetTempFileName()
    $tmpErr = [System.IO.Path]::GetTempFileName()
    try {
        $p = Start-Process -FilePath $wg -ArgumentList $Arguments -NoNewWindow -PassThru `
             -RedirectStandardOutput $tmpOut -RedirectStandardError $tmpErr
        $null = $p.Handle   # necesario para que ExitCode no quede vacío
        if (-not $p.WaitForExit($TimeoutSec * 1000)) {
            $r.TimedOut = $true
            $r.Note = "winget superó los $TimeoutSec s y se canceló"
            try { & taskkill.exe /PID $p.Id /T /F 2>&1 | Out-Null } catch { }
        } else {
            $p.WaitForExit()   # asegura que la salida redirigida quedó completa
            $r.Ran = $true
            $r.ExitCode = $p.ExitCode
        }
        $r.Output = [string](Get-Content -Path $tmpOut -Raw -Encoding UTF8 -ErrorAction SilentlyContinue)
    } catch {
        $r.Note = 'winget falló al ejecutarse: ' + $_.Exception.Message
    } finally {
        Remove-Item -Path $tmpOut, $tmpErr -Force -ErrorAction SilentlyContinue
    }
    return $r
}

function Get-WindowsVersionLabel {
    param([int]$Build, [bool]$IsLtsc = $false)
    $map = @{
        10240 = '1507'; 10586 = '1511'; 14393 = '1607'; 15063 = '1703'; 16299 = '1709'
        17134 = '1803'; 17763 = '1809'; 18362 = '1903'; 18363 = '1909'; 19041 = '2004'
        19042 = '20H2'; 19043 = '21H1'; 19044 = '21H2'; 19045 = '22H2'
        22000 = '21H2'; 22621 = '22H2'; 22631 = '23H2'; 26100 = '24H2'; 26200 = '25H2'
    }
    $ltsc = @{
        10240 = 'LTSB 2015'; 14393 = 'LTSB 2016'; 17763 = 'LTSC 2019'
        19044 = 'LTSC 2021'; 26100 = 'LTSC 2024'
    }
    $label = 'build ' + $Build
    if ($map.ContainsKey($Build)) { $label = $map[$Build] }
    if ($IsLtsc -and $ltsc.ContainsKey($Build)) { $label = $label + ' (' + $ltsc[$Build] + ')' }
    return $label
}

function Get-NetFrameworkLabel {
    param([int]$Release)
    if ($Release -ge 528040) { return '4.8 o superior' }
    if ($Release -ge 461808) { return '4.7.2' }
    if ($Release -ge 461308) { return '4.7.1' }
    if ($Release -ge 460798) { return '4.7' }
    if ($Release -ge 394802) { return '4.6.2' }
    if ($Release -ge 394254) { return '4.6.1' }
    if ($Release -ge 393295) { return '4.6' }
    if ($Release -ge 379893) { return '4.5.2' }
    if ($Release -gt 0)      { return '4.5 o inferior' }
    return 'no detectado'
}

function Get-PsEngines {
    # Enumera los motores de PowerShell instalados y consulta la versión real de cada uno.
    $osBits = 32
    if ([Environment]::Is64BitOperatingSystem) { $osBits = 64 }
    $found = @()

    $candidates = @()
    $candidates += @{ Path = (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'); Tipo = 'Windows PowerShell'; Bits = $osBits }
    if ($osBits -eq 64) {
        $candidates += @{ Path = (Join-Path $env:SystemRoot 'SysWOW64\WindowsPowerShell\v1.0\powershell.exe'); Tipo = 'Windows PowerShell'; Bits = 32 }
    }
    $pwshCmd = Get-Command -Name 'pwsh.exe' -ErrorAction SilentlyContinue
    if ($pwshCmd) {
        $candidates += @{ Path = $pwshCmd.Source; Tipo = 'PowerShell 7+'; Bits = $osBits }
    } else {
        $pw7 = Join-Path $env:ProgramFiles 'PowerShell\7\pwsh.exe'
        if (Test-Path -LiteralPath $pw7) {
            $candidates += @{ Path = $pw7; Tipo = 'PowerShell 7+'; Bits = $osBits }
        }
    }

    foreach ($c in $candidates) {
        if (-not (Test-Path -LiteralPath $c.Path)) { continue }
        $ver = $null
        try {
            $ver = (& $c.Path -NoProfile -NonInteractive -Command '$PSVersionTable.PSVersion.ToString()' 2>$null | Select-Object -First 1)
        } catch { }
        $found += New-Object psobject -Property @{
            Path    = $c.Path
            Tipo    = $c.Tipo
            Bits    = $c.Bits
            Version = [string]$ver
        }
    }
    return $found
}
