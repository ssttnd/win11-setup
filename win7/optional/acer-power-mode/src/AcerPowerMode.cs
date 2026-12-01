// AcerPowerMode: замена Acer Sense (только режимы питания) для Acer Swift X 14.
// Fn+F циклически меняет режим, показывает OSD; режим не зависит от питания от сети/батареи.
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Management;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows.Forms;
using Microsoft.Win32;

static class Acer
{
    // APGeAction (GUID 61EF69EA-...), функция 0x07 = System Control Mode
    public const int Balanced = 0, Silent = 2, Performance = 3;
    public static readonly int[] Cycle = { Silent, Balanced, Performance };

    static ManagementObject Inst()
    {
        var s = new ManagementObjectSearcher(new ManagementScope(@"root\wmi"), new ObjectQuery("SELECT * FROM APGeAction"));
        foreach (ManagementObject o in s.Get()) return o;
        throw new Exception("APGeAction not found");
    }
    public static int Get()
    {
        var o = Inst();
        var p = o.GetMethodParameters("GetFunction"); p["uiInput"] = (uint)0x07;
        var r = o.InvokeMethod("GetFunction", p, null);
        ulong v = Convert.ToUInt64(r["uiOutput"]);
        return (int)((v >> 8) & 0xFF);
    }
    public static uint Set(int mode)
    {
        var o = Inst();
        var p = o.GetMethodParameters("SetFunction"); p["uiInput"] = (ulong)(0x07UL | ((ulong)mode << 16));
        var r = o.InvokeMethod("SetFunction", p, null);
        return Convert.ToUInt32(r["uiOutput"]);
    }
    public static string Name(int m)
    {
        switch (m) { case Silent: return "Silent"; case Balanced: return "Balanced"; case Performance: return "Performance"; }
        return "Unknown (" + m + ")";
    }
    public static int Level(int m) { return m == Silent ? 1 : m == Balanced ? 2 : m == Performance ? 3 : 0; }

    [DllImport("powrprof.dll")] static extern uint PowerSetActiveOverlayScheme(ref Guid g);
    public static void WindowsOverlay(int m)
    {
        try
        {
            Guid g = m == Silent ? new Guid("961CC777-2547-4F9D-8174-7D86181B8A7A")
                   : m == Performance ? new Guid("DED574B5-45A0-4F42-8737-46345C09C238")
                   : Guid.Empty;
            PowerSetActiveOverlayScheme(ref g);
        }
        catch { }
        // Лимиты процессора Windows (одинаково от сети и от батареи):
        // Silent = без Turbo Boost + приоритет энергоэффективности -> меньше нагрев и шум
        string boost = m == Silent ? "0" : "2";
        string epp = m == Silent ? "100" : m == Performance ? "0" : "33";
        string max = m == Silent ? "30" : "100";
        foreach (var mode in new[] { "/setacvalueindex", "/setdcvalueindex" })
        {
            PowerCfg(mode + " SCHEME_CURRENT SUB_PROCESSOR PERFBOOSTMODE " + boost);
            PowerCfg(mode + " SCHEME_CURRENT SUB_PROCESSOR PERFEPP " + epp);
            PowerCfg(mode + " SCHEME_CURRENT SUB_PROCESSOR PERFEPP1 " + epp);
            PowerCfg(mode + " SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMAX " + max);
            PowerCfg(mode + " SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMAX1 " + max);
        }
        PowerCfg("/setactive SCHEME_CURRENT");
    }
    static void PowerCfg(string a)
    {
        try
        {
            var psi = new System.Diagnostics.ProcessStartInfo("powercfg.exe", a) { CreateNoWindow = true, UseShellExecute = false };
            using (var p = System.Diagnostics.Process.Start(psi)) p.WaitForExit(5000);
        }
        catch { }
    }
    public static string Probe()
    {
        var sb = new System.Text.StringBuilder();
        foreach (var cls in new[] { "APGeAction", "AcerGenericMethod" })
        {
            ManagementObject o = null;
            foreach (ManagementObject x in new ManagementObjectSearcher(new ManagementScope(@"root\wmi"), new ObjectQuery("SELECT * FROM " + cls)).Get()) { o = x; break; }
            if (o == null) { sb.AppendLine(cls + " missing"); continue; }
            for (uint i = 0; i <= 0x30; i++)
            {
                try
                {
                    var p = o.GetMethodParameters("GetFunction"); p["uiInput"] = i;
                    var r = o.InvokeMethod("GetFunction", p, null);
                    sb.AppendLine(string.Format("{0}.Get[0x{1:X2}] = 0x{2:X16}", cls, i, Convert.ToUInt64(r["uiOutput"])));
                }
                catch (Exception ex) { sb.AppendLine(string.Format("{0}.Get[0x{1:X2}] ERR {2}", cls, i, ex.Message)); }
            }
        }
        return sb.ToString();
    }
}

