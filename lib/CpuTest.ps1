# CpuTest.ps1 - Verificador de CPU propio (Paso 10, v1.6): complemento de Prime95, NO un reemplazo.
# Compila (una sola vez) un ejecutable en C# 5 que, con un hilo por procesador logico, repite SHA-256, compresion,
# enteros grandes y coma flotante y compara cada resultado con una referencia: una discrepancia es un error de calculo.
# Se usa cuando Prime95 no deja verificaciones. Tambien clasifica como murio un proceso (NTSTATUS).
# Compatible con Windows PowerShell 5.0 o superior. Guardar siempre como UTF-8 con BOM.

$script:CpuVerifFuente = @'
// cpuverif.cs - Verificador de CPU propio de DinTech-Check (complemento de Prime95)
// Compatible con C# 5 (compilador de Windows PowerShell 5.x): sin interpolacion de cadenas, sin ?., sin nameof.
// Un hilo por procesador logico repite SHA-256, compresion, enteros grandes y coma flotante,
// y compara cada resultado con una referencia calculada al inicio. Una discrepancia es un error de calculo.
// Codigos de salida: 0 sin errores | 2 errores de calculo | 3 autocomprobacion fallida | 4 referencia inestable
//                    90 error interno | 91 argumentos invalidos. Cualquier otro valor lo pone Windows (p. ej. NTSTATUS).
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Numerics;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Threading;

namespace DinTechCpu
{
    public sealed class Rng
    {
        private ulong s;
        public Rng(ulong seed) { s = (seed == 0UL) ? 88172645463325252UL : seed; }
        public ulong Next()
        {
            s ^= s >> 12; s ^= s << 25; s ^= s >> 27;
            return s * 2685821657736338717UL;
        }
        public byte NextByte() { return (byte)(Next() >> 56); }
    }

    // Datos de trabajo de un hilo. Todos los hilos los construyen igual, asi comparten la misma referencia.
    public sealed class Work
    {
        public byte[] Src;
        public byte[] Buf;
        public byte[] Text;
        public BigInteger A, B, M, E;
        public HashAlgorithm Sha;

        public Work()
        {
            try { Sha = new SHA256Managed(); }
            catch (Exception) { Sha = SHA256.Create(); }   // con FIPS activado SHA256Managed no esta permitido
            Rng r = new Rng(0x1234ABCDUL);
            Src = new byte[32768];
            for (int i = 0; i < Src.Length; i++) Src[i] = r.NextByte();
            Buf = new byte[Src.Length];
            Text = new byte[131072];
            for (int i = 0; i < Text.Length; i++) Text[i] = (byte)((r.NextByte() & 0x0F) + 65);
            A = RandBig(r, 96); B = RandBig(r, 96); M = RandBig(r, 96) | BigInteger.One; E = RandBig(r, 32);
            if (M < 3) M = M + 1000003;
        }

        private static BigInteger RandBig(Rng r, int bytes)
        {
            byte[] b = new byte[bytes + 1];
            for (int i = 0; i < bytes; i++) b[i] = r.NextByte();
            b[bytes] = 0;                     // sin signo
            b[bytes - 1] |= 0x80;             // tamano completo
            return new BigInteger(b);
        }
    }

    public static class Kern
    {
        public const int Count = 4;
        public static readonly string[] Names = new string[] { "SHA-256", "compresion", "enteros grandes", "coma flotante" };

        public static byte[] Run(int k, Work w, bool inject)
        {
            byte[] r;
            switch (k)
            {
                case 0: r = Sha(w); break;
                case 1: r = Comp(w); break;
                case 2: r = Big(w); break;
                default: r = Flt(w); break;
            }
            if (inject && r.Length > 0) r[0] ^= 0x08;    // error inyectado a proposito (autocomprobacion)
            return r;
        }

        private static byte[] Sha(Work w)
        {
            Buffer.BlockCopy(w.Src, 0, w.Buf, 0, w.Src.Length);
            byte[] h = null;
            for (int i = 0; i < 40; i++)
            {
                h = w.Sha.ComputeHash(w.Buf);
                Buffer.BlockCopy(h, 0, w.Buf, (i * 32) % (w.Buf.Length - 32), 32);
            }
            return h;
        }

