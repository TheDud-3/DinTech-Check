# Superficie.ps1 - Paso 7 (v1.3): lectura de superficie de discos, SOLO LECTURA.
# El lector está en C# 5 embebido (compatible con Windows PowerShell 5): abre \\.\PhysicalDriveN con GENERIC_READ y
# FILE_FLAG_NO_BUFFERING. No se declara ninguna función de escritura: es imposible escribir en el disco desde acá.
# Guardar siempre como UTF-8 con BOM.

$script:SupBloque = 131072          # 128 KB por lectura
$script:SupZonaMuestreo = 16777216  # zonas de 16 MB en el muestreo
$script:SupZonaCompleto = 33554432  # tramos de 32 MB en el modo completo (solo para la curva)
$script:SupZonasMin = 256           # mínimo de zonas del muestreo
$script:SupCortarSeguidos = 50      # se corta a los 50 ilegibles seguidos
$script:SupCortarTotal = 500        # o a los 500 ilegibles en total
$script:SupFuentePrueba = $null     # solo para pruebas: una fuente sobre un archivo en lugar del disco real
$script:SupZonaPrueba = 0

$script:SupCodigoCs = @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace DinTech
{
    // Clases de latencia por bloque: 0 <5 ms, 1 <20, 2 <50, 3 <200, 4 hasta 600, 5 más de 600, 6 ilegible
    public static class Lat
    {
        public const int Clases = 7;
        public static int Clase(double ms)
        {
            if (ms < 5.0) { return 0; }
            if (ms < 20.0) { return 1; }
            if (ms < 50.0) { return 2; }
            if (ms < 200.0) { return 3; }
            if (ms <= 600.0) { return 4; }
            return 5;
        }
    }

    public class ZoneResult
    {
        public long Offset;
        public long Bytes;
        public int Blocks;
        public long OkBytes;
        public double OkMs;
        public double MaxMs;
        public int[] Counts = new int[7];
        public int Slow600 { get { return Counts[5]; } }
        public int Unreadable { get { return Counts[6]; } }
        public double MBps
        {
            get { return OkMs > 0.0 ? (OkBytes / 1048576.0) / (OkMs / 1000.0) : 0.0; }
        }
    }

    public abstract class BlockSource : IDisposable
    {
        public long Length;
        public int SectorSize = 512;
        public abstract bool Read(long offset, int bytes, out int err);
        public abstract void Dispose();
    }

    // Disco físico de Windows: solo ReadFile. No existe ninguna llamada de escritura en esta clase.
    public class PhysicalSource : BlockSource
    {
        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        static extern SafeFileHandle CreateFile(string name, uint access, uint share, IntPtr security, uint disposition, uint flags, IntPtr template);
        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool ReadFile(SafeFileHandle h, IntPtr buffer, uint toRead, out uint read, IntPtr overlapped);
        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool SetFilePointerEx(SafeFileHandle h, long distance, out long newPos, uint method);
        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool DeviceIoControl(SafeFileHandle h, uint code, IntPtr inBuf, uint inSize, IntPtr outBuf, uint outSize, out uint returned, IntPtr overlapped);

        const uint GENERIC_READ = 0x80000000;
        const uint FILE_SHARE_READ = 1;
        const uint FILE_SHARE_WRITE = 2;
        const uint OPEN_EXISTING = 3;
        const uint FILE_FLAG_NO_BUFFERING = 0x20000000;
        const uint IOCTL_DISK_GET_LENGTH_INFO = 0x0007405C;
        const uint IOCTL_DISK_GET_DRIVE_GEOMETRY = 0x00070000;

        SafeFileHandle h;
        IntPtr raw;
        IntPtr aligned;

        public static PhysicalSource Open(int number, int maxBlock)
        {
            PhysicalSource s = new PhysicalSource();
            string path = "\\\\.\\PhysicalDrive" + number.ToString();
            s.h = CreateFile(path, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE, IntPtr.Zero, OPEN_EXISTING, FILE_FLAG_NO_BUFFERING, IntPtr.Zero);
            if (s.h.IsInvalid)
            {
                int e = Marshal.GetLastWin32Error();
                throw new IOException("No se pudo abrir " + path + ": " + new System.ComponentModel.Win32Exception(e).Message + " (error " + e.ToString() + ")");
            }
            IntPtr b = Marshal.AllocHGlobal(16);
            try
            {
                uint ret;
                if (!DeviceIoControl(s.h, IOCTL_DISK_GET_LENGTH_INFO, IntPtr.Zero, 0, b, 8, out ret, IntPtr.Zero))
                {
                    int e2 = Marshal.GetLastWin32Error();
                    s.h.Dispose();
                    throw new IOException("No se pudo leer el tamaño del disco (error " + e2.ToString() + ")");
                }
                s.Length = Marshal.ReadInt64(b);
            }
            finally { Marshal.FreeHGlobal(b); }
            IntPtr g = Marshal.AllocHGlobal(64);
            try
            {
                uint ret2;
                if (DeviceIoControl(s.h, IOCTL_DISK_GET_DRIVE_GEOMETRY, IntPtr.Zero, 0, g, 64, out ret2, IntPtr.Zero))
                {
                    int bps = Marshal.ReadInt32(g, 20);
                    if (bps >= 512 && bps <= 65536) { s.SectorSize = bps; }
                }
            }
            finally { Marshal.FreeHGlobal(g); }
            // el buffer tiene que estar alineado al sector (FILE_FLAG_NO_BUFFERING)
            s.raw = Marshal.AllocHGlobal(maxBlock + 65536);
            long a = s.raw.ToInt64();
            a = (a + 65535L) & ~65535L;
            s.aligned = new IntPtr(a);
            return s;
        }

        public override bool Read(long offset, int bytes, out int err)
        {
            err = 0;
            long np;
            if (!SetFilePointerEx(h, offset, out np, 0)) { err = Marshal.GetLastWin32Error(); if (err == 0) { err = 87; } return false; }
            uint got;
            if (!ReadFile(h, aligned, (uint)bytes, out got, IntPtr.Zero))
            {
                err = Marshal.GetLastWin32Error();
                if (err == 0) { err = 1117; }
                return false;
            }
            if (got < (uint)bytes) { err = 38; return false; }
            return true;
        }

        public override void Dispose()
        {
            if (h != null && !h.IsInvalid) { h.Dispose(); }
            if (raw != IntPtr.Zero) { Marshal.FreeHGlobal(raw); raw = IntPtr.Zero; }
        }
    }

    // Fuente sobre un archivo: sirve para probar el programa sin tocar un disco real (con fallas y demoras simuladas).
    public class FileSource : BlockSource
    {
        FileStream fs;
        byte[] buf;
        public Func<long, int> Fault;
        public Func<long, int> DelayMs;

        public FileSource(string path, int maxBlock)
        {
            fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite);
            Length = fs.Length;
            buf = new byte[maxBlock];
        }

        public override bool Read(long offset, int bytes, out int err)
        {
            err = 0;
            if (DelayMs != null) { int d = DelayMs(offset); if (d > 0) { System.Threading.Thread.Sleep(d); } }
            if (Fault != null) { int f = Fault(offset); if (f != 0) { err = f; return false; } }
            fs.Seek(offset, SeekOrigin.Begin);
            int got = fs.Read(buf, 0, bytes);
            if (got < bytes) { err = 38; return false; }
            return true;
        }

        public override void Dispose() { if (fs != null) { fs.Dispose(); fs = null; } }
    }

    public class SurfaceScanner
    {
        BlockSource src;
        int block;
        Stopwatch sw = new Stopwatch();
        public int MaxConsecutive = 50;
        public int MaxTotal = 500;
        public int ConsecutiveUnreadable;
        public int TotalUnreadable;
        public bool Stopped;
        public string StopReason = "";
        public long Blocks;
        public long OkBytes;
        public double OkMs;
        public double MaxMs;
        public int[] Counts = new int[7];
        public List<long> BadOffsets = new List<long>();
        public List<long> SlowOffsets = new List<long>();

        public SurfaceScanner(BlockSource s, int blockBytes)
        {
            src = s;
            block = blockBytes;
        }

        public long DiskLength { get { return src.Length; } }

        double Ms(long ticks) { return ticks * 1000.0 / Stopwatch.Frequency; }

        // Lee una zona bloque por bloque, cronometra cada lectura y las clasifica. Corta si se llega al tope de ilegibles.
        public ZoneResult ScanZone(long start, long length)
        {
            ZoneResult z = new ZoneResult();
            z.Offset = start;
            long end = start + length;
            if (end > src.Length) { end = src.Length; }
            long sec = src.SectorSize;
            long off = start - (start % sec);
            while (off < end && !Stopped)
            {
                long remain = end - off;
                int bytes = block;
                if (remain < bytes) { bytes = (int)(remain - (remain % sec)); }
                if (bytes <= 0) { break; }
                int err;
                sw.Reset();
                sw.Start();
                bool ok = src.Read(off, bytes, out err);
                sw.Stop();
                double ms = Ms(sw.ElapsedTicks);
                z.Blocks++;
                z.Bytes += bytes;
                Blocks++;
                if (ok)
                {
                    int c = Lat.Clase(ms);
                    z.Counts[c]++;
                    Counts[c]++;
                    z.OkBytes += bytes;
                    z.OkMs += ms;
                    OkBytes += bytes;
                    OkMs += ms;
                    if (ms > z.MaxMs) { z.MaxMs = ms; }
                    if (ms > MaxMs) { MaxMs = ms; }
                    if (c == 5 && SlowOffsets.Count < 200) { SlowOffsets.Add(off); }
                    ConsecutiveUnreadable = 0;
                }
                else
                {
                    z.Counts[6]++;
                    Counts[6]++;
                    TotalUnreadable++;
                    ConsecutiveUnreadable++;
                    if (BadOffsets.Count < 200) { BadOffsets.Add(off); }
                    if (ConsecutiveUnreadable >= MaxConsecutive)
                    {
                        Stopped = true;
                        StopReason = MaxConsecutive.ToString() + " bloques ilegibles seguidos";
                    }
                    else if (TotalUnreadable >= MaxTotal)
                    {
                        Stopped = true;
                        StopReason = MaxTotal.ToString() + " bloques ilegibles en total";
                    }
                }
                off += bytes;
            }
            return z;
        }

        // Autocomprobación de caché: lee dos veces la misma zona y devuelve los tiempos totales { 1ª, 2ª } en ms
        // (y los ilegibles de la primera lectura). No suma a las estadísticas del escaneo.
        public double[] CacheTest(long start, long length)
        {
            double[] r = new double[3];
            long end = start + length;
            if (end > src.Length) { end = src.Length; }
            long sec = src.SectorSize;
            for (int pass = 0; pass < 2; pass++)
            {
                double total = 0.0;
                long off = start - (start % sec);
                while (off < end)
                {
                    long remain = end - off;
                    int bytes = block;
                    if (remain < bytes) { bytes = (int)(remain - (remain % sec)); }
                    if (bytes <= 0) { break; }
                    int err;
                    sw.Reset();
                    sw.Start();
                    bool ok = src.Read(off, bytes, out err);
                    sw.Stop();
                    total += Ms(sw.ElapsedTicks);
                    if (!ok && pass == 0) { r[2] += 1.0; }
                    off += bytes;
                }
                r[pass] = total;
            }
            return r;
        }
    }
}
'@