class Osd : Form
{
    string title = "", text = ""; int level; float k = 1f;
    const float Pad = 16f, BarsW = 35f, Gap = 12f;
    System.Windows.Forms.Timer hide = new System.Windows.Forms.Timer();
    System.Windows.Forms.Timer fade = new System.Windows.Forms.Timer();

    public Osd()
    {
        FormBorderStyle = FormBorderStyle.None; ShowInTaskbar = false; TopMost = true;
        StartPosition = FormStartPosition.Manual; using (var gg = CreateGraphics()) k = gg.DpiX / 96f; BackColor = Color.White;
        // Ширина под самую длинную подпись + небольшие поля, чтобы плашка не «прыгала»
        float maxText = 0;
        using (var gm = CreateGraphics())
        using (var f2 = new Font("Segoe UI", 20f, GraphicsUnit.Pixel))
            foreach (int m in Acer.Cycle) maxText = Math.Max(maxText, gm.MeasureString(Acer.Name(m), f2, 1000, StringFormat.GenericTypographic).Width);
        int wLogical = (int)Math.Ceiling(Pad + BarsW + Gap + maxText + Pad);
        Size = new Size((int)(wLogical * k), (int)(76 * k));
        Font = new Font("Segoe UI", 9f);
        hide.Interval = 1600; hide.Tick += (s, e) => { hide.Stop(); fade.Start(); };
        fade.Interval = 30; fade.Tick += (s, e) => { alpha -= 20; if (alpha <= 10) { fade.Stop(); Hide(); } else Render(); };
    }
    int alpha = 250;

    // Окно с попиксельной прозрачностью: сглаженные углы без «лесенки»
    [StructLayout(LayoutKind.Sequential)] struct PT { public int x, y; public PT(int a, int b) { x = a; y = b; } }
    [StructLayout(LayoutKind.Sequential)] struct SZ { public int cx, cy; public SZ(int a, int b) { cx = a; cy = b; } }
    [StructLayout(LayoutKind.Sequential, Pack = 1)] struct BLEND { public byte Op, Flags, Alpha, Format; }
    [DllImport("user32.dll")] static extern bool UpdateLayeredWindow(IntPtr hwnd, IntPtr hdcDst, ref PT pptDst, ref SZ psize, IntPtr hdcSrc, ref PT pptSrc, int crKey, ref BLEND pblend, int dwFlags);
    [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr h);
    [DllImport("user32.dll")] static extern int ReleaseDC(IntPtr h, IntPtr dc);
    [DllImport("gdi32.dll")] static extern IntPtr CreateCompatibleDC(IntPtr dc);
    [DllImport("gdi32.dll")] static extern bool DeleteDC(IntPtr dc);
    [DllImport("gdi32.dll")] static extern IntPtr SelectObject(IntPtr dc, IntPtr o);
    [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr o);