        private static ulong Fnv(byte[] d, int len)
        {
            ulong h = 14695981039346656037UL;
            for (int i = 0; i < len; i++) { h ^= d[i]; h *= 1099511628211UL; }
            return h;
        }

        private static void PutU64(byte[] d, int off, ulong v)
        {
            for (int i = 0; i < 8; i++) d[off + i] = (byte)(v >> (8 * i));
        }

        private static byte[] Comp(Work w)
        {
            byte[] comp;
            using (MemoryStream ms = new MemoryStream())
            {
                using (DeflateStream ds = new DeflateStream(ms, CompressionMode.Compress, true))
                {
                    ds.Write(w.Text, 0, w.Text.Length);
                }
                comp = ms.ToArray();
            }
            byte[] back = new byte[w.Text.Length];
            using (MemoryStream ms2 = new MemoryStream(comp))
            using (DeflateStream dd = new DeflateStream(ms2, CompressionMode.Decompress))
            {
                int off = 0;
                while (off < back.Length)
                {
                    int n = dd.Read(back, off, back.Length - off);
                    if (n <= 0) break;
                    off += n;
                }
            }
            byte[] r = new byte[20];
            PutU64(r, 0, Fnv(comp, comp.Length));
            PutU64(r, 8, Fnv(back, back.Length));
            r[16] = (byte)comp.Length; r[17] = (byte)(comp.Length >> 8); r[18] = (byte)(comp.Length >> 16); r[19] = (byte)(comp.Length >> 24);
            return r;
        }

        private static byte[] Big(Work w)
        {
            BigInteger r1 = BigInteger.ModPow(w.A, w.E, w.M);
            BigInteger prod = BigInteger.Multiply(BigInteger.Multiply(w.A, w.B), BigInteger.Multiply(w.B, w.A));
            BigInteger q = BigInteger.Divide(prod, BigInteger.Multiply(w.B, w.A));
            BigInteger rem = BigInteger.Remainder(prod, w.M);
            byte[] x = r1.ToByteArray();
            byte[] y = rem.ToByteArray();
            byte[] r = new byte[x.Length + y.Length + 1];
            Buffer.BlockCopy(x, 0, r, 0, x.Length);
            Buffer.BlockCopy(y, 0, r, x.Length, y.Length);
            r[r.Length - 1] = (byte)((q == BigInteger.Multiply(w.A, w.B)) ? 1 : 0);
            return r;
        }

        private static byte[] Flt(Work w)
        {
            double x = 0.5, acc = 0.0;
            for (int i = 1; i <= 60000; i++)
            {
                x = Math.Sin(x * 1.37 + i * 1e-3) * 0.9 + Math.Cos(acc * 1e-6) * 0.1;
                acc += Math.Sqrt(x * x + 1.0) + Math.Log(2.0 + x) + 1.0 / (3.0 + x);
            }
            byte[] r = new byte[16];
            Buffer.BlockCopy(BitConverter.GetBytes(acc), 0, r, 0, 8);
            Buffer.BlockCopy(BitConverter.GetBytes(x), 0, r, 8, 8);
            return r;
        }
    }

    public sealed class ThreadArg
    {
        public int Index;
        public int Cpu = -1;
        public bool Pinned;
        public long[] Iter = new long[Kern.Count];
        public bool InjectOnce;
    }

    public static class Program
    {
        [DllImport("kernel32.dll")] private static extern IntPtr GetCurrentThread();
        [DllImport("kernel32.dll")] private static extern UIntPtr SetThreadAffinityMask(IntPtr h, UIntPtr mask);

        private static readonly object Lock = new object();
        private static volatile bool stop = false;
        private static int errores = 0;
        private static int errLineas = 0;
        private static string internoMsg = "";
        private static byte[][] refs = new byte[Kern.Count][];
        private static string dir = ".";
        private static Stopwatch clock = new Stopwatch();