function Initialize-SuperficieCs {
    if (-not ('DinTech.SurfaceScanner' -as [type])) {
        Add-Type -TypeDefinition $script:SupCodigoCs -Language CSharp
    }
}

# ---------------------------------------------------------------- funciones puras (se prueban solas)

function Get-VeredictoSuperficie {
    # FALLA: algún bloque ilegible o 3 o más de más de 600 ms. REVISAR: pocos lentos (1 o 2 de más de 600 ms, o 5 o más entre 200 y 600 ms).
    param([int]$Ilegibles, [int]$Lentos600, [int]$Entre200y600)
    if ($Ilegibles -gt 0 -or $Lentos600 -ge 3) { return 'FAIL' }
    if ($Lentos600 -ge 1 -or $Entre200y600 -ge 5) { return 'REVISAR' }
    return 'OK'
}

function Get-VelocidadEsperada {
    # Promedio mínimo esperable (MB/s) según el tipo de disco. Son umbrales de AVISO, no de falla.
    param([string]$Bus, [string]$Media)
    if ($Bus -eq 'NVMe') { return 400 }
    if ($Media -eq 'SSD') { return 150 }
    if ($Media -eq 'HDD') { return 40 }
    if ($Bus -eq 'USB') { return 25 }
    return 40
}

function Test-VelocidadSuperficie {
    # AVISO si el promedio queda por debajo de lo esperable. Un disco que no pasa de ~45 MB/s por USB no se penaliza:
    # es el tope de USB 2.0 y no dice nada del disco.
    param([string]$Bus, [string]$Media, [double]$Promedio, [double]$Maximo)
    $esp = Get-VelocidadEsperada -Bus $Bus -Media $Media
    if ($Bus -eq 'USB' -and $Maximo -gt 0 -and $Maximo -le 45) {
        return @{ Estado = 'INFO'; Esperada = $esp; Texto = ('Velocidad máxima {0} MB/s por USB: es el tope de USB 2.0 (o de un cable/puerto lento). No se penaliza; probá en un puerto USB 3 para medir el disco de verdad.' -f [math]::Round($Maximo)) }
    }
    if ($Promedio -lt $esp) {
        return @{ Estado = 'WARN'; Esperada = $esp; Texto = ('Velocidad promedio {0} MB/s, por debajo de lo esperable para este tipo de disco ({1} MB/s).' -f [math]::Round($Promedio), $esp) }
    }
    return @{ Estado = 'OK'; Esperada = $esp; Texto = ('Velocidad promedio {0} MB/s (esperable desde {1} MB/s).' -f [math]::Round($Promedio), $esp) }
}