    void Render()
    {
        using (var bmp = new Bitmap(Width, Height, System.Drawing.Imaging.PixelFormat.Format32bppArgb))
        {
            using (var g = Graphics.FromImage(bmp)) { g.Clear(Color.Transparent); Draw(g); }
            IntPtr screen = GetDC(IntPtr.Zero), mem = CreateCompatibleDC(screen);
            IntPtr hb = bmp.GetHbitmap(Color.FromArgb(0)), old = SelectObject(mem, hb);
            var sz = new SZ(Width, Height); var src = new PT(0, 0); var dst = new PT(Left, Top);
            var bl = new BLEND { Op = 0, Flags = 0, Alpha = (byte)Math.Max(0, Math.Min(255, alpha)), Format = 1 };
            UpdateLayeredWindow(Handle, screen, ref dst, ref sz, mem, ref src, 0, ref bl, 2);
            SelectObject(mem, old); DeleteObject(hb); DeleteDC(mem); ReleaseDC(IntPtr.Zero, screen);
        }
    }
    protected override bool ShowWithoutActivation { get { return true; } }
    protected override CreateParams CreateParams
    {
        get { var cp = base.CreateParams; cp.ExStyle |= 0x08000000 /*NOACTIVATE*/ | 0x80 /*TOOLWINDOW*/ | 0x20 /*TRANSPARENT*/ | 0x8 /*TOPMOST*/ | 0x80000 /*LAYERED*/; return cp; }
    }
    public void ShowMode(int mode)
    {
        title = "Power mode"; text = Acer.Name(mode); level = Acer.Level(mode);
        var wa = Screen.PrimaryScreen.WorkingArea;
        Location = new Point(wa.Left + (wa.Width - Width) / 2, wa.Top + (int)(60 * k));
        fade.Stop(); hide.Stop(); alpha = 250;
        Render();
        if (!Visible) Show();
        hide.Start();
    }
    static GraphicsPath Round(Rectangle r, int rad)
    {
        var p = new GraphicsPath(); int d = rad * 2;
        p.AddArc(r.X, r.Y, d, d, 180, 90); p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
        p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90); p.AddArc(r.X, r.Bottom - d, d, d, 90, 90); p.CloseFigure(); return p;
    }
    void Draw(Graphics g)
    {
        g.SmoothingMode = SmoothingMode.AntiAlias; g.TextRenderingHint = System.Drawing.Text.TextRenderingHint.AntiAliasGridFit;
        g.ScaleTransform(k, k); int W = (int)(Width / k), H = (int)(Height / k);
        var r = new Rectangle(0, 0, W - 1, H - 1);
        using (var path = Round(r, 7))
        {
            // Win7-стиль: светлое «стекло» с голубым отливом
            using (var b = new LinearGradientBrush(r, Color.FromArgb(252, 253, 255), Color.FromArgb(221, 233, 248), 90f)) g.FillPath(b, path);
            var top = new Rectangle(1, 1, W - 3, H / 2);
            using (var tp = Round(top, 6)) using (var b2 = new LinearGradientBrush(top, Color.FromArgb(120, 255, 255, 255), Color.FromArgb(0, 255, 255, 255), 90f)) g.FillPath(b2, tp);
            using (var pen = new Pen(Color.FromArgb(118, 140, 170))) g.DrawPath(pen, path);
            using (var inner = Round(new Rectangle(1, 1, W - 3, H - 3), 6)) using (var pen2 = new Pen(Color.FromArgb(200, 255, 255, 255))) g.DrawPath(pen2, inner);
        }
        // Группа «столбики + текст» по центру по горизонтали
        float textW;
        using (var f1m = new Font("Segoe UI", 12f, GraphicsUnit.Pixel))
        using (var f2m = new Font("Segoe UI", 20f, GraphicsUnit.Pixel))
            textW = Math.Max(g.MeasureString(title, f1m, 1000, StringFormat.GenericTypographic).Width,
                             g.MeasureString(text, f2m, 1000, StringFormat.GenericTypographic).Width);
        float x0 = Pad, tx = x0 + BarsW + Gap; // выравнивание влево: картинка всегда на одном месте
        // Иконка-шкала из трёх столбиков (высота 30, по центру по вертикали)
        for (int i = 0; i < 3; i++)
        {
            int h = 12 + i * 9; var bar = new Rectangle((int)Math.Round(x0) + i * 13, H / 2 + 15 - h, 9, h);
            bool on = i < level;
            using (var b = new LinearGradientBrush(bar, on ? Color.FromArgb(110, 190, 90) : Color.FromArgb(225, 230, 238), on ? Color.FromArgb(40, 130, 40) : Color.FromArgb(190, 198, 210), 90f)) g.FillRectangle(b, bar);
            using (var pen = new Pen(on ? Color.FromArgb(30, 100, 30) : Color.FromArgb(160, 170, 185))) g.DrawRectangle(pen, bar);
        }
        using (var f1 = new Font("Segoe UI", 12f, GraphicsUnit.Pixel))
        using (var f2 = new Font("Segoe UI", 20f, GraphicsUnit.Pixel))
        using (var sf = (StringFormat)StringFormat.GenericTypographic.Clone())
        {
            // Видимая высота блока: от верха заглавных букв заголовка до базовой линии второй строки
            float cap1 = f1.Size * 0.70f, cap2 = f2.Size * 0.70f, gap = 7f;
            float asc1 = f1.Size * f1.FontFamily.GetCellAscent(f1.Style) / f1.FontFamily.GetEmHeight(f1.Style);
            float asc2 = f2.Size * f2.FontFamily.GetCellAscent(f2.Style) / f2.FontFamily.GetEmHeight(f2.Style);
            float block = cap1 + gap + cap2;
            float top = H / 2f - block / 2f;               // верх заглавных первой строки
            float base1 = top + cap1, base2 = base1 + gap + cap2;
            g.DrawString(title, f1, new SolidBrush(Color.FromArgb(70, 85, 110)), tx + 1, base1 - asc1, sf);
            g.DrawString(text, f2, new SolidBrush(Color.FromArgb(30, 57, 91)), tx, base2 - asc2, sf);
        }
    }
}

