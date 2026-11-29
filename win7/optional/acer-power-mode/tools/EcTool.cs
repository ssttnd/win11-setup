// EcTool: чтение/запись EC (ACPI Embedded Controller, порты 0x62/0x66) через PawnIO + модуль LpcACPIEC.
// usage: EcTool dump <out.txt> [count] [intervalMs]
//        EcTool read <addr>
//        EcTool write <addr> <value>
using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

static class Pawn
{
    [DllImport("PawnIOLib.dll")] public static extern int pawnio_open(out IntPtr h);
    [DllImport("PawnIOLib.dll")] public static extern int pawnio_load(IntPtr h, byte[] blob, UIntPtr size);
    [DllImport("PawnIOLib.dll")] public static extern int pawnio_execute(IntPtr h, [MarshalAs(UnmanagedType.LPStr)] string name, ulong[] inp, UIntPtr inSize, ulong[] outp, UIntPtr outSize, out UIntPtr ret);
    [DllImport("PawnIOLib.dll")] public static extern int pawnio_close(IntPtr h);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] public static extern bool SetDllDirectory(string p);
}

static class Ec
{
    static IntPtr h;
    static Mutex mx;
    public static void Open(string module)
    {
        foreach (var d in new[] { @"C:\Program Files\PawnIO", @"C:\Program Files (x86)\PawnIO", AppDomain.CurrentDomain.BaseDirectory })
            if (File.Exists(Path.Combine(d, "PawnIOLib.dll"))) { Pawn.SetDllDirectory(d); break; }
        Check(Pawn.pawnio_open(out h), "open");
        var blob = File.ReadAllBytes(module);
        Check(Pawn.pawnio_load(h, blob, (UIntPtr)blob.Length), "load");
        bool created; mx = new Mutex(false, @"Global\Access_EC", out created);
    }
    static void Check(int hr, string what) { if (hr < 0) throw new Exception(what + " failed 0x" + hr.ToString("X8")); }
    static byte In(ushort port)
    {
        var o = new ulong[1]; UIntPtr r;
        Check(Pawn.pawnio_execute(h, "ioctl_pio_read", new ulong[] { port }, (UIntPtr)1, o, (UIntPtr)1, out r), "pio_read");
        return (byte)o[0];
    }
    static void Out(ushort port, byte v)
    {
        UIntPtr r;
        Check(Pawn.pawnio_execute(h, "ioctl_pio_write", new ulong[] { port, v }, (UIntPtr)2, new ulong[1], (UIntPtr)0, out r), "pio_write");
    }
    static void WaitIbfClear() { for (int i = 0; i < 10000; i++) { if ((In(0x66) & 2) == 0) return; Thread.SpinWait(200); } throw new Exception("EC IBF timeout"); }
    static void WaitObfSet() { for (int i = 0; i < 10000; i++) { if ((In(0x66) & 1) != 0) return; Thread.SpinWait(200); } throw new Exception("EC OBF timeout"); }
    public static byte Read(byte addr)
    {
        for (int t = 0; ; t++)
        {
            try { return ReadOnce(addr); }
            catch (Exception) { if (t >= 9) throw; Thread.Sleep(15); }
        }
    }
    static byte ReadOnce(byte addr)
    {
        mx.WaitOne(2000);
        try
        {
            while ((In(0x66) & 1) != 0) In(0x62); // сбросить «висящий» байт
            WaitIbfClear(); Out(0x66, 0x80); WaitIbfClear(); Out(0x62, addr); WaitObfSet(); return In(0x62);
        }
        finally { mx.ReleaseMutex(); }
    }
    public static void Write(byte addr, byte val)
    {
        mx.WaitOne(2000);
        try { WaitIbfClear(); Out(0x66, 0x81); WaitIbfClear(); Out(0x62, addr); WaitIbfClear(); Out(0x62, val); WaitIbfClear(); }
        finally { mx.ReleaseMutex(); }
    }
    public static void Close() { if (h != IntPtr.Zero) Pawn.pawnio_close(h); }
}

