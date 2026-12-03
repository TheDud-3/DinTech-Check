# RamTest.ps1 - Prueba de RAM dentro de Windows (implementación propia, sin pendrive)
# Reserva una parte grande de la memoria libre, la llena con patrones y verifica que los datos vuelvan iguales.
# LIMITE HONESTO: desde adentro de Windows no se puede probar la memoria que ya usan Windows y los programas
# abiertos. Para cubrir todo hay que probar antes de que arranque el sistema (Diagnóstico de memoria de Windows
# o MemTest86). Esta prueba sirve para detectar errores evidentes de RAM, controlador o fuente.
# Compatible con Windows PowerShell 5.0 o superior (el código C# es de la versión 5). Guardar como UTF-8 con BOM.

$script:RamTestCodigo = @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Threading;

public static class DinTechRamTest
{
    public static volatile bool Cancel;
    public static volatile bool Finished;
    public static long TotalBytes;
    public static long BytesVerified;
    public static long ErrorCount;
    public static int PassesDone;
    public static string CurrentPattern = "";
    public static string FatalError = "";
    public static int InjectAtPass = 0;
    public static int DwellMs = 2000;
    public static List<string> ErrorSamples = new List<string>();
    static readonly object Lock = new object();
    static Thread Boss;
    const int BlockWords = 32 * 1024 * 1024;   // 256 MB por bloque

    static readonly string[] Names = new string[] {
        "Direcciones (hash)", "Alterno 0xAAAA", "Alterno 0x5555", "Un bit recorriendo cada posicion",
        "Aleatorio A", "Aleatorio B (complemento de A)", "Todo ceros", "Todo unos" };

    static void Reset()
    {
        Cancel = false; Finished = false; TotalBytes = 0; BytesVerified = 0; ErrorCount = 0; PassesDone = 0;
        CurrentPattern = ""; FatalError = "";
        lock (Lock) { ErrorSamples = new List<string>(); }
    }

    public static void Start(long megabytes, int seconds, int threads)
    {
        Reset();
        Boss = new Thread(delegate () { Run(megabytes, seconds, threads); });
        Boss.IsBackground = true;
        Boss.Start();
    }

    static void Run(long megabytes, int seconds, int threads)
    {
        try
        {
            List<ulong[]> blocks = new List<ulong[]>();
            long remaining = megabytes * 1024L * 1024L / 8L;
            while (remaining > 0 && !Cancel)
            {
                int len = (int)Math.Min((long)BlockWords, remaining);
                ulong[] b;
                try { b = new ulong[len]; }
                catch (OutOfMemoryException) { break; }
                for (int k = 0; k < len; k += 512) { b[k] = 1UL; }   // toca cada pagina de 4 KB
                blocks.Add(b);
                remaining -= len;
                TotalBytes += (long)len * 8L;
            }
            if (blocks.Count == 0) { FatalError = "No se pudo reservar memoria."; return; }
            Core(blocks, threads, seconds, 0);
        }
        catch (Exception ex) { FatalError = ex.Message; }
        finally { Finished = true; }
    }

    static void Core(List<ulong[]> blocks, int threads, int seconds, int maxPasses)
    {
        Stopwatch sw = Stopwatch.StartNew();
        int pass = 0;
        while (!Cancel)
        {
            pass++;
            for (int p = 0; p < Names.Length && !Cancel; p++)
            {
                if (seconds > 0 && sw.Elapsed.TotalSeconds >= seconds) { return; }
                CurrentPattern = "Pasada " + pass + ": " + Names[p];
                int pp = p; int ps = pass;
                ForBlocks(blocks, threads, delegate (ulong[] b, int bi) { WriteBlock(b, bi, pp, ps); });
                if (InjectAtPass == pass && p == 0 && blocks[0].Length > 12345) { blocks[0][12345] ^= 0x10UL; }
                if (DwellMs > 0 && !Cancel) { Thread.Sleep(DwellMs); }
                ForBlocks(blocks, threads, delegate (ulong[] b, int bi) { VerifyBlock(b, bi, pp, ps); });
            }
            if (!Cancel) { PassesDone = pass; }
            if (maxPasses > 0 && pass >= maxPasses) { return; }
        }
    }