function Test-CacheSospechosa {
    # La segunda lectura de la misma zona es sospechosamente rápida si tarda menos de la mitad que la primera
    # y la diferencia es apreciable (más de 20 ms): caché del disco o del adaptador USB.
    param([double]$Ms1, [double]$Ms2)
    if ($Ms1 -le 0) { return $false }
    return ($Ms2 -lt (0.5 * $Ms1) -and ($Ms1 - $Ms2) -gt 20)
}

function New-PlanZonas {
    # Offsets de las zonas del muestreo, en orden de secuencia de baja discrepancia: si se corta antes (tope de tiempo),
    # lo leído sigue repartido parejo por todo el disco. Siempre incluye la primera y la última zona, al principio.
    param([long]$Tam, [long]$ZonaBytes, [int]$Cantidad)
    $total = [long][math]::Floor($Tam / $ZonaBytes)
    if ($total -lt 1) { return @() }
    $n = [int][math]::Min([long]$Cantidad, $total)
    $phi = 0.6180339887498949
    $lista = @()
    for ($k = 0; $k -lt $n; $k++) {
        $idx = 0
        if ($n -gt 1) { $idx = [long][math]::Floor($k * ($total - 1) / ($n - 1)) }
        $clave = (($k + 1) * $phi) % 1.0
        if ($k -eq 0) { $clave = -2.0 }
        if ($k -eq ($n - 1) -and $n -gt 1) { $clave = -1.0 }
        $lista += New-Object psobject -Property @{ Clave = $clave; Off = ([long]$idx * $ZonaBytes) }
    }
    return @($lista | Sort-Object Clave | ForEach-Object { [long]$_.Off })
}