class App : ApplicationContext
{
    static readonly string Dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), "AcerPowerMode");
    static readonly string StateFile = Path.Combine(Dir, "mode.txt");
    static readonly string LogFile = Path.Combine(Dir, "log.txt");
    public static App I;
    int mode = Acer.Balanced;
    Osd osd = new Osd();
    NotifyIcon tray = new NotifyIcon();
    SynchronizationContext ui;
    System.Windows.Forms.Timer guard = new System.Windows.Forms.Timer();
    readonly System.Windows.Forms.Timer reapplyTimer = new System.Windows.Forms.Timer { Interval = 1500 };
    ManagementEventWatcher acWatch;

    public App(bool enableFanGuard)
    {
        I = this; Directory.CreateDirectory(Dir);
        ui = new WindowsFormsSynchronizationContext(); SynchronizationContext.SetSynchronizationContext(ui);
        var h = osd.Handle; // создать окно в UI-потоке
        try { mode = int.Parse(File.ReadAllText(StateFile).Trim()); } catch { try { mode = Acer.Get(); } catch { } }
        if (Array.IndexOf(Acer.Cycle, mode) < 0) mode = Acer.Balanced;
        Apply(false);

        var menu = new ContextMenuStrip();
        foreach (int m in Acer.Cycle) { int mm = m; menu.Items.Add(Acer.Name(m), null, (s, e) => { mode = mm; Apply(true); }); }
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add("Exit", null, (s, e) => { tray.Visible = false; Hook.Stop(); ExitThread(); });
        menu.Opening += (s, e) => { for (int i = 0; i < Acer.Cycle.Length; i++) ((ToolStripMenuItem)menu.Items[i]).Checked = Acer.Cycle[i] == mode; };
        tray.ContextMenuStrip = menu; tray.Icon = SystemIcons.Application;
        try { tray.Icon = Icon.ExtractAssociatedIcon(Path.Combine(Environment.SystemDirectory, "powercpl.dll")); } catch { }
        tray.Text = "Power mode: " + Acer.Name(mode); tray.Visible = true;
        tray.MouseClick += (s, e) => { if (e.Button == MouseButtons.Left) Next(); };

        Hook.Start(() => ui.Post(_ => Next(), null));
        reapplyTimer.Tick += (s, e) => { reapplyTimer.Stop(); ReapplyAll(); };

        // смена питания: прошивка может сбросить режим — возвращаем выбранный
        SystemEvents.PowerModeChanged += (s, e) => { if (e.Mode == PowerModes.StatusChange || e.Mode == PowerModes.Resume) ui.Post(_ => ReapplySoon(), null); };
        try
        {
            acWatch = new ManagementEventWatcher(new ManagementScope(@"root\wmi"), new EventQuery("SELECT * FROM APGeEvent"));
            acWatch.EventArrived += (s, e) => ui.Post(_ => ReapplySoon(), null);
            acWatch.Start();
        }
        catch (Exception ex) { Log("APGeEvent watch: " + ex.Message); }
        guard.Interval = 5000; guard.Tick += (s, e) => Enforce(); guard.Start();
        if (enableFanGuard) FanGuard.Start(() => mode);
    }

    void Next()
    {
        int i = Array.IndexOf(Acer.Cycle, mode);
        mode = Acer.Cycle[(i + 1) % Acer.Cycle.Length];
        Log("Fn+F -> " + Acer.Name(mode));
        Apply(true);
    }
    void Apply(bool showOsd)
    {
        // Сначала мгновенно показываем OSD, медленную работу (WMI, powercfg) — в фоне по очереди
        tray.Text = "Power mode: " + Acer.Name(mode);
        if (showOsd) { try { osd.ShowMode(mode); } catch (Exception ex) { Log("OSD: " + ex.Message); } }
        int m = mode;
        try { File.WriteAllText(StateFile, m.ToString()); } catch { }
        Work(() =>
        {
            try { Acer.Set(m); fwOk = Acer.Get() == m; } catch (Exception ex) { Log("Set: " + ex.Message); }
            Acer.WindowsOverlay(m);
            Log("applied " + Acer.Name(m));
        });
    }
    static readonly object workLock = new object();
    static void Work(Action a) { ThreadPool.QueueUserWorkItem(_ => { lock (workLock) { try { a(); } catch { } } }); }
    void ReapplySoon()
    {
        reapplyTimer.Stop();
        reapplyTimer.Start();
    }
    void Enforce()
    {
        try
        {
            if (fwOk) { int cur = Acer.Get(); if (cur != mode) { Log("firmware changed mode " + cur + " -> restoring " + mode); Acer.Set(mode); Acer.WindowsOverlay(mode); } }
        }
        catch (Exception ex) { Log("Enforce: " + ex.Message); }
    }
    bool fwOk;
    void ReapplyAll() { int m = mode; Work(() => { try { Acer.Set(m); } catch { } Acer.WindowsOverlay(m); }); }
    public static void Log(string s) { try { File.AppendAllText(LogFile, DateTime.Now.ToString("s") + " " + s + Environment.NewLine); } catch { } }
}