    static void ForBlocks(List<ulong[]> blocks, int threads, Action<ulong[], int> work)
    {
        if (threads < 1) { threads = 1; }
        List<Thread> ts = new List<Thread>();
        for (int t = 0; t < threads; t++)
        {
            int mine = t;
            Thread th = new Thread(delegate ()
            {
                for (int i = mine; i < blocks.Count; i += threads)
                {
                    if (Cancel) { return; }
                    work(blocks[i], i);
                }
            });
            th.IsBackground = true;
            ts.Add(th);
            th.Start();
        }
        foreach (Thread th in ts) { th.Join(); }
    }

    static ulong Seed(int bi, int pass)
    {
        return (0x9E3779B97F4A7C15UL * (ulong)(bi + 1)) ^ (0xD1B54A32D192ED03UL * (ulong)(pass + 7));
    }

    static void WriteBlock(ulong[] b, int bi, int pattern, int pass)
    {
        long baseIdx = (long)bi * BlockWords;
        int n = b.Length;
        ulong x = Seed(bi, pass);
        for (int i = 0; i < n; i++)
        {
            if ((i & 0xFFFFF) == 0 && Cancel) { return; }
            b[i] = Expected(pattern, baseIdx + i, ref x);
        }
    }

    static ulong Expected(int pattern, long gi, ref ulong x)
    {
        switch (pattern)
        {
            case 0: return ((ulong)gi * 0x9E3779B97F4A7C15UL) ^ 0xA5A5A5A55A5A5A5AUL;
            case 1: return 0xAAAAAAAAAAAAAAAAUL;
            case 2: return 0x5555555555555555UL;
            case 3: return 1UL << (int)(gi & 63);
            case 4: x ^= x << 13; x ^= x >> 7; x ^= x << 17; return x;
            case 5: x ^= x << 13; x ^= x >> 7; x ^= x << 17; return ~x;
            case 6: return 0UL;
            default: return ulong.MaxValue;
        }
    }

    static int BitCount(ulong v)
    {
        int c = 0;
        while (v != 0UL) { v &= v - 1UL; c++; }
        return c;
    }

    static void VerifyBlock(ulong[] b, int bi, int pattern, int pass)
    {
        long baseIdx = (long)bi * BlockWords;
        int n = b.Length;
        ulong x = Seed(bi, pass);
        long errs = 0;
        for (int i = 0; i < n; i++)
        {
            if ((i & 0xFFFFF) == 0 && Cancel) { break; }
            ulong e = Expected(pattern, baseIdx + i, ref x);
            ulong g = b[i];
            if (g != e)
            {
                errs++;
                lock (Lock)
                {
                    if (ErrorSamples.Count < 20)
                    {
                        ErrorSamples.Add(string.Format("{0} | desplazamiento {1} MB | esperado 0x{2:X16} | leido 0x{3:X16} | bits distintos: {4}",
                            Names[pattern], ((baseIdx + i) * 8L) / (1024L * 1024L), e, g, BitCount(e ^ g)));
                    }
                }
            }
        }
        if (errs > 0) { Interlocked.Add(ref ErrorCount, errs); }
        Interlocked.Add(ref BytesVerified, (long)n * 8L);
    }

    // Autocomprobacion: con un bit alterado a proposito el detector DEBE avisar; sin alterar, NO debe avisar.
    public static string SelfCheck()
    {
        try
        {
            int oldDwell = DwellMs;
            DwellMs = 0;
            List<ulong[]> blocks = new List<ulong[]>();
            blocks.Add(new ulong[2 * 1024 * 1024]);
            Reset(); InjectAtPass = 1;
            Core(blocks, 2, 0, 1);
            long conInyeccion = ErrorCount;
            Reset(); InjectAtPass = 0;
            Core(blocks, 2, 0, 1);
            long sinInyeccion = ErrorCount;
            DwellMs = oldDwell;
            Reset();
            if (conInyeccion >= 1 && sinInyeccion == 0) { return "OK"; }
            return "FALLO: con error inyectado detecto " + conInyeccion + ", sin inyectar detecto " + sinInyeccion;
        }
        catch (Exception ex) { return "FALLO: " + ex.Message; }
    }