function Get-CantidadZonasMuestreo {
    # Proporcional al tamaño: una zona de 16 MB por cada GiB del disco, con un mínimo de 256 zonas.
    param([long]$Tam)
    $porTam = [int][math]::Ceiling($Tam / 1073741824.0)
    return [int][math]::Max($porTam, $script:SupZonasMin)
}

function Format-GB {
    param([double]$Bytes)
    return ([math]::Round($Bytes / 1073741824.0, 2)).ToString('0.##', [System.Globalization.CultureInfo]::InvariantCulture)
}

# ---------------------------------------------------------------- curva de velocidad (SVG)

function New-CurvaSuperficieSvg {
    # Curva de velocidad de lectura (MB/s) a lo largo del disco. Rojo: zonas con bloques de más de 600 ms o ilegibles.
    param($Zonas, [double]$TamBytes, [string]$Titulo)
    $z = @($Zonas | Sort-Object { $_.Offset })
    if ($z.Count -lt 2 -or $TamBytes -le 0) { return $null }
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    function F([double]$v) { return $v.ToString('0.##', $inv) }
    $W = 880; $H = 230; $ml = 52; $mr = 12; $mt = 26; $mb = 30
    $maxV = 0.0
    foreach ($q in $z) { if ($q.MBps -gt $maxV) { $maxV = $q.MBps } }
    if ($maxV -le 0) { $maxV = 1 }
    $techo = [math]::Ceiling($maxV * 1.1 / 100.0) * 100.0
    if ($techo -lt 100) { $techo = 100 }
    $gbTotal = $TamBytes / 1073741824.0
    $pw = $W - $ml - $mr; $ph = $H - $mt - $mb
    function X([double]$off) { return ($ml + ($off / $TamBytes) * $pw) }
    function Y([double]$v) { return ($mt + $ph - ($v / $techo) * $ph) }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append(('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {0} {1}" width="100%" role="img" aria-label="{2}" font-family="Segoe UI,Arial,sans-serif" font-size="11">' -f $W, $H, (HE $Titulo)))
    for ($i = 0; $i -le 4; $i++) {
        $v = $techo * $i / 4.0
        $yy = Y $v
        [void]$sb.Append(('<line x1="{0}" y1="{1}" x2="{2}" y2="{1}" stroke="#e3e6ea"/><text x="{3}" y="{4}" text-anchor="end" fill="#5a6169">{5}</text>' -f $ml, (F $yy), ($W - $mr), ($ml - 6), (F ($yy + 4)), (F $v)))
    }
    for ($i = 0; $i -le 5; $i++) {
        $gb = $gbTotal * $i / 5.0
        $xx = $ml + $pw * $i / 5.0
        $anc = 'middle'; if ($i -eq 5) { $anc = 'end' }
        [void]$sb.Append(('<text x="{0}" y="{1}" text-anchor="{3}" fill="#5a6169">{2} GB</text>' -f (F $xx), ($H - 10), (Format-GB ($gb * 1073741824.0)), $anc))
    }
    [void]$sb.Append(('<text x="{0}" y="14" fill="#5a6169">MB/s</text>' -f $ml))
    # si hay muchas zonas se promedian en tramos para que el dibujo siga liviano
    $pts = @()
    $maxPts = 900
    if ($z.Count -le $maxPts) { foreach ($q in $z) { $pts += ('{0},{1}' -f (F (X ($q.Offset + $q.Bytes / 2.0))), (F (Y $q.MBps))) } }
    else {
        $paso = [math]::Ceiling($z.Count / [double]$maxPts)
        for ($i = 0; $i -lt $z.Count; $i += $paso) {
            $fin = [math]::Min($i + $paso, $z.Count) - 1
            $suma = 0.0; for ($j = $i; $j -le $fin; $j++) { $suma += $z[$j].MBps }
            $prom = $suma / ($fin - $i + 1)
            $pts += ('{0},{1}' -f (F (X ($z[$i].Offset + $z[$i].Bytes / 2.0))), (F (Y $prom)))
        }
    }
    [void]$sb.Append(('<polyline fill="none" stroke="#1971c2" stroke-width="1.6" points="{0}"/>' -f ($pts -join ' ')))
    $mal = 0
    foreach ($q in $z) {
        if ($q.Slow600 -gt 0 -or $q.Unreadable -gt 0) {
            $mal++
            if ($mal -le 150) { [void]$sb.Append(('<circle cx="{0}" cy="{1}" r="4" fill="#e03131" stroke="#fff" stroke-width="1"/>' -f (F (X ($q.Offset + $q.Bytes / 2.0))), (F (Y $q.MBps)))) }
        }
    }
    [void]$sb.Append(('<text x="{0}" y="14" text-anchor="end" fill="#5a6169">{1}</text>' -f ($W - $mr), (HE ('zonas leídas: {0}{1}' -f $z.Count, $(if ($mal -gt 0) { (' · en rojo: {0} con bloques lentos o ilegibles' -f $mal) } else { '' })))))
    [void]$sb.Append('</svg>')
    return $sb.ToString()
}

# ---------------------------------------------------------------- discos físicos

