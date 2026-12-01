#Requires -Version 5.1
<#
.SYNOPSIS
    Installs a "Windows 7 Aero HD" cursor scheme that stays the same size at any DPI.

.DESCRIPTION
    Windows 7 shipped its Aero cursors with 32 and 48 px images only. At 200 % scaling
    Windows needs 64 px, so it stretches them - and it stretches animated cursors from
    a different frame size than static ones, which is why the "working in background"
    cursor (arrow + ring) looks bigger than the plain arrow.

    This script builds a complete HD scheme from genuine files already on the machine:

    * Static cursors (arrow, hand, resize, ...): the Windows 10 Aero cursors from
      WinSxS. They are the Windows 7 Aero artwork with native 32/48/64/96/128 px images.
    * Animated cursors (aero_working.ani, aero_busy.ani): the Windows 7 ones (aqua ring,
      Windows 10 has a different blue ring). Their original 32/48 px frames are kept
      and 64/96 px frames are added: the ring is resampled from the 48 px frame and
      the arrow is the native high-resolution Aero arrow, so it matches the static arrow
      pixel for pixel.

    Nothing from Microsoft is redistributed: everything is built locally.
    Output: %SystemRoot%\Cursors\Win7HD, scheme "Windows 7 Aero HD" for the current user.
    Run from an elevated PowerShell (writes under %SystemRoot%\Cursors).

.PARAMETER Win7Source
    Folder with the Windows 7 aero_working.ani, aero_busy.ani and aero_arrow.cur.
    Default: %SystemRoot%\Cursors\Win7HD\win7-src (saved by a previous run), else
    %SystemRoot%\Cursors if the files there are the Windows 7 versions (max 48 px).

.PARAMETER Restore
    Puts back the cursor settings that were active before the first install.

.EXAMPLE
    .\Install-Win7CursorsHD.ps1
.EXAMPLE
    .\Install-Win7CursorsHD.ps1 -Win7Source D:\win7\Windows\Cursors
#>
param(
    [string] $Win7Source,
    [switch] $Crisp,
    [switch] $Restore
)

$ErrorActionPreference = 'Stop'

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) { throw 'Run this script from an elevated PowerShell.' }

$cursorsDir = Join-Path $env:SystemRoot 'Cursors'
$outDir     = Join-Path $cursorsDir 'Win7HD'
$srcCopy    = Join-Path $outDir 'win7-src'
$backupFile = Join-Path $outDir 'previous-cursor-settings.json'
$schemeName = 'Windows 7 Aero HD'
$regCursors = 'HKCU:\Control Panel\Cursors'

Add-Type -AssemblyName System.Drawing
Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;

public class CurImage {
    public int Size;
    public int HotX, HotY;
    public Bitmap Bmp;   // 32bpp ARGB
}

public static class Win7Cursors {
    [DllImport("user32.dll", SetLastError = true)]
    static extern bool SystemParametersInfo(uint action, uint param, IntPtr pv, uint flags);

    public static void ApplyCursors() {
        // SPI_SETCURSORS, SPIF_UPDATEINIFILE | SPIF_SENDCHANGE
        SystemParametersInfo(0x57, 0, IntPtr.Zero, 3);
    }

    // ---------------- .cur ----------------

    public static List<CurImage> ReadCur(byte[] b, int off) {
        var list = new List<CurImage>();
        int count = BitConverter.ToUInt16(b, off + 4);
        for (int i = 0; i < count; i++) {
            int e = off + 6 + 16 * i;
            int size = b[e] == 0 ? 256 : b[e];
            int hx = BitConverter.ToUInt16(b, e + 4);
            int hy = BitConverter.ToUInt16(b, e + 6);
            int len = BitConverter.ToInt32(b, e + 8);
            int data = off + BitConverter.ToInt32(b, e + 12);
            var img = new CurImage { Size = size, HotX = hx, HotY = hy };
            if (b[data] == 0x89 && b[data + 1] == (byte)'P') {
                using (var ms = new MemoryStream(b, data, len))
                using (var png = new Bitmap(ms)) {
                    img.Bmp = new Bitmap(png.Width, png.Height, PixelFormat.Format32bppArgb);
                    using (var g = Graphics.FromImage(img.Bmp)) g.DrawImageUnscaled(png, 0, 0);
                }
            } else {
                img.Bmp = DecodeDib(b, data);
            }
            list.Add(img);
        }
        return list;
    }