        public static string Hex(byte[] d, int max)
        {
            StringBuilder sb = new StringBuilder();
            for (int i = 0; i < d.Length && i < max; i++) sb.Append(d[i].ToString("x2"));
            return sb.ToString();
        }

        public static bool Eq(byte[] a, byte[] b)
        {
            if (a == null || b == null || a.Length != b.Length) return false;
            for (int i = 0; i < a.Length; i++) if (a[i] != b[i]) return false;
            return true;
        }

        private static void Append(string file, string line)
        {
            try { File.AppendAllText(Path.Combine(dir, file), line + "\r\n"); } catch (Exception) { }
        }

        private static void WriteState(string estado, string autotest, int hilos, int pinned, ThreadArg[] args, string extra)
        {
            long[] tot = new long[Kern.Count];
            if (args != null)
                for (int a = 0; a < args.Length; a++)
                    for (int k = 0; k < Kern.Count; k++) tot[k] += Interlocked.Read(ref args[a].Iter[k]);
            StringBuilder sb = new StringBuilder();
            sb.AppendLine("estado=" + estado);
            sb.AppendLine("autotest=" + autotest);
            sb.AppendLine("hilos=" + hilos);
            sb.AppendLine("afinidad=" + pinned + "/" + hilos);
            sb.AppendLine("segundos=" + Math.Round(clock.Elapsed.TotalSeconds, 1).ToString(System.Globalization.CultureInfo.InvariantCulture));
            sb.AppendLine("iter_sha=" + tot[0]);
            sb.AppendLine("iter_compresion=" + tot[1]);
            sb.AppendLine("iter_enteros=" + tot[2]);
            sb.AppendLine("iter_flotante=" + tot[3]);
            sb.AppendLine("iter_total=" + (tot[0] + tot[1] + tot[2] + tot[3]));
            sb.AppendLine("errores=" + errores);
            if (internoMsg.Length > 0) sb.AppendLine("interno=" + internoMsg.Replace("\r", " ").Replace("\n", " "));
            if (extra != null && extra.Length > 0) sb.Append(extra);
            try { File.WriteAllText(Path.Combine(dir, "cpuverif_estado.txt"), sb.ToString(), Encoding.ASCII); } catch (Exception) { }
        }