function Get-DiscosSuperficie {
    # Lista los discos físicos con su bus (USB, SATA, NVMe...), tipo (HDD/SSD), letras de unidad y si el kit corre desde ahí.
    $discos = @()
    $unidades = @()
    try { $unidades = @(Get-CimInstance -ClassName Win32_DiskDrive -OperationTimeoutSec 20 -ErrorAction Stop) } catch { }
    $fis = @()
    try { $fis = @(Get-CimInstance -Namespace 'root/Microsoft/Windows/Storage' -ClassName MSFT_PhysicalDisk -OperationTimeoutSec 20 -ErrorAction Stop) } catch { }
    $letraKit = ''
    try { $r = [System.IO.Path]::GetPathRoot((Resolve-Path -LiteralPath $script:Ctx.Root).ProviderPath); if ($r -match '^([A-Za-z]):') { $letraKit = $Matches[1].ToUpper() } } catch { }
    $busMap = @{ 3 = 'ATA'; 7 = 'USB'; 8 = 'RAID'; 10 = 'SAS'; 11 = 'SATA'; 12 = 'SD'; 13 = 'MMC'; 17 = 'NVMe' }
    foreach ($d in $unidades) {
        $n = [int]$d.Index
        $bus = ''; $media = ''
        foreach ($f in $fis) {
            if ([string]$f.DeviceId -eq [string]$n) {
                if ($busMap.ContainsKey([int]$f.BusType)) { $bus = $busMap[[int]$f.BusType] }
                if ([int]$f.MediaType -eq 3) { $media = 'HDD' } elseif ([int]$f.MediaType -eq 4) { $media = 'SSD' }
            }
        }
        if (-not $bus) { if ([string]$d.InterfaceType -eq 'USB') { $bus = 'USB' } elseif ([string]$d.InterfaceType) { $bus = [string]$d.InterfaceType } }
        $letras = @()
        try {
            foreach ($p in @(Get-CimAssociatedInstance -InputObject $d -ResultClassName Win32_DiskPartition -ErrorAction Stop)) {
                foreach ($ld in @(Get-CimAssociatedInstance -InputObject $p -ResultClassName Win32_LogicalDisk -ErrorAction SilentlyContinue)) { $letras += ([string]$ld.DeviceID).TrimEnd(':') }
            }
        } catch { }
        $discos += New-Object psobject -Property @{
            Numero = $n; Modelo = ([string]$d.Model).Trim(); Tam = [long]$d.Size; Bus = $bus; Media = $media; Letras = @($letras)
            HostKit = ($letraKit -and (@($letras) -contains $letraKit)); EsUsb = ($bus -eq 'USB')
        }
    }
    return @($discos | Sort-Object Numero)
}

function Get-DescripcionDisco {
    param($D)
    $tipo = (@($D.Bus, $D.Media) | Where-Object { $_ }) -join ' '
    $letras = ''
    if (@($D.Letras).Count -gt 0) { $letras = ' [' + ((@($D.Letras) | ForEach-Object { $_ + ':' }) -join ' ') + ']' }
    return ('Disco {0}: {1} - {2} GB{3}{4}' -f $D.Numero, $D.Modelo, (Format-GB $D.Tam), $(if ($tipo) { ' - ' + $tipo } else { '' }), $letras)
}

# ---------------------------------------------------------------- escaneo