// ---- Прямой доступ к контроллеру платы (EC) через PawnIO + модуль LpcACPIEC ----
static class Pawn
{
    [DllImport("PawnIOLib.dll")] public static extern int pawnio_open(out IntPtr h);
    [DllImport("PawnIOLib.dll")] public static extern int pawnio_load(IntPtr h, byte[] blob, UIntPtr size);
    [DllImport("PawnIOLib.dll")] public static extern int pawnio_execute(IntPtr h, [MarshalAs(UnmanagedType.LPStr)] string name, ulong[] inp, UIntPtr inSize, ulong[] outp, UIntPtr outSize, out UIntPtr ret);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] public static extern bool SetDllDirectory(string p);
}

static class Ec
{
    static IntPtr h; static Mutex mx;
    public static bool Open()
    {
        try
        {
            string module = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "LpcACPIEC.bin");
            if (!File.Exists(module) || !File.Exists(@"C:\Program Files\PawnIO\PawnIOLib.dll")) return false;
            Pawn.SetDllDirectory(@"C:\Program Files\PawnIO");
            if (Pawn.pawnio_open(out h) < 0) return false;
            var blob = File.ReadAllBytes(module);
            if (Pawn.pawnio_load(h, blob, (UIntPtr)blob.Length) < 0) return false;
            bool c; mx = new Mutex(false, @"Global\Access_EC", out c);
            return true;
        }
        catch (Exception ex) { App.Log("EC open: " + ex.Message); return false; }
    }
    static byte In(ushort port)
    {
        var o = new ulong[1]; UIntPtr r;
        if (Pawn.pawnio_execute(h, "ioctl_pio_read", new ulong[] { port }, (UIntPtr)1, o, (UIntPtr)1, out r) < 0) throw new Exception("pio_read");
        return (byte)o[0];
    }
    static void Out(ushort port, byte v)
    {
        UIntPtr r;
        if (Pawn.pawnio_execute(h, "ioctl_pio_write", new ulong[] { port, v }, (UIntPtr)2, new ulong[1], (UIntPtr)0, out r) < 0) throw new Exception("pio_write");
    }
    static void Ibf() { for (int i = 0; i < 10000; i++) { if ((In(0x66) & 2) == 0) return; Thread.SpinWait(200); } throw new Exception("IBF timeout"); }
    static void Obf() { for (int i = 0; i < 10000; i++) { if ((In(0x66) & 1) != 0) return; Thread.SpinWait(200); } throw new Exception("OBF timeout"); }
    public static byte Read(byte a)
    {
        for (int t = 0; ; t++)
        {
            mx.WaitOne(2000);
            try { while ((In(0x66) & 1) != 0) In(0x62); Ibf(); Out(0x66, 0x80); Ibf(); Out(0x62, a); Obf(); return In(0x62); }
            catch { if (t >= 9) throw; }
            finally { mx.ReleaseMutex(); }
            Thread.Sleep(15);
        }
    }
    public static void Write(byte a, byte v)
    {
        for (int t = 0; ; t++)
        {
            mx.WaitOne(2000);
            try { Ibf(); Out(0x66, 0x81); Ibf(); Out(0x62, a); Ibf(); Out(0x62, v); Ibf(); return; }
            catch { if (t >= 9) throw; }
            finally { mx.ReleaseMutex(); }
            Thread.Sleep(15);
        }
    }
}