        // Devuelve 0 = bien, 3 = autocomprobacion fallida, 4 = referencia inestable.
        public static int AutoTest(byte[][] outRefs, out string detalle)
        {
            detalle = "";
            Work w0 = new Work();
            byte[] abc = w0.Sha.ComputeHash(Encoding.ASCII.GetBytes("abc"));
            if (Hex(abc, 32) != "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
            {
                detalle = "SHA-256 no dio el resultado conocido de la cadena abc";
                return 3;
            }
            for (int k = 0; k < Kern.Count; k++)
            {
                Work w = new Work();
                byte[] r1 = Kern.Run(k, w, false);
                byte[] r2 = Kern.Run(k, w, false);
                byte[] r3 = Kern.Run(k, new Work(), false);
                if (!Eq(r1, r2) || !Eq(r1, r3))
                {
                    detalle = "el calculo de referencia de " + Kern.Names[k] + " no se repite igual";
                    return 4;
                }
                byte[] bad = Kern.Run(k, w, true);
                if (Eq(bad, r1))
                {
                    detalle = "no se detecto el error inyectado en " + Kern.Names[k];
                    return 3;
                }
                outRefs[k] = r1;
            }
            return 0;
        }

        private static void Pin(ThreadArg a)
        {
            if (a.Cpu < 0 || a.Cpu >= 64) return;
            try
            {
                Thread.BeginThreadAffinity();
                UIntPtr prev = SetThreadAffinityMask(GetCurrentThread(), new UIntPtr(1UL << a.Cpu));
                if (prev != UIntPtr.Zero) a.Pinned = true;
            }
            catch (Exception) { }
        }

        private static void ReportError(ThreadArg a, int k, long iter, byte[] got, Work w, bool injected)
        {
            bool igual = Eq(Kern.Run(k, w, false), refs[k]);
            lock (Lock)
            {
                errores++;
                if (errLineas < 200)
                {
                    errLineas++;
                    string cpu = a.Pinned ? a.Cpu.ToString() : "?";
                    Append("cpuverif_errores.txt",
                        "t=" + Math.Round(clock.Elapsed.TotalSeconds, 1).ToString(System.Globalization.CultureInfo.InvariantCulture) + "s"
                        + " | hilo " + a.Index + " | procesador logico " + cpu
                        + " | " + Kern.Names[k] + " | iteracion " + iter
                        + " | esperado " + Hex(refs[k], 12) + " | obtenido " + Hex(got, 12)
                        + " | repetido " + (igual ? "coincide con la referencia (error transitorio)" : "sigue distinto (error persistente)")
                        + (injected ? " | INYECTADO A PROPOSITO" : ""));
                }
            }
        }

        private static void WorkerLoop(object o)
        {
            ThreadArg a = (ThreadArg)o;
            try
            {
                Pin(a);
                Work w = new Work();
                int k = a.Index % Kern.Count;
                long n = 0;
                while (!stop)
                {
                    bool inj = false;
                    if (a.InjectOnce && clock.Elapsed.TotalSeconds > 3.0) { inj = true; a.InjectOnce = false; }
                    byte[] r = Kern.Run(k, w, inj);
                    n++;
                    Interlocked.Increment(ref a.Iter[k]);
                    if (!Eq(r, refs[k])) ReportError(a, k, n, r, w, inj);
                    k = (k + 1) % Kern.Count;
                }
            }
            catch (Exception ex)
            {
                lock (Lock) { if (internoMsg.Length == 0) internoMsg = "hilo " + a.Index + ": " + ex.GetType().Name + " " + ex.Message; }
            }
        }

        public static int Execute(string[] args)
        {
            int seg = 30, hilos = Environment.ProcessorCount;
            bool afin = true, inyectar = false, soloAuto = false;
            for (int i = 0; i < args.Length; i++)
            {
                string s = args[i];
                if (s == "--seg" && i + 1 < args.Length) { if (!int.TryParse(args[++i], out seg)) return 91; }
                else if (s == "--hilos" && i + 1 < args.Length) { if (!int.TryParse(args[++i], out hilos)) return 91; }
                else if (s == "--dir" && i + 1 < args.Length) { dir = args[++i]; }
                else if (s == "--sinafinidad") afin = false;
                else if (s == "--inyectar") inyectar = true;
                else if (s == "--soloautotest") soloAuto = true;
                else return 91;
            }
            if (seg < 1 || hilos < 1 || hilos > 256) return 91;
            try { Directory.CreateDirectory(dir); } catch (Exception) { }
            try { File.Delete(Path.Combine(dir, "cpuverif_errores.txt")); } catch (Exception) { }

            stop = false; errores = 0; errLineas = 0; internoMsg = "";
            clock.Reset(); clock.Start();
            WriteState("autotest", "pendiente", hilos, 0, null, "");
            string det;
            int at = AutoTest(refs, out det);
            if (at != 0)
            {
                WriteState("fin", (at == 3) ? "fallo" : "referencia_inestable", hilos, 0, null, "detalle=" + det + "\r\nfin=1\r\ncodigo=" + at + "\r\n");
                return at;
            }
            if (soloAuto)
            {
                WriteState("fin", "ok", hilos, 0, null, "fin=1\r\ncodigo=0\r\n");
                return 0;
            }

            ThreadArg[] targs = new ThreadArg[hilos];
            Thread[] ths = new Thread[hilos];
            for (int i = 0; i < hilos; i++)
            {
                targs[i] = new ThreadArg();
                targs[i].Index = i;
                targs[i].Cpu = afin ? i : -1;
                targs[i].InjectOnce = (inyectar && i == 0);
                ths[i] = new Thread(new ParameterizedThreadStart(WorkerLoop));
                ths[i].IsBackground = true;
                ths[i].Priority = ThreadPriority.BelowNormal;
            }
            clock.Reset(); clock.Start();
            for (int i = 0; i < hilos; i++) ths[i].Start(targs[i]);

            double ultimo = -10.0;
            while (clock.Elapsed.TotalSeconds < seg && internoMsg.Length == 0)
            {
                Thread.Sleep(250);
                double t = clock.Elapsed.TotalSeconds;
                if (t - ultimo >= 2.0)
                {
                    ultimo = t;
                    int pin = 0; for (int i = 0; i < hilos; i++) if (targs[i].Pinned) pin++;
                    WriteState("corriendo", "ok", hilos, pin, targs, "");
                }
            }
            stop = true;
            for (int i = 0; i < hilos; i++) ths[i].Join(30000);
            int pinned = 0; for (int i = 0; i < hilos; i++) if (targs[i].Pinned) pinned++;

            int code = 0;
            if (internoMsg.Length > 0) code = 90;
            else if (errores > 0) code = 2;
            WriteState("fin", "ok", hilos, pinned, targs, "fin=1\r\ncodigo=" + code + "\r\n");
            return code;
        }

        public static int Main(string[] args)
        {
            AppDomain.CurrentDomain.UnhandledException += delegate(object s, UnhandledExceptionEventArgs e)
            {
                // Una excepcion administrada sin capturar saldria con 0xE0434352 (parece NTSTATUS): se evita para no confundirla con hardware.
                try { Append("cpuverif_estado_interno.txt", "excepcion no controlada: " + e.ExceptionObject); } catch (Exception) { }
                Environment.Exit(90);
            };
            try { return Execute(args); }
            catch (Exception ex)
            {
                internoMsg = ex.GetType().Name + " " + ex.Message;
                try { WriteState("fin", "desconocido", 0, 0, null, "fin=1\r\ncodigo=90\r\n"); } catch (Exception) { }
                return 90;
            }
        }
    }
}
'@

function ConvertTo-NtCodigo {
    # Codigo de salida con signo (int32) a sin signo: -1073741819 pasa a 3221225477 (0xC0000005).
    param($Code)
    if ($null -eq $Code) { return $null }
    try { return [BitConverter]::ToUInt32([BitConverter]::GetBytes([int32]$Code), 0) } catch { return $null }
}

function Get-ClasifProceso {
    # Como murio un proceso:
    #   HARDWARE   = NTSTATUS >= 0xC0000000 (salvo 0xC000013A, Ctrl+C) DESPUES de haber trabajado -> FAIL
    #   NO_ARRANCO = NTSTATUS pero sin haber trabajado (falta una DLL, no inicio, etc.)            -> NA
    #   OTRA       = cualquier otro motivo (cerrado a mano, codigo comun, sin codigo)              -> NA
    param([string]$Nombre, $Codigo, [bool]$Trabajo)
    $u = ConvertTo-NtCodigo $Codigo
    $hex = ''
    if ($null -ne $u) { $hex = '0x{0:X8}' -f $u }
    $nt = ($null -ne $u -and $u -ge 3221225472 -and $u -ne 3221225786)
    if ($nt -and $Trabajo) {
        return New-Object psobject -Property @{ Estado = 'FAIL'; Clase = 'HARDWARE'; Codigo = $hex; Detalle = ('{0} murió con el error de Windows {1} después de haber trabajado: falla de hardware.' -f $Nombre, $hex) }
    }
    if ($nt) {
        return New-Object psobject -Property @{ Estado = 'NA'; Clase = 'NO_ARRANCO'; Codigo = $hex; Detalle = ('{0} no llegó a trabajar (error de Windows {1} al iniciar): no se puede atribuir a la CPU.' -f $Nombre, $hex) }
    }
    $d = ('{0} se cerró por otra razón' -f $Nombre)
    if ($hex) { $d += (' (código {0})' -f $hex) }
    return New-Object psobject -Property @{ Estado = 'NA'; Clase = 'OTRA'; Codigo = $hex; Detalle = ($d + ': no se puede atribuir a la CPU.') }
}

function Initialize-CpuVerif {
    # Compila el verificador una sola vez (en %TEMP%, con el hash del codigo en el nombre) y devuelve la ruta.
    param([string]$Dir)
    $r = New-Object psobject -Property @{ Ok = $false; Exe = ''; Nota = '' }
    try {
        $sha = [System.Security.Cryptography.SHA256]::Create()
        $hash = [BitConverter]::ToString($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($script:CpuVerifFuente))).Replace('-', '').Substring(0, 8)
        $base = Join-Path ([System.IO.Path]::GetTempPath()) 'DinTech-Check'
        New-Item -ItemType Directory -Path $base -Force | Out-Null
        $exe = Join-Path $base ('cpuverif_' + $hash + '.exe')
        if (Test-Path -LiteralPath $exe) { $r.Ok = $true; $r.Exe = $exe; return $r }
        if ($Dir) {
            New-Item -ItemType Directory -Path $Dir -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $Dir 'cpuverif.cs'), $script:CpuVerifFuente, (New-Object System.Text.UTF8Encoding($false)))
        }
        Add-Type -TypeDefinition $script:CpuVerifFuente -Language CSharp -OutputType ConsoleApplication -OutputAssembly $exe -ReferencedAssemblies @('System.Numerics.dll') -ErrorAction Stop
        if (Test-Path -LiteralPath $exe) { $r.Ok = $true; $r.Exe = $exe } else { $r.Nota = 'La compilación terminó pero no dejó el ejecutable (¿lo borró el antivirus?).' }
    } catch {
        $m = [string]$_.Exception.Message
        if ($m.Length -gt 300) { $m = $m.Substring(0, 300) + '...' }
        $r.Nota = ('No se pudo compilar el verificador de CPU: {0}' -f $m)
        try { if ($Dir) { Set-Content -Path (Join-Path $Dir 'cpuverif_compilacion.txt') -Value ([string]$_) -Encoding UTF8 } } catch { }
    }
    return $r
}