    public static string Samples()
    {
        lock (Lock) { return string.Join("\n", ErrorSamples.ToArray()); }
    }
}
'@

function Initialize-RamTest {
    if ('DinTechRamTest' -as [type]) { return $true }
    try {
        Add-Type -TypeDefinition $script:RamTestCodigo -ErrorAction Stop
        return $true
    } catch {
        Write-Host ('      No se pudo compilar la prueba de RAM: ' + $_.Exception.Message) -ForegroundColor Yellow
        return $false
    }
}

function Get-MbObjetivoRam {
    # 70% de la memoria libre (deja margen para que Windows no tenga que paginar)
    param([int]$Porcentaje = 70)
    $os = @(Get-CimSafe -ClassName 'Win32_OperatingSystem')
    if ($os.Count -eq 0 -or -not $os[0].FreePhysicalMemory) { return 0 }
    $libreMb = [double]$os[0].FreePhysicalMemory / 1024
    $mb = [math]::Floor($libreMb * $Porcentaje / 100 / 64) * 64
    if (-not [Environment]::Is64BitProcess -and $mb -gt 1500) { $mb = 1472 }
    return [int][math]::Max($mb, 0)
}

function Invoke-RamTestPropio {
    param([int]$Minutos = 15, [int]$Porcentaje = 70)
    $S = 'RAM en Windows (prueba propia)'
    $c = @()
    if (-not (Initialize-RamTest)) {
        return @(New-Check $S 'ramp.compilar' 'Prueba de RAM propia' 'WARN' 'No se pudo preparar la prueba (falta el compilador de .NET). Usar el Diagnóstico de memoria de Windows o MemTest86.')
    }
    $totalMb = 0
    $os = @(Get-CimSafe -ClassName 'Win32_OperatingSystem')
    if ($os.Count -gt 0 -and $os[0].TotalVisibleMemorySize) { $totalMb = [math]::Round([double]$os[0].TotalVisibleMemorySize / 1024) }
    $mb = Get-MbObjetivoRam -Porcentaje $Porcentaje
    if ($mb -lt 256) {
        return @(New-Check $S 'ramp.memoria' 'Prueba de RAM propia' 'WARN' 'No hay memoria libre suficiente para probar (cerrá programas y repetí).')
    }
    $seg = [int]($Minutos * 60 * (Get-Escala))
    if ($seg -lt 10) { $seg = 10 }
    $hilos = [math]::Max(1, [math]::Min([Environment]::ProcessorCount, 8))

    Write-Host ''
    Write-Host ("=== RAM EN WINDOWS: {0} min, {1} MB de {2} MB ({3} hilos) ===" -f $Minutos, $mb, $totalMb, $hilos) -ForegroundColor Cyan
    Write-Host '      autocomprobación del detector (se altera un bit a propósito y tiene que detectarlo)...' -ForegroundColor DarkGray
    $auto = [DinTechRamTest]::SelfCheck()
    if ($auto -ne 'OK') {
        return @(New-Check $S 'ramp.auto' 'Autocomprobación del detector' 'WARN' ('La autocomprobación falló, así que el resultado no sería confiable: ' + $auto))
    }
    Set-EstadoEstres 'RAM propia'
    $desde = Get-Date
    $t0 = Get-Date
    [DinTechRamTest]::Start([long]$mb, $seg, $hilos)
    try {
        $ult = -30
        while (-not [DinTechRamTest]::Finished) {
            Start-Sleep -Seconds 2
            $el = ((Get-Date) - $t0).TotalSeconds
            if (($el - $ult) -ge 30) {
                $ult = $el
                Write-Host ("      {0:00}:{1:00}  {2} | verificado {3} GB | errores {4}" -f [int][math]::Floor($el / 60), [int]($el % 60), [DinTechRamTest]::CurrentPattern, [math]::Round([DinTechRamTest]::BytesVerified / 1GB, 1), [DinTechRamTest]::ErrorCount) -ForegroundColor DarkGray
            }
            if ($el -gt ($seg + 600)) { [DinTechRamTest]::Cancel = $true }   # seguridad: no se cuelga para siempre
        }
    } finally {
        [DinTechRamTest]::Cancel = $true
        Start-Sleep -Milliseconds 300
    }
    $dur = ((Get-Date) - $t0).TotalMinutes
    $errs = [DinTechRamTest]::ErrorCount
    $pasadas = [DinTechRamTest]::PassesDone
    $probadoMb = [math]::Round([DinTechRamTest]::TotalBytes / 1MB)
    $muestras = @(([DinTechRamTest]::Samples()) -split "`n" | Where-Object { $_ })
    $fatal = [DinTechRamTest]::FatalError

    if ($fatal) {
        $c += New-Check $S 'ramp.resultado' 'Resultado de la prueba de RAM' 'WARN' ('La prueba no pudo completarse: ' + $fatal)
    } elseif ($errs -gt 0) {
        $c += New-Check $S 'ramp.resultado' 'Resultado de la prueba de RAM' 'FAIL' ("{0} error(es) de memoria detectados: la RAM, el controlador de memoria, la placa o la fuente tienen un problema. Confirmar con MemTest86 y probar los módulos de a uno." -f $errs) (Format-Lista $muestras 12)
    } elseif ($pasadas -lt 1) {
        $c += New-Check $S 'ramp.resultado' 'Resultado de la prueba de RAM' 'WARN' ("La prueba no llegó a completar una pasada en {0} min: subir el tiempo para tener un resultado concluyente." -f [math]::Round($dur, 1))
    } else {
        $c += New-Check $S 'ramp.resultado' 'Resultado de la prueba de RAM' 'OK' ("Sin errores: {0} pasada(s) completas con 8 patrones sobre {1} MB en {2} min." -f $pasadas, $probadoMb, [math]::Round($dur, 1))
    }
    $pct = 0
    if ($totalMb -gt 0) { $pct = [math]::Round($probadoMb * 100 / $totalMb) }
    # Paso 9: guarda la cobertura (% de la RAM INSTALADA) para el reporte y el resumen del cliente
    try {
        if (Set-CoberturaRam -Carpeta $script:Ctx.RunDir -ProbadaMB $probadoMb -Fuente 'la prueba de RAM propia') {
            $cob = Get-CoberturaRam -Carpeta $script:Ctx.RunDir
            if ($cob) { $totalMb = [int]$cob.InstaladaMB; $pct = [math]::Round($cob.Pct) }
        }
    } catch { }
    $c += New-Check $S 'ramp.cobertura' 'Cobertura de la prueba' 'INFO' ("Se probaron {0} MB de {1} MB ({2}% de la RAM). Lo que usan Windows y los programas abiertos no se puede probar desde adentro: para cubrir todo usá el Diagnóstico de memoria de Windows o MemTest86." -f $probadoMb, $totalMb, $pct)
    $c += New-Check $S 'ramp.auto' 'Autocomprobación del detector' 'OK' 'Antes de empezar se alteró un bit a propósito y el detector lo encontró; sin alterar no dio falsos errores.'
    $c += New-CheckEventos -Seccion $S -Id 'ramp.eventos' -Desde $desde
    try {
        $txt = @("PRUEBA DE RAM EN WINDOWS", ("Inicio: {0}" -f $desde.ToString('yyyy-MM-dd HH:mm:ss')), ("Memoria probada: {0} MB de {1} MB" -f $probadoMb, $totalMb), ("Pasadas completas: {0}" -f $pasadas), ("Errores: {0}" -f $errs)) + $muestras
        Set-Content -Path (Join-Path $script:Ctx.LogsDir 'ramtest_resultado.txt') -Value $txt -Encoding UTF8
    } catch { }
    return $c
}