// FanGuard hands control back to the firmware at the active mode's temperature limit.
static class FanGuard
{
    const byte CPU_T = 0x58, GPU_T = 0x59;
    const int FakeTemperature = 35, MaxPlausibleTemperature = 110;
    public static volatile int Rpm = -1, Temp = -1;
    [DllImport("winmm.dll")] static extern uint timeBeginPeriod(uint ms);
    // Пороги по режимам: до «resume» вентиляторы стоят, с «release» плата охлаждает по своей кривой режима.
    static void Limits(int mode, out int release, out int resume)
    {
        if (mode == Acer.Performance) { release = 60; resume = 52; }
        else if (mode == Acer.Balanced) { release = 65; resume = 57; }
        else { release = 70; resume = 62; }
    }
    // A single out-of-range EC byte is noise. Repeated invalid readings fail open.
    // Our own override is not a fresh sample and does not break the sequence.
    private static bool TryAcceptTemperature(int sample, bool allowZero, ref int invalidSamples)
    {
        if (sample == FakeTemperature) return false;
        if (sample > MaxPlausibleTemperature || (sample == 0 && !allowZero))
        {
            if (invalidSamples < 2) invalidSamples++;
            return false;
        }
        invalidSamples = 0;
        return true;
    }

    public static void Start(Func<int> currentMode)
    {
        var th = new Thread(() =>
        {
            if (!Ec.Open()) { App.Log("FanGuard: EC недоступен (PawnIO не установлен)"); return; }
            App.Log("FanGuard: started");
            // Прошивка сама останавливает вентилятор ниже ~40 °C. В Silent держим в регистрах температуры
            // (0x58 CPU, 0x59 GPU) «35 °C» — плата плавно глушит вентилятор сама, без рывков.
            // Плата раз в ~5 с записывает туда настоящую температуру: ловим это значение и используем для защиты.
            // Защита: настоящая ≥ 70 °C или нет свежих данных > 20 с — перестаём подменять, плата видит реальную температуру.
            timeBeginPeriod(1);
            Thread.CurrentThread.Priority = ThreadPriority.AboveNormal;
            bool faking = false; int realCpu = 0, realGpu = 0;
            int invalidCpu = 0, invalidGpu = 0;
            var sw = System.Diagnostics.Stopwatch.StartNew(); long lastReal = 0, nextStat = 60000;
            while (true)
            {
                try
                {
                    int HOT, COOL; Limits(currentMode(), out HOT, out COOL);
                    int c = Ec.Read(CPU_T), g = Ec.Read(GPU_T);
                    if (TryAcceptTemperature(c, false, ref invalidCpu)) { realCpu = c; lastReal = sw.ElapsedMilliseconds; }
                    if (TryAcceptTemperature(g, true, ref invalidGpu)) realGpu = g;
                    Temp = Math.Max(realCpu, realGpu);
                    bool stale = sw.ElapsedMilliseconds - lastReal > 20000;
                    bool invalid = invalidCpu >= 2 || invalidGpu >= 2;
                    if (faking && (Temp >= HOT || stale || invalid))
                    {
                        faking = false;
                        string reason = invalid ? " (repeated invalid EC readings)" : stale ? " (no fresh data)" : "";
                        App.Log("FanGuard: release, real temp " + Temp + reason);
                    }
                    else if (!faking && Temp > 0 && Temp <= COOL && !stale && invalidCpu == 0 && invalidGpu == 0)
                    {
                        faking = true;
                        App.Log("FanGuard: fan off, real temp " + Temp);
                    }
                    if (faking)
                    {
                        if (c != FakeTemperature) Ec.Write(CPU_T, FakeTemperature);
                        if (g > FakeTemperature) Ec.Write(GPU_T, FakeTemperature);
                    }
                    if (sw.ElapsedMilliseconds >= nextStat)
                    {
                        nextStat = sw.ElapsedMilliseconds + 60000;
                        Rpm = Ec.Read(0x5C) * 256 + Ec.Read(0x5D);
                        App.Log("FanGuard: " + (faking ? "fan off" : "board") + ", rpm " + Rpm + ", real cpu " + realCpu + ", gpu " + realGpu);
                    }
                }
                catch (Exception ex) { App.Log("FanGuard: " + ex.Message); faking = false; Thread.Sleep(1000); }
                Thread.Sleep(2);
            }
        });
        th.IsBackground = true; th.Start();
    }
}