function Read-CpuVerifEstado {
    param([string]$Dir)
    $o = @{ Existe = $false }
    $f = Join-Path $Dir 'cpuverif_estado.txt'
    if (-not (Test-Path -LiteralPath $f)) { return $o }
    try {
        foreach ($l in @(Get-Content -LiteralPath $f -ErrorAction Stop)) {
            $i = $l.IndexOf('=')
            if ($i -gt 0) { $o[$l.Substring(0, $i)] = $l.Substring($i + 1).Trim() }
        }
        $o.Existe = $true
    } catch { }
    return $o
}

function Get-ResultadoVerificadorCpu {
    # Evalua una pasada del verificador. Devuelve @{ Estado; Detalle; Extra; ErrorReal }. $W (Watch-Fase) es opcional.
    param($W, $Est, $Codigo, [string]$Dir, [int]$Seg)
    $o = @{ Estado = 'OK'; Detalle = ''; Extra = @(); ErrorReal = $false }
    if ($W -and $W.PorTemperatura) { $o.Estado = 'FAIL'; $o.Detalle = $W.Motivo; return $o }
    $iter = 0L
    $segs = 0.0
    $errs = 0
    if ($Est.Existe) {
        try { $iter = [int64]$Est['iter_total'] } catch { $iter = 0L }
        try { $segs = [double]::Parse([string]$Est['segundos'], [System.Globalization.CultureInfo]::InvariantCulture) } catch { $segs = 0.0 }
        try { $errs = [int]$Est['errores'] } catch { $errs = 0 }
    }
    $u = ConvertTo-NtCodigo $Codigo
    $trabajo = ($iter -gt 0)
    if (-not $Est.Existe -and $W -and $W.CerroSolo -and @($W.CerroSolo).Count -gt 0) { $trabajo = ([double]@($W.CerroSolo)[0].Seg -ge 10) }

    if ($Codigo -eq 2 -or ($errs -gt 0 -and $Codigo -ne 90)) {
        $o.Estado = 'FAIL'; $o.ErrorReal = $true
        $o.Detalle = ('El verificador detectó {0} error(es) de cálculo: la CPU dio un resultado distinto al de referencia (la CPU, su alimentación o su temperatura son inestables).' -f $errs)
        $f = Join-Path $Dir 'cpuverif_errores.txt'
        if (Test-Path -LiteralPath $f) { $o.Extra = @(Get-Content -LiteralPath $f -TotalCount 8 -ErrorAction SilentlyContinue) }
        return $o
    }
    if ($Codigo -eq 3) {
        $o.Estado = 'NA'
        $o.Detalle = 'El verificador no pasó su autocomprobación (no detectó el error que se le inyecta a propósito, o falló la prueba de SHA-256): la CPU no quedó probada con este método.'
        if ($Est.Existe -and $Est['detalle']) { $o.Extra = @([string]$Est['detalle']) }
        return $o
    }
    if ($Codigo -eq 4) {
        $o.Estado = 'REVISAR'
        $o.Detalle = 'El cálculo de referencia dio resultados distintos al repetirlo antes de empezar: puede ser una falla de la CPU o un problema de la herramienta. Repetir la prueba.'
        if ($Est.Existe -and $Est['detalle']) { $o.Extra = @([string]$Est['detalle']) }
        return $o
    }
    if ($Codigo -eq 90 -or $Codigo -eq 91) {
        $o.Estado = 'NA'
        $o.Detalle = ('El verificador tuvo un error interno o de argumentos (código {0}): no se puede atribuir a la CPU.' -f $Codigo)
        if ($Est.Existe -and $Est['interno']) { $o.Extra = @([string]$Est['interno']) }
        return $o
    }
    if ($null -ne $Codigo -and $Codigo -ne 0) {
        $cl = Get-ClasifProceso -Nombre 'El verificador de CPU' -Codigo $Codigo -Trabajo $trabajo
        $o.Estado = $cl.Estado
        $o.Detalle = $cl.Detalle
        if ($cl.Estado -eq 'FAIL') { $o.ErrorReal = $true }
        return $o
    }
    if ($null -eq $Codigo) {
        $cl = Get-ClasifProceso -Nombre 'El verificador de CPU' -Codigo $null -Trabajo $trabajo
        $o.Estado = 'NA'; $o.Detalle = $cl.Detalle
        return $o
    }
    # Codigo 0: termino bien. Un OK sin evidencia no es OK.
    if ($iter -le 0 -or ($Seg -gt 0 -and $segs -lt ($Seg * 0.8))) {
        $o.Estado = 'INFO'
        $o.Detalle = 'El verificador terminó sin errores pero SIN VERIFICAR: no completó cálculos suficientes en el tiempo previsto.'
        return $o
    }
    $o.Detalle = ('{0} s sin discrepancias: {1} cálculos verificados (SHA-256 {2}, compresión {3}, enteros grandes {4}, coma flotante {5}) en {6} hilos ({7} fijados a un procesador). Autocomprobación OK.' -f ([math]::Round($segs, 0)), $iter, $Est['iter_sha'], $Est['iter_compresion'], $Est['iter_enteros'], $Est['iter_flotante'], $Est['hilos'], ([string]$Est['afinidad']).Split('/')[0])
    return $o
}