static class Program
{
    static int Num(string s) { return s.StartsWith("0x", StringComparison.OrdinalIgnoreCase) ? Convert.ToInt32(s.Substring(2), 16) : int.Parse(s); }
    static int Main(string[] a)
    {
        string module = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "LpcACPIEC.bin");
        try
        {
            Ec.Open(module);
            if (a[0] == "dump")
            {
                int count = a.Length > 2 ? int.Parse(a[2]) : 1, interval = a.Length > 3 ? int.Parse(a[3]) : 1000;
                var sb = new StringBuilder();
                for (int n = 0; n < count; n++)
                {
                    sb.AppendLine("# dump " + n + " " + DateTime.Now.ToString("HH:mm:ss.fff"));
                    for (int row = 0; row < 256; row += 16)
                    {
                        sb.AppendFormat("{0:X2}:", row);
                        for (int c = 0; c < 16; c++) sb.AppendFormat(" {0:X2}", Ec.Read((byte)(row + c)));
                        sb.AppendLine();
                    }
                    if (n + 1 < count) Thread.Sleep(interval);
                }
                File.WriteAllText(a[1], sb.ToString());
            }
            else if (a[0] == "scan")
            {
                var sb = new StringBuilder();
                Action<string> L = s => { sb.AppendLine(DateTime.Now.ToString("HH:mm:ss.fff") + " " + s); File.WriteAllText(a[1], sb.ToString()); };
                byte orig = Ec.Read(0x54);
                L("orig FANT=" + orig + " level=" + Ec.Read(0x55) + " temp=" + Ec.Read(0x58));
                for (int f = 0; f < 16; f++)
                {
                    Ec.Write(0x54, (byte)f);
                    var seen = new System.Collections.Generic.SortedSet<int>();
                    for (int i = 0; i < 16; i++) { Thread.Sleep(500); seen.Add(Ec.Read(0x55)); }
                    int rpm = Ec.Read(0x5C) * 256 + Ec.Read(0x5D);
                    L(string.Format("FANT={0,2} readback={1} levels={2} rpm={3} temp={4}", f, Ec.Read(0x54), string.Join(",", seen), rpm, Ec.Read(0x58)));
                }
                Ec.Write(0x54, orig);
                L("cadence test (level forced to 0, 8 s)");
                Ec.Write(0x55, 0); var sw = System.Diagnostics.Stopwatch.StartNew(); int prev = -1;
                while (sw.ElapsedMilliseconds < 8000)
                {
                    int v = Ec.Read(0x55);
                    if (v != prev) { L(string.Format("{0,6} ms level={1}", sw.ElapsedMilliseconds, v)); prev = v; }
                    if (v != 0) Ec.Write(0x55, 0);
                    Thread.Sleep(20);
                }
                L("done, FANT restored to " + Ec.Read(0x54));
            }
            else if (a[0] == "hunt")
            {
                // A: 20 с как есть; B: 20 с держим 0x55=0 — пишем полные дампы каждые ~0.5 с
                // C: держим 0x55=0 и пробуем обнулять каждый кандидат по 6 с, смотрим обороты
                var sb = new StringBuilder();
                Action<string> L = s => { sb.AppendLine(s); File.WriteAllText(a[1], sb.ToString()); };
                Func<string> Dump = () => { var d = new StringBuilder(); for (int i = 0; i < 256; i++) d.AppendFormat("{0:X2}", Ec.Read((byte)i)); return d.ToString(); };
                Func<int> Rpm = () => Ec.Read(0x5C) * 256 + Ec.Read(0x5D);
                var sw = System.Diagnostics.Stopwatch.StartNew();
                L("# phase A natural");
                while (sw.ElapsedMilliseconds < 20000) { L("A " + sw.ElapsedMilliseconds + " " + Dump()); Thread.Sleep(300); }
                L("# phase B hold 0x55=0");
                sw.Restart(); long next = 0;
                while (sw.ElapsedMilliseconds < 20000)
                {
                    if (Ec.Read(0x55) != 0) Ec.Write(0x55, 0);
                    if (sw.ElapsedMilliseconds >= next) { L("B " + sw.ElapsedMilliseconds + " " + Dump()); next = sw.ElapsedMilliseconds + 500; }
                    Thread.Sleep(1);
                }
                int[] cands = a.Length > 2 ? Array.ConvertAll(a[2].Split(','), Num) : new int[0];
                foreach (int c in cands)
                {
                    byte orig = Ec.Read((byte)c);
                    L(string.Format("# phase C zero 0x{0:X2} (orig {1:X2})", c, orig));
                    sw.Restart(); next = 0;
                    while (sw.ElapsedMilliseconds < 6000)
                    {
                        if (Ec.Read(0x55) != 0) Ec.Write(0x55, 0);
                        if (Ec.Read((byte)c) != 0) Ec.Write((byte)c, 0);
                        if (sw.ElapsedMilliseconds >= next) { L(string.Format("C{0:X2} {1} rpm={2} lvl={3} val={4:X2}", c, sw.ElapsedMilliseconds, Rpm(), Ec.Read(0x55), Ec.Read((byte)c))); next = sw.ElapsedMilliseconds + 500; }
                        Thread.Sleep(1);
                    }
                    Ec.Write((byte)c, orig);
                }
                // D: прошивка сама останавливает вентилятор ниже ~40 °C. Проверяем, берёт ли она температуру
                // из регистров 0x58/0x59 (их может заполнять BIOS/ACPI): держим там 35 °C и смотрим обороты.
                L("# phase D fake temp 35 in 0x58/0x59 (15 s)");
                sw.Restart(); next = 0;
                while (sw.ElapsedMilliseconds < 15000)
                {
                    if (Ec.Read(0x58) != 35) Ec.Write(0x58, 35);
                    if (Ec.Read(0x59) > 35) Ec.Write(0x59, 35);
                    if (sw.ElapsedMilliseconds >= next) { L(string.Format("D {0} rpm={1} lvl={2} 58={3} 59={4}", sw.ElapsedMilliseconds, Rpm(), Ec.Read(0x55), Ec.Read(0x58), Ec.Read(0x59))); next = sw.ElapsedMilliseconds + 500; }
                    Thread.Sleep(1);
                }
                L("# done");
            }
            else if (a[0] == "read") Console.WriteLine("0x{0:X2}", Ec.Read((byte)Num(a[1])));
            else if (a[0] == "write") { Ec.Write((byte)Num(a[1]), (byte)Num(a[2])); }
            Ec.Close();
            return 0;
        }
        catch (Exception ex)
        {
            try { File.AppendAllText(Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "ectool-error.txt"), DateTime.Now.ToString("s") + " " + ex + Environment.NewLine); } catch { }
            Console.Error.WriteLine(ex.Message);
            return 1;
        }
    }
}