static class Hook
{
    delegate IntPtr Proc(int n, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] static extern IntPtr SetWindowsHookEx(int id, Proc p, IntPtr h, uint t);
    [DllImport("user32.dll")] static extern bool UnhookWindowsHookEx(IntPtr h);
    [DllImport("user32.dll")] static extern IntPtr CallNextHookEx(IntPtr h, int n, IntPtr w, IntPtr l);
    [DllImport("kernel32.dll")] static extern IntPtr GetModuleHandle(string n);
    static Proc keep; static IntPtr hk; static Action onPress; static int lastTick = -100000;

    public static void Start(Action a)
    {
        onPress = a;
        keep = (n, w, l) =>
        {
            if (n >= 0)
            {
                int vk = Marshal.ReadInt32(l), sc = Marshal.ReadInt32(l, 4), fl = Marshal.ReadInt32(l, 8);
                // Fn+F: VK_BROWSER_REFRESH (0xA8), скан-код E0 67, приходит пачкой из ~4 нажатий
                if (vk == 0xA8 && sc == 0x67 && (fl & 0x10) == 0)
                {
                    int msg = w.ToInt32();
                    if (msg == 0x100 || msg == 0x104)
                    {
                        int now = Environment.TickCount;
                        if (unchecked(now - lastTick) > 350) onPress();
                        lastTick = now;
                    }
                    return (IntPtr)1; // не отдаём клавишу Проводнику (иначе он обновляет рабочий стол)
                }
            }
            return CallNextHookEx(hk, n, w, l);
        };
        // Хук в отдельном потоке со своим циклом сообщений: занятость UI не приведёт к снятию хука Windows
        var th = new Thread(() =>
        {
            hk = SetWindowsHookEx(13, keep, GetModuleHandle(null), 0);
            if (hk == IntPtr.Zero) App.Log("hook failed " + Marshal.GetLastWin32Error()); else App.Log("hook ok");
            MSG msg; while (GetMessage(out msg, IntPtr.Zero, 0, 0) > 0) { }
        });
        th.IsBackground = true; th.Start();
    }
    [StructLayout(LayoutKind.Sequential)] struct MSG { public IntPtr h; public uint m; public IntPtr w; public IntPtr l; public uint t; public int x; public int y; }
    [DllImport("user32.dll")] static extern int GetMessage(out MSG m, IntPtr h, uint a, uint b);
    public static void Stop() { if (hk != IntPtr.Zero) UnhookWindowsHookEx(hk); }
}