function Get-SegVerificador {
    param([int]$Min)
    $esc = 1.0
    try { if ($script:Ctx.Escala) { $esc = [double]$script:Ctx.Escala } } catch { }
    $dur = [int]($Min * 60 * $esc)
    $s = [int][math]::Round($dur / 2)
    if ($s -gt 120) { $s = 120 }
    if ($s -lt 15) { $s = 15 }
    return $s
}

function Invoke-PasadaVerificador {
    param([string]$Exe, [string]$Dir, [int]$Seg, [bool]$Inyectar = $false)
    $argu = ('--seg {0} --dir "{1}"' -f $Seg, $Dir)
    if ($Inyectar) { $argu += ' --inyectar' }
    try { foreach ($f in @('cpuverif_estado.txt', 'cpuverif_errores.txt')) { Remove-Item -LiteralPath (Join-Path $Dir $f) -Force -ErrorAction SilentlyContinue } } catch { }
    $p = $null
    try {
        $p = Start-Process -FilePath $Exe -ArgumentList $argu -WorkingDirectory $Dir -PassThru -WindowStyle Hidden
        try { [void]$p.Handle } catch { }
    } catch { return $null }
    $w = $null
    try {
        $w = Watch-Fase -Fase 'CPUV' -DuracionSeg $Seg -Procesos @(@{ Nombre = 'Verificador de CPU'; Proc = $p; Persistente = $false; SalidaPropia = $true }) -UsaCpu $true -UsaGpu $false -Capturas $false
        try { [void]$p.WaitForExit(15000) } catch { }
    } finally { Stop-Proc $p }
    $cod = $null
    try { if ($p.HasExited) { $cod = $p.ExitCode } } catch { $cod = $null }
    Start-Sleep -Milliseconds 300
    return (New-Object psobject -Property @{ W = $w; Est = (Read-CpuVerifEstado $Dir); Codigo = $cod })
}