    static Bitmap DecodeDib(byte[] b, int p) {
        int hdr = BitConverter.ToInt32(b, p);
        int w = BitConverter.ToInt32(b, p + 4);
        int h = BitConverter.ToInt32(b, p + 8) / 2;
        int bpp = BitConverter.ToUInt16(b, p + 14);
        if (bpp != 32) throw new NotSupportedException("Only 32 bpp cursor images are supported (got " + bpp + ")");
        var bmp = new Bitmap(w, h, PixelFormat.Format32bppArgb);
        var bd = bmp.LockBits(new Rectangle(0, 0, w, h), ImageLockMode.WriteOnly, PixelFormat.Format32bppArgb);
        int src = p + hdr;
        var row = new byte[w * 4];
        for (int y = 0; y < h; y++) {
            Buffer.BlockCopy(b, src + (h - 1 - y) * w * 4, row, 0, w * 4);
            Marshal.Copy(row, 0, bd.Scan0 + y * bd.Stride, w * 4);
        }
        bmp.UnlockBits(bd);
        return bmp;
    }

    static byte[] EncodeDib(Bitmap bmp) {
        int w = bmp.Width, h = bmp.Height;
        int maskStride = ((w + 31) / 32) * 4;
        var ms = new MemoryStream();
        var bw = new BinaryWriter(ms);
        bw.Write(40); bw.Write(w); bw.Write(h * 2); bw.Write((short)1); bw.Write((short)32);
        bw.Write(0); bw.Write(w * h * 4 + maskStride * h); bw.Write(0); bw.Write(0); bw.Write(0); bw.Write(0);
        var bd = bmp.LockBits(new Rectangle(0, 0, w, h), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
        var row = new byte[w * 4];
        for (int y = h - 1; y >= 0; y--) {
            Marshal.Copy(bd.Scan0 + y * bd.Stride, row, 0, w * 4);
            bw.Write(row);
        }
        bmp.UnlockBits(bd);
        bw.Write(new byte[maskStride * h]);   // AND mask: alpha channel is used instead
        bw.Flush();
        return ms.ToArray();
    }

    public static byte[] WriteCur(List<CurImage> images) {
        var blobs = new List<byte[]>();
        foreach (var im in images) blobs.Add(EncodeDib(im.Bmp));
        var ms = new MemoryStream();
        var bw = new BinaryWriter(ms);
        bw.Write((short)0); bw.Write((short)2); bw.Write((short)images.Count);
        int offset = 6 + 16 * images.Count;
        for (int i = 0; i < images.Count; i++) {
            var im = images[i];
            bw.Write((byte)(im.Size >= 256 ? 0 : im.Size));
            bw.Write((byte)(im.Size >= 256 ? 0 : im.Size));
            bw.Write((byte)0); bw.Write((byte)0);
            bw.Write((short)im.HotX); bw.Write((short)im.HotY);
            bw.Write(blobs[i].Length); bw.Write(offset);
            offset += blobs[i].Length;
        }
        foreach (var blob in blobs) bw.Write(blob);
        bw.Flush();
        return ms.ToArray();
    }

    // ---------------- .ani ----------------

    public class Ani {
        public List<KeyValuePair<string, byte[]>> Chunks = new List<KeyValuePair<string, byte[]>>();  // anih, rate, seq, ...
        public List<byte[]> Frames = new List<byte[]>();  // raw .cur data of each frame
    }

    public static Ani ReadAni(byte[] b) {
        if (System.Text.Encoding.ASCII.GetString(b, 0, 4) != "RIFF" || System.Text.Encoding.ASCII.GetString(b, 8, 4) != "ACON")
            throw new InvalidDataException("Not an animated cursor");
        var ani = new Ani();
        int p = 12;
        while (p + 8 <= b.Length) {
            string id = System.Text.Encoding.ASCII.GetString(b, p, 4);
            int len = BitConverter.ToInt32(b, p + 4);
            if (id == "LIST") {
                string type = System.Text.Encoding.ASCII.GetString(b, p + 8, 4);
                if (type == "fram") {
                    int q = p + 12, end = p + 8 + len;
                    while (q + 8 <= end) {
                        string cid = System.Text.Encoding.ASCII.GetString(b, q, 4);
                        int clen = BitConverter.ToInt32(b, q + 4);
                        if (cid == "icon") {
                            var f = new byte[clen];
                            Buffer.BlockCopy(b, q + 8, f, 0, clen);
                            ani.Frames.Add(f);
                        }
                        q += 8 + clen + (clen & 1);
                    }
                }
                // INFO lists etc. are dropped
            } else {
                var data = new byte[len];
                Buffer.BlockCopy(b, p + 8, data, 0, len);
                ani.Chunks.Add(new KeyValuePair<string, byte[]>(id, data));
            }
            p += 8 + len + (len & 1);
        }
        return ani;
    }

    static void WriteChunk(BinaryWriter bw, string id, byte[] data) {
        bw.Write(System.Text.Encoding.ASCII.GetBytes(id));
        bw.Write(data.Length);
        bw.Write(data);
        if ((data.Length & 1) != 0) bw.Write((byte)0);
    }

    public static byte[] WriteAni(Ani ani) {
        var body = new MemoryStream();
        var bw = new BinaryWriter(body);
        bw.Write(System.Text.Encoding.ASCII.GetBytes("ACON"));
        foreach (var c in ani.Chunks) WriteChunk(bw, c.Key, c.Value);
        var fram = new MemoryStream();
        var fw = new BinaryWriter(fram);
        fw.Write(System.Text.Encoding.ASCII.GetBytes("fram"));
        foreach (var f in ani.Frames) WriteChunk(fw, "icon", f);
        fw.Flush();
        WriteChunk(bw, "LIST", fram.ToArray());
        bw.Flush();
        var outMs = new MemoryStream();
        var ow = new BinaryWriter(outMs);
        WriteChunk(ow, "RIFF", body.ToArray());
        ow.Flush();
        return outMs.ToArray();
    }

    // ---------------- image work ----------------

    public static CurImage Pick(List<CurImage> imgs, int size) {
        foreach (var im in imgs) if (im.Size == size) return im;
        return null;
    }

    static Bitmap Resample(Bitmap src, int canvas, double scale) {
        var dst = new Bitmap(canvas, canvas, PixelFormat.Format32bppPArgb);
        using (var g = Graphics.FromImage(dst)) {
            g.Clear(Color.Transparent);
            g.CompositingMode = CompositingMode.SourceOver;
            g.InterpolationMode = InterpolationMode.HighQualityBicubic;
            g.PixelOffsetMode = PixelOffsetMode.HighQuality;
            g.SmoothingMode = SmoothingMode.HighQuality;
            using (var attr = new ImageAttributes()) {
                attr.SetWrapMode(WrapMode.TileFlipXY);
                int sw = (int)Math.Round(src.Width * scale), sh = (int)Math.Round(src.Height * scale);
                g.DrawImage(src, new Rectangle(0, 0, sw, sh), 0, 0, src.Width, src.Height, GraphicsUnit.Pixel, attr);
            }
        }
        return ToArgb(dst);
    }

    static Bitmap ToArgb(Bitmap b) {
        var r = new Bitmap(b.Width, b.Height, PixelFormat.Format32bppArgb);
        using (var g = Graphics.FromImage(r)) {
            g.CompositingMode = CompositingMode.SourceCopy;
            g.DrawImageUnscaled(b, 0, 0);
        }
        b.Dispose();
        return r;
    }

    // Removes the arrow (given as a cursor image + its position) from a frame.
    static Bitmap RemoveArrow(Bitmap frame, Bitmap arrow, int dx, int dy) {
        var r = (Bitmap)frame.Clone();
        for (int y = 0; y < r.Height; y++)
            for (int x = 0; x < r.Width; x++) {
                int ax = x - dx, ay = y - dy;
                if (ax < 0 || ay < 0 || ax >= arrow.Width || ay >= arrow.Height) continue;
                if (arrow.GetPixel(ax, ay).A > 0) r.SetPixel(x, y, Color.Transparent);
            }
        // The Windows 7 frames also carry a faint shadow of the arrow; keep only the
        // largest 8-connected blob, which is the ring.
        int w = r.Width, h = r.Height;
        var label = new int[w * h];
        int best = 0, bestCount = 0, next = 0;
        var stack = new Stack<int>();
        for (int i = 0; i < w * h; i++) {
            if (label[i] != 0 || r.GetPixel(i % w, i / w).A == 0) continue;
            next++;
            int count = 0;
            label[i] = next;
            stack.Push(i);
            while (stack.Count > 0) {
                int c = stack.Pop();
                count++;
                int cx = c % w, cy = c / w;
                for (int oy = -1; oy <= 1; oy++)
                    for (int ox = -1; ox <= 1; ox++) {
                        int nx = cx + ox, ny = cy + oy;
                        if (nx < 0 || ny < 0 || nx >= w || ny >= h) continue;
                        int n = ny * w + nx;
                        if (label[n] != 0 || r.GetPixel(nx, ny).A == 0) continue;
                        label[n] = next;
                        stack.Push(n);
                    }
            }
            if (count > bestCount) { bestCount = count; best = next; }
        }
        for (int i = 0; i < w * h; i++)
            if (label[i] != best) r.SetPixel(i % w, i / w, Color.Transparent);
        return r;
    }

    // Adds sizes to every frame of an animated cursor.
    //   arrow48:   the Windows 7 arrow (48 px image) used to cut the arrow out of the frame
    //   arrowsHD:  native high-res arrow images (null for cursors without an arrow)
    public static byte[] Upscale(byte[] aniBytes, int[] sizes, CurImage arrow48, List<CurImage> arrowsHD) {
        var ani = ReadAni(aniBytes);
        for (int i = 0; i < ani.Frames.Count; i++) {
            var imgs = ReadCur(ani.Frames[i], 0);
            var f48 = Pick(imgs, 48);
            if (f48 == null) throw new InvalidDataException("Frame " + i + " has no 48 px image");
            var outImgs = new List<CurImage>();
            foreach (var im in imgs) if (im.Size <= 48) outImgs.Add(im);
            Bitmap ring = f48.Bmp;
            if (arrowsHD != null)
                ring = RemoveArrow(f48.Bmp, arrow48.Bmp, f48.HotX - arrow48.HotX, f48.HotY - arrow48.HotY);
            foreach (int n in sizes) {
                double s = n / 48.0;
                var hot = new Point((int)Math.Round(f48.HotX * s), (int)Math.Round(f48.HotY * s));
                Bitmap bmp = Resample(ring, n, s);
                if (arrowsHD != null) {
                    var a = Pick(arrowsHD, n);
                    if (a == null) throw new InvalidDataException("No native " + n + " px arrow");
                    using (var g = Graphics.FromImage(bmp)) {
                        g.CompositingMode = CompositingMode.SourceOver;
                        g.DrawImageUnscaled(a.Bmp, hot.X - a.HotX, hot.Y - a.HotY);
                    }
                }
                outImgs.Add(new CurImage { Size = n, HotX = hot.X, HotY = hot.Y, Bmp = bmp });
            }
            outImgs.Sort((x, y) => y.Size.CompareTo(x.Size));
            ani.Frames[i] = WriteCur(outImgs);
        }
        return WriteAni(ani);
    }

    // Adds sizes to a static cursor by resampling its 48 px image (keeps the Win7 line weight).
    public static byte[] UpscaleCur(byte[] curBytes, int[] sizes) {
        var imgs = ReadCur(curBytes, 0);
        var f48 = Pick(imgs, 48);
        if (f48 == null) throw new InvalidDataException("No 48 px image");
        var outImgs = new List<CurImage>();
        foreach (var im in imgs) if (im.Size <= 48) outImgs.Add(im);
        foreach (int n in sizes) {
            double s = n / 48.0;
            outImgs.Add(new CurImage { Size = n, HotX = (int)Math.Round(f48.HotX * s),
                                       HotY = (int)Math.Round(f48.HotY * s), Bmp = Resample(f48.Bmp, n, s) });
        }
        outImgs.Sort((x, y) => y.Size.CompareTo(x.Size));
        return WriteCur(outImgs);
    }

    public static int MaxSize(string path) {
        var b = File.ReadAllBytes(path);
        List<CurImage> imgs;
        if (path.EndsWith(".ani", StringComparison.OrdinalIgnoreCase)) imgs = ReadCur(ReadAni(b).Frames[0], 0);
        else imgs = ReadCur(b, 0);
        int m = 0;
        foreach (var im in imgs) m = Math.Max(m, im.Size);
        return m;
    }
}
'@

# Cursor roles in the order Windows stores schemes in HKCU\Control Panel\Cursors\Schemes.
$roles = [ordered]@{
    Arrow       = 'aero_arrow.cur'
    Help        = 'aero_helpsel.cur'
    AppStarting = 'aero_working.ani'
    Wait        = 'aero_busy.ani'
    Crosshair   = ''
    IBeam       = ''
    NWPen       = 'aero_pen.cur'
    No          = 'aero_unavail.cur'
    SizeNS      = 'aero_ns.cur'
    SizeWE      = 'aero_ew.cur'
    SizeNWSE    = 'aero_nwse.cur'
    SizeNESW    = 'aero_nesw.cur'
    SizeAll     = 'aero_move.cur'
    UpArrow     = 'aero_up.cur'
    Hand        = 'aero_link.cur'
    Pin         = 'aero_pin.cur'
    Person      = 'aero_person.cur'
}

if ($Restore) {
    if (-not (Test-Path $backupFile)) { throw "No saved settings in $backupFile" }
    $saved = Get-Content $backupFile -Raw | ConvertFrom-Json
    foreach ($p in $saved.PSObject.Properties) {
        Set-ItemProperty $regCursors -Name $p.Name -Value $p.Value
    }
    [Win7Cursors]::ApplyCursors()
    Write-Host 'Previous cursor settings restored.'
    return
}

# --- sources -----------------------------------------------------------------

$sxs = Get-ChildItem (Join-Path $env:SystemRoot 'WinSxS') -Directory -Filter 'amd64_microsoft-windows-shell-cursors_*' |
    Where-Object { Test-Path (Join-Path $_.FullName 'aero_arrow.cur') } |
    Sort-Object { [version](($_.Name -split '_')[3]) } | Select-Object -Last 1
if (-not $sxs) { throw 'Windows Aero cursors not found in WinSxS (amd64_microsoft-windows-shell-cursors_*).' }
$hdDir = $sxs.FullName
if ([Win7Cursors]::MaxSize((Join-Path $hdDir 'aero_arrow.cur')) -lt 128) { throw "$hdDir has no high-resolution cursors." }

function Test-Win7Dir([string]$dir) {
    if (-not $dir) { return $false }
    foreach ($f in 'aero_working.ani', 'aero_busy.ani', 'aero_arrow.cur') {
        $p = Join-Path $dir $f
        if (-not (Test-Path $p)) { return $false }
        if ([Win7Cursors]::MaxSize($p) -gt 48) { return $false }   # Windows 8+ version
    }
    return $true
}
if (-not $Win7Source) {
    foreach ($cand in $srcCopy, $cursorsDir) { if (Test-Win7Dir $cand) { $Win7Source = $cand; break } }
}
if (-not (Test-Win7Dir $Win7Source)) {
    throw 'Windows 7 aero_working.ani / aero_busy.ani / aero_arrow.cur not found. Pass -Win7Source <folder with the Windows 7 Cursors files>.'
}
Write-Host "High-resolution Aero cursors: $hdDir"
Write-Host "Windows 7 animated cursors:   $Win7Source"

New-Item -ItemType Directory -Force $outDir, $srcCopy | Out-Null
if ((Resolve-Path $Win7Source).Path -ne (Resolve-Path $srcCopy).Path) {
    foreach ($f in $roles.Values) {
        $p = if ($f) { Join-Path $Win7Source $f }
        if ($p -and (Test-Path $p) -and [Win7Cursors]::MaxSize($p) -le 48) { Copy-Item $p (Join-Path $srcCopy $f) -Force }
    }
}

# --- build -------------------------------------------------------------------

# 64 px = 200 %, 96 px = 300 %. user32 refuses animated cursors with 128 px frames.
$sizes    = [int[]](64, 96)
$arrow7   = [Win7Cursors]::Pick([Win7Cursors]::ReadCur([IO.File]::ReadAllBytes((Join-Path $srcCopy 'aero_arrow.cur')), 0), 48)
$arrowsHD = [Win7Cursors]::ReadCur([IO.File]::ReadAllBytes((Join-Path $hdDir 'aero_arrow.cur')), 0)

foreach ($f in $roles.Values) {
    if (-not $f -or $f -like '*.ani') { continue }
    $w7 = Join-Path $srcCopy $f
    if (-not $Crisp -and (Test-Path $w7)) {
        # Default: Windows 7 look - its 48 px image resampled, so the black outline keeps
        # the Windows 7 thickness (the Windows 10 HD artwork has a thinner outline).
        [IO.File]::WriteAllBytes((Join-Path $outDir $f), [Win7Cursors]::UpscaleCur([IO.File]::ReadAllBytes($w7), $sizes))
    } else {
        Copy-Item (Join-Path $hdDir $f) (Join-Path $outDir $f) -Force
    }
}

# The arrow in the animated frames is replaced by the scheme's own arrow, so both match.
$arrowsOut = [Win7Cursors]::ReadCur([IO.File]::ReadAllBytes((Join-Path $outDir 'aero_arrow.cur')), 0)
$working = [Win7Cursors]::Upscale([IO.File]::ReadAllBytes((Join-Path $srcCopy 'aero_working.ani')), $sizes, $arrow7, $arrowsOut)
[IO.File]::WriteAllBytes((Join-Path $outDir 'aero_working.ani'), $working)
$busy = [Win7Cursors]::Upscale([IO.File]::ReadAllBytes((Join-Path $srcCopy 'aero_busy.ani')), $sizes, $arrow7, $null)
[IO.File]::WriteAllBytes((Join-Path $outDir 'aero_busy.ani'), $busy)
Write-Host "Built $outDir"

# --- apply -------------------------------------------------------------------

if (-not (Test-Path $backupFile)) {
    $cur = Get-ItemProperty $regCursors
    $save = [ordered]@{ '(default)' = $cur.'(default)'; 'Scheme Source' = $cur.'Scheme Source' }
    foreach ($r in $roles.Keys) { $save[$r] = [string]$cur.$r }
    $save | ConvertTo-Json | Set-Content $backupFile -Encoding UTF8
}

$schemeValues = foreach ($r in $roles.Keys) {
    $f = $roles[$r]
    if ($f) { Join-Path $outDir $f } else { '' }
}
foreach ($r in $roles.Keys) {
    $f = $roles[$r]
    Set-ItemProperty $regCursors -Name $r -Value ($(if ($f) { Join-Path $outDir $f } else { '' }))
}
Set-ItemProperty $regCursors -Name '(default)' -Value $schemeName
Set-ItemProperty $regCursors -Name 'Scheme Source' -Value 1 -Type DWord
$schemesKey = Join-Path $regCursors 'Schemes'
if (-not (Test-Path $schemesKey)) { New-Item $schemesKey -Force | Out-Null }
Set-ItemProperty $schemesKey -Name $schemeName -Value ($schemeValues -join ',') -Type ExpandString

[Win7Cursors]::ApplyCursors()
Write-Host "Cursor scheme '$schemeName' applied. Undo: .\Install-Win7CursorsHD.ps1 -Restore"