function Test-TeclaQ {
    try { if ($Host.UI.RawUI.KeyAvailable) { $k = $Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown'); return ([string]$k.Character).ToLower() -eq 'q' } } catch { }
    return $false
}

function Invoke-ScanSuperficie {
    # Devuelve @{ Checks; Grafico; Zonas; Resumen }. $Fuente solo se usa en las pruebas (una fuente sobre un archivo).
    param($Disco, [string]$Modo = 'muestreo', [int]$TopeMin = 20, $Fuente = $null, [int]$ZonaOverride = 0)
    Initialize-SuperficieCs
    $S = 'Discos'
    $id = 'disco{0}.superficie' -f $Disco.Numero
    $completo = ($Modo -eq 'completo')
    $zona = $script:SupZonaMuestreo
    if ($completo) { $zona = $script:SupZonaCompleto }
    if ($ZonaOverride -gt 0) { $zona = $ZonaOverride }
    $src = $Fuente
    if (-not $src) { $src = [DinTech.PhysicalSource]::Open([int]$Disco.Numero, $script:SupBloque) }
    $zonas = New-Object System.Collections.ArrayList
    $cacheCheck = $null
    $porTiempo = $false; $cancelado = $false
    $t0 = Get-Date
    try {
        $sc = New-Object DinTech.SurfaceScanner($src, $script:SupBloque)
        $sc.MaxConsecutive = $script:SupCortarSeguidos
        $sc.MaxTotal = $script:SupCortarTotal
        $tam = [long]$src.Length

        # autocomprobación de caché: dos lecturas seguidas de la misma zona (a ~40% del disco)
        try {
            $off = [long]([math]::Floor($tam * 0.4 / $zona) * $zona)
            $ct = $sc.CacheTest($off, $zona)
            $cacheCheck = @{ Ms1 = $ct[0]; Ms2 = $ct[1]; Ilegibles = [int]$ct[2]; Sospechosa = (Test-CacheSospechosa -Ms1 $ct[0] -Ms2 $ct[1]) }
        } catch { }

        $plan = $null
        $totalZonas = [long][math]::Ceiling($tam / [double]$zona)
        if (-not $completo) {
            $plan = @(New-PlanZonas -Tam $tam -ZonaBytes $zona -Cantidad (Get-CantidadZonasMuestreo -Tam $tam))
            $totalZonas = $plan.Count
        }
        $tope = $TopeMin * 60.0
        for ($i = 0; $i -lt $totalZonas; $i++) {
            $o = 0L
            if ($completo) { $o = [long]$i * $zona } else { $o = [long]$plan[$i] }
            [void]$zonas.Add($sc.ScanZone($o, $zona))
            if ($sc.Stopped) { break }
            $el = ((Get-Date) - $t0).TotalSeconds
            if (-not $completo -and $el -ge $tope) { $porTiempo = $true; break }
            if (($i % 4) -eq 0 -or $i -eq ($totalZonas - 1)) {
                $hechas = $i + 1
                $vel = 0.0; if ($sc.OkMs -gt 0) { $vel = ($sc.OkBytes / 1048576.0) / ($sc.OkMs / 1000.0) }
                $resta = ''
                if ($el -gt 5 -and $hechas -gt 4) { $seg = $el / $hechas * ($totalZonas - $hechas); if (-not $completo) { $seg = [math]::Min($seg, [math]::Max(0, $tope - $el)) }; $resta = (' - faltan ~{0} min' -f [math]::Ceiling($seg / 60.0)) }
                Write-Host ("`r      zona {0} de {1} - {2} MB/s - ilegibles {3} - lentos (>600 ms) {4}{5}   " -f $hechas, $totalZonas, [math]::Round($vel), $sc.Counts[6], $sc.Counts[5], $resta) -NoNewline
            }
            if (Test-TeclaQ) { $cancelado = $true; break }
        }
        Write-Host ''
    } finally {
        if (-not $Fuente) { $src.Dispose() }
    }
    $dur = ((Get-Date) - $t0)

    # ---- resultados
    $c = $sc.Counts
    $leidoBytes = [double]$sc.OkBytes
    $velProm = 0.0; if ($sc.OkMs -gt 0) { $velProm = ($sc.OkBytes / 1048576.0) / ($sc.OkMs / 1000.0) }
    $velMax = 0.0; $velMin = [double]::MaxValue; $nZ = 0
    foreach ($q in $zonas) { if ($q.OkMs -gt 0) { $nZ++; $v = $q.MBps; if ($v -gt $velMax) { $velMax = $v }; if ($v -lt $velMin) { $velMin = $v } } }
    if ($nZ -eq 0) { $velMin = 0.0 }
    $veredicto = Get-VeredictoSuperficie -Ilegibles $c[6] -Lentos600 $c[5] -Entre200y600 $c[4]
    $modoTxt = 'muestreo'
    if ($completo) { $modoTxt = 'completo' }
    $cob = ''
    if ($completo) { $cob = ('Se leyeron {0} GB de {1} GB.' -f (Format-GB $leidoBytes), (Format-GB $tam)) }
    else { $cob = ('Muestreo: {0} zonas de {1} MB, {2} GB leídos de {3} GB ({4} %).' -f $zonas.Count, ($zona / 1048576), (Format-GB $leidoBytes), (Format-GB $tam), [math]::Round(100.0 * $leidoBytes / [math]::Max($tam, 1), 1)) }
    $extra = @()
    $extra += (Get-DescripcionDisco $Disco)
    $extra += ('Modo: {0}. {1} Duración {2} min.' -f $modoTxt, $cob, [math]::Round($dur.TotalMinutes, 1))
    $extra += ('Bloques de 128 KB por latencia: menos de 5 ms: {0} | menos de 20 ms: {1} | menos de 50 ms: {2} | menos de 200 ms: {3} | menos de 600 ms: {4} | más de 600 ms: {5} | ilegibles: {6}' -f $c[0], $c[1], $c[2], $c[3], $c[4], $c[5], $c[6])
    $extra += ('Velocidad por zona: promedio {0} MB/s, mínima {1} MB/s, máxima {2} MB/s. Latencia máxima {3} ms.' -f [math]::Round($velProm), [math]::Round($velMin), [math]::Round($velMax), [math]::Round($sc.MaxMs))
    if ($sc.BadOffsets.Count -gt 0) { $extra += ('Primeros ilegibles en (GB): ' + ((@($sc.BadOffsets) | Select-Object -First 10 | ForEach-Object { Format-GB $_ }) -join ', ')) }
    if ($sc.SlowOffsets.Count -gt 0) { $extra += ('Primeros bloques de más de 600 ms en (GB): ' + ((@($sc.SlowOffsets) | Select-Object -First 10 | ForEach-Object { Format-GB $_ }) -join ', ')) }
    if ($sc.Stopped) { $extra += ('Se cortó la lectura: ' + $sc.StopReason + ' (protección del disco).') }
    if ($porTiempo) { $extra += ('Se llegó al tope de tiempo ({0} min): se leyeron {1} de {2} zonas previstas, repartidas por todo el disco.' -f $TopeMin, $zonas.Count, $totalZonas) }
    if ($cancelado) { $extra += 'La lectura se detuvo a pedido (tecla Q): el resultado es parcial.' }
    if (-not $completo -and $zonas.Count -lt [math]::Min($script:SupZonasMin, $totalZonas) -and -not $sc.Stopped) { $extra += ('No se llegó al mínimo de {0} zonas: cobertura reducida.' -f $script:SupZonasMin) }

    $txt = ''
    switch ($veredicto) {
        'FAIL' { $txt = ('Se encontraron {0} bloque(s) ilegible(s) y {1} de más de 600 ms: la superficie tiene sectores dañados o una lectura inestable. Conviene resguardar los datos y no entregarlo así.' -f $c[6], $c[5]) }
        'REVISAR' { $txt = ('Pocos bloques lentos ({0} de más de 600 ms, {1} entre 200 y 600 ms) y ninguno ilegible. Repetir la prueba, mirar SMART y revisar el cable/puerto antes de decidir.' -f $c[5], $c[4]) }
        default { $txt = ('Sin bloques ilegibles ni lentos en lo leído ({0} GB de {1} GB).' -f (Format-GB $leidoBytes), (Format-GB $tam)) }
    }
    if ($veredicto -eq 'OK' -and -not $completo) { $txt += ' El muestreo no garantiza el resto del disco: para eso está el modo completo.' }
    $checks = @()
    $nombre = ('Superficie del disco {0} (lectura)' -f $Disco.Numero)
    $estadoFinal = $veredicto
    if ($cancelado -and $veredicto -eq 'OK') { $estadoFinal = 'NA'; $txt = 'La lectura se canceló antes de terminar: no hay resultado completo. ' + $txt }
    $checks += New-Check $S $id $nombre $estadoFinal $txt $extra

    $vc = Test-VelocidadSuperficie -Bus $Disco.Bus -Media $Disco.Media -Promedio $velProm -Maximo $velMax
    if ($nZ -gt 0) { $checks += New-Check $S ($id + '.velocidad') ('Velocidad de lectura del disco {0}' -f $Disco.Numero) $vc.Estado $vc.Texto }
    if ($cacheCheck) {
        if ($cacheCheck.Ilegibles -gt 0) {
            $checks += New-Check $S ($id + '.cache') ('Autocomprobación de caché del disco {0}' -f $Disco.Numero) 'NA' 'La zona usada para comprobar la caché tenía bloques ilegibles: no se pudo hacer la comprobación.'
        } elseif ($cacheCheck.Sospechosa) {
            $checks += New-Check $S ($id + '.cache') ('Autocomprobación de caché del disco {0}' -f $Disco.Numero) 'WARN' ('La segunda lectura de la misma zona fue {0} veces más rápida ({1} ms contra {2} ms): el disco o el adaptador USB responden desde su caché. Las latencias de lecturas repetidas no son confiables; esta prueba lee cada zona una sola vez, por eso no se ve afectada.' -f [math]::Round($cacheCheck.Ms1 / [math]::Max($cacheCheck.Ms2, 0.001), 1), [math]::Round($cacheCheck.Ms2), [math]::Round($cacheCheck.Ms1))
        } else {
            $checks += New-Check $S ($id + '.cache') ('Autocomprobación de caché del disco {0}' -f $Disco.Numero) 'OK' ('La segunda lectura de la misma zona no fue anormalmente rápida ({0} ms contra {1} ms): se está leyendo del disco.' -f [math]::Round($cacheCheck.Ms2), [math]::Round($cacheCheck.Ms1))
        }
    }
    $svg = New-CurvaSuperficieSvg -Zonas $zonas -TamBytes $tam -Titulo ('Curva de velocidad de lectura - disco {0} ({1})' -f $Disco.Numero, $Disco.Modelo)
    return @{ Checks = $checks; Svg = $svg; Zonas = $zonas; Estado = $estadoFinal; Disco = $Disco; Modo = $modoTxt }
}

function Save-ZonasCsv {
    param($Res, [string]$Ruta)
    try {
        $inv = [System.Globalization.CultureInfo]::InvariantCulture
        $l = New-Object System.Collections.ArrayList
        [void]$l.Add('offset_gb,mb_s,max_ms,menos_5,menos_20,menos_50,menos_200,hasta_600,mas_600,ilegibles')
        foreach ($z in @($Res.Zonas | Sort-Object { $_.Offset })) {
            [void]$l.Add(('{0},{1},{2},{3},{4},{5},{6},{7},{8},{9}' -f ([math]::Round($z.Offset / 1073741824.0, 3)).ToString($inv), ([math]::Round($z.MBps, 1)).ToString($inv), ([math]::Round($z.MaxMs, 1)).ToString($inv), $z.Counts[0], $z.Counts[1], $z.Counts[2], $z.Counts[3], $z.Counts[4], $z.Counts[5], $z.Counts[6]))
        }
        Set-Content -Path $Ruta -Value $l -Encoding UTF8
    } catch { }
}

# ---------------------------------------------------------------- opción del menú de la Etapa 4

function Invoke-SuperficieDisco {
    # Elegir disco, confirmar (USB), elegir muestreo o completo y devolver los checks. El gráfico queda en $script:Ctx.GraficosSuperficie.
    $S = 'Discos'
    Write-Host ''
    Write-Host '=== SUPERFICIE DE UN DISCO (lectura) ===' -ForegroundColor Cyan
    Write-Host 'Solo LEE: no escribe nada en el disco. Mide cuánto tarda cada bloque de 128 KB y busca sectores ilegibles o lentos.' -ForegroundColor Gray
    $discos = @(Get-DiscosSuperficie)
    if ($discos.Count -eq 0) {
        Write-Host 'No se encontraron discos físicos.' -ForegroundColor Yellow
        return @(New-Check $S 'disco.superficie' 'Superficie de discos (lectura)' 'NA' 'No se encontraron discos físicos para leer.')
    }
    Write-Host ''
    foreach ($d in $discos) {
        $m = ''
        if ($d.HostKit) { $m = '   <-- el kit corre desde este disco: no se escanea' }
        elseif ($d.EsUsb) { $m = '   (USB: pide confirmación)' }
        Write-Host ('  ' + (Get-DescripcionDisco $d) + $m)
    }
    $r = (Read-Host 'Número del disco a leer (Enter = cancelar)').Trim()
    if (-not $r) { return @() }
    $n = 0
    if (-not [int]::TryParse($r, [ref]$n)) { Write-Host 'Número no válido.' -ForegroundColor Yellow; return @() }
    $d = $discos | Where-Object { $_.Numero -eq $n } | Select-Object -First 1
    if (-not $d) { Write-Host 'Ese disco no existe.' -ForegroundColor Yellow; return @() }
    if ($d.HostKit) {
        Write-Host ('El disco {0} es el que tiene el kit (pendrive o disco desde el que corre DinTech-Check): no se escanea para no interferir con el programa ni dañar el reporte.' -f $d.Numero) -ForegroundColor Yellow
        Write-Host 'Para leerlo, ejecutá el kit desde otro disco o copiá la carpeta del kit a otro equipo.' -ForegroundColor Yellow
        return @(New-Check $S ('disco{0}.superficie' -f $d.Numero) ('Superficie del disco {0} (lectura)' -f $d.Numero) 'NA' 'No se escaneó: es el disco desde el que corre el kit.')
    }
    if ($d.EsUsb) {
        Write-Host 'Es un disco USB. Se lee igual (solo lectura), pero un cable flojo, un puerto lento o el adaptador USB pueden dar lecturas lentas que no son del disco.' -ForegroundColor Yellow
        if (-not (Read-SiNo 'Continuar con este disco USB?' $false)) { return @() }
    }
    Write-Host ''
    Write-Host '  1) Muestreo (Enter): zonas de 16 MB repartidas por todo el disco, proporcional al tamaño y con tope de tiempo'
    Write-Host '  2) Completo: lee TODO el disco (puede tardar horas)'
    $mo = (Read-Host 'Elegí el modo').Trim()
    $modo = 'muestreo'; $tope = 20
    if ($mo -eq '2') {
        $modo = 'completo'
        $est = ''
        $v = 100.0; if ($d.Media -eq 'HDD') { $v = 100.0 } elseif ($d.Media -eq 'SSD') { $v = 400.0 } elseif ($d.Bus -eq 'NVMe') { $v = 1500.0 } elseif ($d.EsUsb) { $v = 60.0 }
        $horas = ($d.Tam / 1048576.0 / $v) / 3600.0
        $est = ('Estimación muy aproximada con {0} MB/s: {1} horas.' -f [math]::Round($v), ([math]::Round($horas, 1)))
        Write-Host ('El modo completo lee los {0} GB del disco. {1} Puede tardar horas.' -f (Format-GB $d.Tam), $est) -ForegroundColor Yellow
        Write-Host 'Podés cortarlo cuando quieras apretando Q (el resultado queda parcial).' -ForegroundColor Yellow
        if (-not (Read-SiNo 'Empezar la lectura completa?' $false)) { return @() }
    } else {
        $t = (Read-Host 'Tope de tiempo en minutos (Enter = 20)').Trim()
        $tn = 20
        if ($t -and [int]::TryParse($t, [ref]$tn) -and $tn -ge 1) { $tope = $tn }
    }
    Write-Host 'Leyendo... (Q = detener)' -ForegroundColor Gray
    $res = $null
    try { $res = Invoke-ScanSuperficie -Disco $d -Modo $modo -TopeMin $tope -Fuente $script:SupFuentePrueba -ZonaOverride $script:SupZonaPrueba }
    catch {
        Write-Host ('No se pudo leer el disco: ' + $_.Exception.Message) -ForegroundColor Yellow
        Write-Log 'WARN' ('Superficie disco {0}: {1}' -f $d.Numero, $_.Exception.Message)
        return @(New-Check $S ('disco{0}.superficie' -f $d.Numero) ('Superficie del disco {0} (lectura)' -f $d.Numero) 'NA' ('No se pudo abrir el disco para leerlo: ' + $_.Exception.Message))
    }
    if ($res.Svg) {
        if (-not $script:Ctx.GraficosSuperficie) { $script:Ctx.GraficosSuperficie = New-Object System.Collections.ArrayList }
        [void]$script:Ctx.GraficosSuperficie.Add(@{ Titulo = ('Curva de velocidad de lectura - disco {0} ({1})' -f $d.Numero, $d.Modelo); Svg = $res.Svg })
    }
    if ($script:Ctx.LogsDir) { Save-ZonasCsv -Res $res -Ruta (Join-Path $script:Ctx.LogsDir ('superficie_disco{0}.csv' -f $d.Numero)) }
    $col = 'Green'; if ($res.Estado -eq 'FAIL') { $col = 'Red' } elseif ($res.Estado -eq 'REVISAR' -or $res.Estado -eq 'WARN') { $col = 'Yellow' }
    Write-Host ('Resultado: {0}. {1}' -f $res.Estado, $res.Checks[0].Detalle) -ForegroundColor $col
    return @($res.Checks)
}