function Invoke-VerificadorCpu {
    # Complemento de Prime95: se llama cuando Prime95 no deja verificaciones. Devuelve una lista de chequeos.
    param([string]$S, [int]$Seg, [string]$Motivo = '', [bool]$Inyectar = $false)
    $Nombre = 'Verificador de CPU propio (complemento de Prime95)'
    $dir = Join-Path $script:Ctx.Estres.DirEstres 'cpu_verificador'
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $ini = Initialize-CpuVerif -Dir $dir
    if (-not $ini.Ok) { return @(New-Check $S 'cpuv.herr' $Nombre 'NA' $ini.Nota) }
    Write-Host ''
    Write-Host ('=== VERIFICADOR DE CPU PROPIO: {0} s (complemento de Prime95{1}) ===' -f $Seg, $Motivo) -ForegroundColor Cyan
    Set-EstadoEstres 'CPU'
    $desde = Get-Date
    $r1 = Invoke-PasadaVerificador -Exe $ini.Exe -Dir $dir -Seg $Seg -Inyectar $Inyectar
    if (-not $r1) { return @(New-Check $S 'cpuv.inicio' $Nombre 'NA' 'No se pudo iniciar el verificador de CPU: la CPU no se probó con este método.') }
    $ev = Get-ResultadoVerificadorCpu -W $r1.W -Est $r1.Est -Codigo $r1.Codigo -Dir $dir -Seg $Seg
    $c = @()
    if ($ev.ErrorReal -and $ev.Estado -eq 'FAIL' -and -not ($r1.W -and $r1.W.PorTemperatura)) {
        # Confirmacion automatica: FAIL solo si el error se repite en una segunda pasada.
        $seg2 = [math]::Min(60, $Seg)
        Write-Host ('      Se detectó un error: se repite la prueba {0} s para confirmarlo.' -f $seg2) -ForegroundColor Yellow
        $r2 = Invoke-PasadaVerificador -Exe $ini.Exe -Dir $dir -Seg $seg2 -Inyectar $Inyectar
        if ($r2) {
            $ev2 = Get-ResultadoVerificadorCpu -W $r2.W -Est $r2.Est -Codigo $r2.Codigo -Dir $dir -Seg $seg2
            if ($ev2.Estado -eq 'FAIL') {
                $ev.Detalle += ' Confirmado: el error se repitió en una segunda pasada.'
                $ev.Extra = @($ev.Extra) + @($ev2.Extra)
            } else {
                $ev.Estado = 'REVISAR'
                $ev.Detalle += ' En la segunda pasada no se repitió: posible error intermitente o falso positivo; repetir en modo Extendido antes de dar la falla.'
            }
        }
    }
    $c += New-Check $S 'cpuv.resultado' $Nombre $ev.Estado $ev.Detalle @($ev.Extra)
    # (sin chequeo de carga: el conteo de cálculos y los hilos fijados ya prueban que trabajó; el promedio de Windows incluía el arranque y el final)
    return $c
}