static class Program
{
    [STAThread]
    [DllImport("user32.dll")] static extern bool SetProcessDPIAware();
    static int Main(string[] args)
    {
        SetProcessDPIAware();
        if (args.Length > 0 && args[0] == "--test")
        {
            // Самопроверка: каждый режим ставим и читаем обратно, потом возвращаем исходный
            var sb = new System.Text.StringBuilder();
            int orig = Acer.Get(); sb.AppendLine("current=" + orig + " " + Acer.Name(orig));
            bool ok = true;
            foreach (int m in Acer.Cycle)
            {
                uint rc = Acer.Set(m); Thread.Sleep(700); int back = Acer.Get();
                sb.AppendLine(string.Format("set {0} ({1}) rc=0x{2:X} -> read {3}", m, Acer.Name(m), rc, back));
                if (back != m) ok = false;
            }
            Acer.Set(orig);
            sb.AppendLine(ok ? "RESULT OK" : "RESULT MISMATCH");
            try { sb.Append(Acer.Probe()); } catch (Exception ex) { sb.AppendLine("probe " + ex.Message); }
            File.WriteAllText(args.Length > 1 ? args[1] : "acer-test.txt", sb.ToString());
            return ok ? 0 : 1;
        }
        if (args.Length > 1 && args[0] == "--osd")
        {
            Application.EnableVisualStyles();
            var o = new Osd(); var h = o.Handle; o.ShowMode(int.Parse(args[1]));
            var t = new System.Windows.Forms.Timer { Interval = 2500 }; t.Tick += (s, e) => Application.Exit(); t.Start();
            Application.Run(); return 0;
        }
        bool created; var mx = new Mutex(true, "AcerPowerMode_single", out created);
        if (!created) return 0;
        Application.EnableVisualStyles();
        Application.Run(new App(Array.IndexOf(args, "--fan-guard") >= 0));
        GC.KeepAlive(mx);
        return 0;
    }
}
