using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows.Forms;
using Microsoft.Win32.SafeHandles;

public class MicIndicatorForm : Form {
    private struct RipplePulse {
        public long StartTicks;
        public Color WaveColor;
    }

    private Color dotColor = Color.FromArgb(0, 0, 0, 0);
    private bool hasInitialColor = false;
    private string anchorSetting;
    private int offX;
    private int offY;
    private int dotSize;
    private int ripplePad;
    private byte alphaByte;
    private bool rippleEnabled;
    private Rectangle lastArea = Rectangle.Empty;
    private int topMostTick = 0;

    private readonly List<RipplePulse> pulses = new List<RipplePulse>();
    private System.Windows.Forms.Timer animTimer;
    private const double PulseDurationMs = 750.0;

    [StructLayout(LayoutKind.Sequential)]
    private struct POINT { public int X; public int Y; }

    [StructLayout(LayoutKind.Sequential)]
    private struct SIZE { public int cx; public int cy; }

    [StructLayout(LayoutKind.Sequential, Pack = 1)]
    private struct BLENDFUNCTION {
        public byte BlendOp;
        public byte BlendFlags;
        public byte SourceConstantAlpha;
        public byte AlphaFormat;
    }

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool UpdateLayeredWindow(IntPtr hwnd, IntPtr hdcDst, ref POINT pptDst, ref SIZE psize, IntPtr hdcSrc, ref POINT pprSrc, int crKey, ref BLENDFUNCTION pblend, int dwFlags);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern IntPtr GetDC(IntPtr hWnd);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern int ReleaseDC(IntPtr hWnd, IntPtr hDC);

    [DllImport("gdi32.dll", SetLastError = true)]
    private static extern IntPtr CreateCompatibleDC(IntPtr hDC);

    [DllImport("gdi32.dll", SetLastError = true)]
    private static extern bool DeleteDC(IntPtr hdc);

    [DllImport("gdi32.dll", SetLastError = true)]
    private static extern IntPtr SelectObject(IntPtr hDC, IntPtr hObject);

    [DllImport("gdi32.dll", SetLastError = true)]
    private static extern bool DeleteObject(IntPtr hObject);

    public MicIndicatorForm(string anchor, int offsetX, int offsetY, int size, double opacity, bool enableRipple) {
        this.dotSize = Math.Max(8, size);
        this.rippleEnabled = enableRipple;
        this.ripplePad = enableRipple ? Math.Max(36, this.dotSize * 2) : 0;
        this.anchorSetting = anchor ?? "TopLeft";
        this.offX = Math.Max(0, offsetX);
        this.offY = Math.Max(0, offsetY);
        double clamped = Math.Max(0.1, Math.Min(1.0, opacity));
        this.alphaByte = (byte)Math.Round(clamped * 255.0);

        this.AutoScaleMode = AutoScaleMode.None;
        this.FormBorderStyle = FormBorderStyle.None;
        this.ShowInTaskbar = false;
        this.TopMost = true;
        this.StartPosition = FormStartPosition.Manual;
        int canvasSize = this.dotSize + this.ripplePad * 2;
        this.Size = new Size(canvasSize, canvasSize);

        this.animTimer = new System.Windows.Forms.Timer();
        this.animTimer.Interval = 20;
        this.animTimer.Tick += OnAnimTick;

        UpdatePosition();
    }

    public void UpdatePosition() {
        Rectangle area = Screen.PrimaryScreen.WorkingArea;
        if (area == lastArea) return;
        lastArea = area;

        string c = anchorSetting.Trim().ToLowerInvariant();
        int rawDotX;
        if (c.Contains("left")) rawDotX = area.Left + offX;
        else if (c.Contains("right")) rawDotX = area.Right - dotSize - offX;
        else rawDotX = area.Left + (area.Width - dotSize) / 2 + offX;

        int rawDotY;
        if (c.Contains("top")) rawDotY = area.Top + offY;
        else if (c.Contains("bottom")) rawDotY = area.Bottom - dotSize - offY;
        else rawDotY = area.Top + (area.Height - dotSize) / 2 + offY;

        int dotX = Math.Max(area.Left, Math.Min(area.Right - dotSize, rawDotX));
        int dotY = Math.Max(area.Top, Math.Min(area.Bottom - dotSize, rawDotY));
        this.Location = new Point(dotX - ripplePad, dotY - ripplePad);
    }

    public bool IsAnimating {
        get { return pulses.Count > 0; }
    }

    protected override CreateParams CreateParams {
        get {
            CreateParams cp = base.CreateParams;
            cp.ExStyle |= 0x080800A8;
            return cp;
        }
    }

    protected override bool ShowWithoutActivation {
        get { return true; }
    }

    private void OnAnimTick(object sender, EventArgs e) {
        if (this.IsDisposed || this.Disposing) {
            animTimer.Stop();
            return;
        }
        long nowTicks = DateTime.UtcNow.Ticks;
        for (int i = pulses.Count - 1; i >= 0; i--) {
            double elapsedMs = (nowTicks - pulses[i].StartTicks) / 10000.0;
            if (elapsedMs >= PulseDurationMs) {
                pulses.RemoveAt(i);
            }
        }
        RenderAlphaBitmap();
        if (pulses.Count == 0) {
            animTimer.Stop();
        }
    }

    private void RenderAlphaBitmap() {
        if (this.IsDisposed || this.Disposing) return;
        IntPtr hwnd = this.Handle;
        int w = this.Width;
        int h = this.Height;

        using (Bitmap bmp = new Bitmap(w, h, PixelFormat.Format32bppArgb)) {
            using (Graphics g = Graphics.FromImage(bmp)) {
                g.Clear(Color.Transparent);
                g.SmoothingMode = SmoothingMode.AntiAlias;
                g.PixelOffsetMode = PixelOffsetMode.HighQuality;

                if (pulses.Count > 0 && ripplePad > 0) {
                    long nowTicks = DateTime.UtcNow.Ticks;
                    float cx = w * 0.5f;
                    float cy = h * 0.5f;
                    float minR = Math.Max(3f, dotSize * 0.5f);
                    float maxR = (w * 0.5f) - 2f;

                    for (int pIdx = 0; pIdx < pulses.Count; pIdx++) {
                        double t = (nowTicks - pulses[pIdx].StartTicks) / 10000.0 / PulseDurationMs;
                        if (t < 0.0 || t >= 1.0) continue;

                        for (int ring = 0; ring < 3; ring++) {
                            double rt = (t - ring * 0.14) / 0.72;
                            if (rt <= 0.0 || rt >= 1.0) continue;
                            double ease = 1.0 - Math.Pow(1.0 - rt, 2.2);
                            float r = (float)(minR + (maxR - minR) * ease);
                            double weight = (ring == 1) ? 1.0 : 0.45;
                            int a = (int)Math.Round(210.0 * weight * Math.Pow(1.0 - rt, 1.4));
                            if (a <= 2) continue;

                            float penW = (ring == 1) ? 2.2f : 3.6f;
                            using (Pen wp = new Pen(Color.FromArgb(a, pulses[pIdx].WaveColor), penW)) {
                                g.DrawEllipse(wp, cx - r, cy - r, r * 2f, r * 2f);
                            }
                        }
                    }
                }
                float pad = ripplePad + 1.5f;
                float d = Math.Max(4f, dotSize - 3f);
                using (SolidBrush b = new SolidBrush(dotColor)) {
                    g.FillEllipse(b, pad, pad, d, d);
                }
                using (Pen p = new Pen(Color.FromArgb(140, 20, 20, 20), 1.2f)) {
                    g.DrawEllipse(p, pad, pad, d, d);
                }
            }

            IntPtr screenDc = GetDC(IntPtr.Zero);
            IntPtr memDc = CreateCompatibleDC(screenDc);
            IntPtr hBitmap = IntPtr.Zero;
            IntPtr oldBitmap = IntPtr.Zero;

            try {
                hBitmap = bmp.GetHbitmap(Color.FromArgb(0));
                oldBitmap = SelectObject(memDc, hBitmap);

                SIZE size = new SIZE { cx = w, cy = h };
                POINT pointSource = new POINT { X = 0, Y = 0 };
                POINT topPos = new POINT { X = this.Left, Y = this.Top };
                BLENDFUNCTION blend = new BLENDFUNCTION {
                    BlendOp = 0,
                    BlendFlags = 0,
                    SourceConstantAlpha = this.alphaByte,
                    AlphaFormat = 1
                };

                UpdateLayeredWindow(hwnd, screenDc, ref topPos, ref size, memDc, ref pointSource, 0, ref blend, 2);
            } finally {
                if (oldBitmap != IntPtr.Zero) SelectObject(memDc, oldBitmap);
                if (hBitmap != IntPtr.Zero) DeleteObject(hBitmap);
                DeleteDC(memDc);
                ReleaseDC(IntPtr.Zero, screenDc);
            }
        }
    }

    public void SetMuteVisual(int state) {
        if (this.IsDisposed || this.Disposing) return;
        bool needRedraw = false;
        bool needTopMost = false;

        if (!this.Visible) {
            this.Show();
            needRedraw = true;
            needTopMost = true;
        }

        Point prevLoc = this.Location;
        UpdatePosition();
        if (this.Location != prevLoc) needRedraw = true;

        Color next = (state == 1) ? Color.FromArgb(231, 76, 60) : ((state == 0) ? Color.FromArgb(46, 204, 113) : Color.Gray);
        if (next != dotColor) {
            if (hasInitialColor && rippleEnabled && state != -1) {
                if (pulses.Count >= 4) pulses.RemoveAt(0);
                pulses.Add(new RipplePulse { StartTicks = DateTime.UtcNow.Ticks, WaveColor = next });
                if (!animTimer.Enabled) animTimer.Start();
            }
            dotColor = next;
            hasInitialColor = true;
            needRedraw = true;
            needTopMost = true;
        }

        if (needRedraw) {
            RenderAlphaBitmap();
        }

        topMostTick++;
        if (needTopMost || topMostTick >= 5) {
            topMostTick = 0;
            if (this.IsHandleCreated) {
                SetWindowPos(this.Handle, new IntPtr(-1), 0, 0, 0, 0, 0x0013);
            }
        }
    }

    protected override void Dispose(bool disposing) {
        if (disposing && animTimer != null) {
            animTimer.Stop();
            animTimer.Dispose();
            animTimer = null;
        }
        base.Dispose(disposing);
    }
}

public static class TrayIconFactory {
    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool DestroyIcon(IntPtr hIcon);

    public static void SetNotifyIcon(NotifyIcon ni, Bitmap bmp) {
        if (ni == null || bmp == null) return;
        IntPtr hIcon = bmp.GetHicon();
        try {
            using (Icon tmp = Icon.FromHandle(hIcon)) {
                Icon old = ni.Icon;
                ni.Icon = (Icon)tmp.Clone();
                if (old != null) old.Dispose();
            }
        } finally {
            DestroyIcon(hIcon);
        }
    }

    public static void UpdateMicIcon(NotifyIcon ni, int muteState) {
        using (Bitmap bmp = new Bitmap(32, 32, PixelFormat.Format32bppArgb)) {
            using (Graphics g = Graphics.FromImage(bmp)) {
                g.Clear(Color.Transparent);
                g.SmoothingMode = SmoothingMode.AntiAlias;
                Color fill = (muteState == 1) ? Color.FromArgb(231, 76, 60) : ((muteState == 0) ? Color.FromArgb(46, 204, 113) : Color.Gray);
                using (SolidBrush b = new SolidBrush(fill)) {
                    g.FillEllipse(b, 4, 4, 24, 24);
                }
                using (Pen p = new Pen(Color.FromArgb(160, 20, 20, 20), 2f)) {
                    g.DrawEllipse(p, 4, 4, 24, 24);
                }
            }
            SetNotifyIcon(ni, bmp);
        }
    }

    public static void UpdateBatteryIcon(NotifyIcon ni, int pct, int lowThreshold) {
        using (Bitmap bmp = new Bitmap(32, 32, PixelFormat.Format32bppArgb)) {
            using (Graphics g = Graphics.FromImage(bmp)) {
                g.Clear(Color.Transparent);
                g.SmoothingMode = SmoothingMode.None;

                using (SolidBrush whiteBrush = new SolidBrush(Color.White)) {
                    g.FillRectangle(whiteBrush, 12, 2, 8, 3);
                }
                using (Pen whitePen = new Pen(Color.White, 2f)) {
                    g.DrawRectangle(whitePen, 8, 5, 16, 24);
                }

                if (pct >= 0) {
                    int clamped = Math.Max(0, Math.Min(100, pct));
                    int maxFillH = 20;
                    int fillH = (int)Math.Round(maxFillH * (clamped / 100.0));
                    if (clamped > 0 && fillH < 2) fillH = 2;
                    if (fillH > 0) {
                        Color fillColor = (clamped <= lowThreshold) ? Color.FromArgb(231, 76, 60) : Color.White;
                        using (SolidBrush fb = new SolidBrush(fillColor)) {
                            g.FillRectangle(fb, 10, 27 - fillH, 12, fillH);
                        }
                    }
                }
            }
            SetNotifyIcon(ni, bmp);
        }
    }
}

public class HyperXStatus {
    [StructLayout(LayoutKind.Sequential)]
    public struct OVERLAPPED {
        public IntPtr Internal; public IntPtr InternalHigh;
        public int Offset; public int OffsetHigh; public IntPtr hEvent;
    }

    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Auto)]
    public static extern SafeFileHandle CreateFile(string lpFileName, uint dwDesiredAccess, uint dwShareMode, IntPtr lpSecurityAttributes, uint dwCreationDisposition, uint dwFlagsAndAttributes, IntPtr hTemplateFile);

    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern bool WriteFile(SafeFileHandle hFile, IntPtr lpBuffer, uint nNumberOfBytesToWrite, out uint lpNumberOfBytesWritten, IntPtr lpOverlapped);

    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern bool ReadFile(SafeFileHandle hFile, IntPtr lpBuffer, uint nNumberOfBytesToRead, out uint lpNumberOfBytesRead, IntPtr lpOverlapped);

    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern bool GetOverlappedResult(SafeFileHandle hFile, IntPtr lpOverlapped, out uint lpNumberOfBytesTransferred, bool bWait);

    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern bool CancelIoEx(SafeFileHandle hFile, IntPtr lpOverlapped);

    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern IntPtr CreateEvent(IntPtr lpEventAttributes, bool bManualReset, bool bInitialState, string lpName);

    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern bool ResetEvent(IntPtr hEvent);

    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern uint WaitForSingleObject(IntPtr hHandle, uint dwMilliseconds);

    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern bool CloseHandle(IntPtr hObject);

    public static bool CanOpenHidPath(string path) {
        if (string.IsNullOrEmpty(path)) return false;
        using (SafeFileHandle h = CreateFile(path, 0xC0000000, 3, IntPtr.Zero, 3, 0x40000000, IntPtr.Zero)) {
            return !h.IsInvalid;
        }
    }

    static bool SendQuery(SafeFileHandle h, byte op, byte[] inBuf) {
        byte[] outBuf = new byte[64];
        outBuf[0] = 0x0C; outBuf[1] = 0x02; outBuf[2] = 0x03;
        outBuf[3] = 0x01; outBuf[4] = 0x00; outBuf[5] = op;

        GCHandle gOut = new GCHandle();
        GCHandle gIn = new GCHandle();
        IntPtr pOvW = IntPtr.Zero;
        IntPtr pOvR = IntPtr.Zero;
        IntPtr evW = IntPtr.Zero;
        IntPtr evR = IntPtr.Zero;

        try {
            gOut = GCHandle.Alloc(outBuf, GCHandleType.Pinned);
            gIn = GCHandle.Alloc(inBuf, GCHandleType.Pinned);
            pOvW = Marshal.AllocHGlobal(Marshal.SizeOf(typeof(OVERLAPPED)));
            pOvR = Marshal.AllocHGlobal(Marshal.SizeOf(typeof(OVERLAPPED)));
            evW = CreateEvent(IntPtr.Zero, true, false, null);
            evR = CreateEvent(IntPtr.Zero, true, false, null);
            if (evW == IntPtr.Zero || evR == IntPtr.Zero) return false;

            OVERLAPPED ovW = new OVERLAPPED { hEvent = evW };
            Marshal.StructureToPtr(ovW, pOvW, false);
            uint written;
            bool wOk = WriteFile(h, gOut.AddrOfPinnedObject(), 64, out written, pOvW);
            int wErr = Marshal.GetLastWin32Error();
            if (!wOk && wErr == 997) {
                if (WaitForSingleObject(evW, 200) == 0) wOk = GetOverlappedResult(h, pOvW, out written, false);
                else { CancelIoEx(h, pOvW); GetOverlappedResult(h, pOvW, out written, true); }
            }
            if (!wOk) return false;

            for (int attempt = 0; attempt < 3; attempt++) {
                ResetEvent(evR);
                Array.Clear(inBuf, 0, inBuf.Length);
                OVERLAPPED ovR = new OVERLAPPED { hEvent = evR };
                Marshal.StructureToPtr(ovR, pOvR, false);
                uint read;
                bool rOk = ReadFile(h, gIn.AddrOfPinnedObject(), 64, out read, pOvR);
                int rErr = Marshal.GetLastWin32Error();

                if (!rOk) {
                    if (rErr == 997) {
                        uint waitMs = (attempt == 0) ? 280u : 50u;
                        if (WaitForSingleObject(evR, waitMs) == 0) {
                            rOk = GetOverlappedResult(h, pOvR, out read, false);
                        } else {
                            CancelIoEx(h, pOvR);
                            GetOverlappedResult(h, pOvR, out read, true);
                            return false;
                        }
                    }
                    if (!rOk) return false;
                }

                if (inBuf[0] == 0x0C && inBuf[1] == 0x02 && inBuf[5] == op) {
                    return true;
                }
            }
            return false;
        } finally {
            if (evW != IntPtr.Zero) CloseHandle(evW);
            if (evR != IntPtr.Zero) CloseHandle(evR);
            if (pOvW != IntPtr.Zero) Marshal.FreeHGlobal(pOvW);
            if (pOvR != IntPtr.Zero) Marshal.FreeHGlobal(pOvR);
            if (gOut.IsAllocated) gOut.Free();
            if (gIn.IsAllocated) gIn.Free();
        }
    }

    public static int[] PollDongle(string path, bool checkMute, bool checkBattery) {
        int[] res = new int[] { -3, -1 };
        if (string.IsNullOrEmpty(path)) return res;

        using (SafeFileHandle h = CreateFile(path, 0xC0000000, 3, IntPtr.Zero, 3, 0x40000000, IntPtr.Zero)) {
            if (h.IsInvalid) return res;

            byte[] inBuf = new byte[64];
            if (!SendQuery(h, 0x02, inBuf)) { res[0] = -1; return res; }
            if (inBuf[6] == 0x00) { res[0] = 0; return res; }

            if (checkMute) {
                Thread.Sleep(15);
                if (!SendQuery(h, 0x04, inBuf)) { res[0] = -2; return res; }
                if (inBuf[6] == 0x01) res[0] = 2;
                else if (inBuf[6] == 0x00) res[0] = 1;
                else { res[0] = -2; return res; }
            } else {
                res[0] = 1;
            }

            if (checkBattery) {
                Thread.Sleep(15);
                if (SendQuery(h, 0x06, inBuf)) {
                    int pct = inBuf[6];
                    if (pct >= 0 && pct <= 100) res[1] = pct;
                }
            }
            return res;
        }
    }

    [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")]
    class MMDeviceEnumerator {}

    [Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IMMDeviceEnumerator {
        [PreserveSig]
        int EnumAudioEndpoints(int dataFlow, int dwStateMask, out IMMDeviceCollection ppDevices);
        [PreserveSig]
        int GetDefaultAudioEndpoint(int dataFlow, int role, out IMMDevice ppDevice);
        [PreserveSig]
        int GetDevice([MarshalAs(UnmanagedType.LPWStr)] string pwstrId, out IMMDevice ppDevice);
    }

    [Guid("0BD7A1BE-7A1A-44DB-8397-CC5392387B5E"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IMMDeviceCollection {
        [PreserveSig]
        int GetCount(out uint pcDevices);
        [PreserveSig]
        int Item(uint nDevice, out IMMDevice ppDevice);
    }

    [Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IMMDevice {
        [PreserveSig]
        int Activate(ref Guid iid, int dwClsCtx, IntPtr pActivationParams, [MarshalAs(UnmanagedType.IUnknown)] out object ppInterface);
        int NotImpl1();
        [PreserveSig]
        int GetId([MarshalAs(UnmanagedType.LPWStr)] out string ppstrId);
    }

    [Guid("5CDF2C82-841E-4546-9722-0CF74078229A"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IAudioEndpointVolume {
        int NotImpl0(); int NotImpl1(); int NotImpl2(); int NotImpl3();
        int NotImpl4(); int NotImpl5(); int NotImpl6(); int NotImpl7();
        int NotImpl8(); int NotImpl9(); int NotImpl10();
        [PreserveSig]
        int SetMute([MarshalAs(UnmanagedType.Bool)] bool bMute, ref Guid pguidEventContext);
        [PreserveSig]
        int GetMute([MarshalAs(UnmanagedType.Bool)] out bool pbMute);
    }

    private static void SafeRelease(object obj) {
        if (obj != null) {
            try { Marshal.ReleaseComObject(obj); } catch {}
        }
    }

    private static IMMDeviceEnumerator cachedEnumerator = null;
    private static IMMDeviceEnumerator GetEnumerator(bool forceReset) {
        if (forceReset && cachedEnumerator != null) {
            SafeRelease(cachedEnumerator);
            cachedEnumerator = null;
        }
        if (cachedEnumerator == null) {
            cachedEnumerator = (IMMDeviceEnumerator)(new MMDeviceEnumerator());
        }
        return cachedEnumerator;
    }

    public static void Cleanup() {
        SafeRelease(cachedEnumerator);
        cachedEnumerator = null;
    }

    static string GetEndpointByRole(IMMDeviceEnumerator enumerator, int dataFlow, int role, out int hr) {
        IMMDevice device = null;
        hr = 0;
        try {
            hr = enumerator.GetDefaultAudioEndpoint(dataFlow, role, out device);
            if (hr == 0 && device != null) {
                string id;
                hr = device.GetId(out id);
                if (hr == 0) return id;
            }
        } catch { hr = -1; }
        finally {
            SafeRelease(device);
        }
        return "";
    }

    public static string GetDefaultRenderEndpointId() {
        for (int pass = 0; pass < 2; pass++) {
            try {
                IMMDeviceEnumerator enumerator = GetEnumerator(pass == 1);
                int hr;
                string id = GetEndpointByRole(enumerator, 0, 0, out hr);
                if ((hr == unchecked((int)0x800706BA) || hr == unchecked((int)0x80010108)) && pass == 0) continue;
                return id;
            } catch {
                GetEnumerator(true);
            }
        }
        return "";
    }

    public static string[] GetActiveCaptureDeviceIds() {
        for (int pass = 0; pass < 2; pass++) {
            IMMDeviceCollection col = null;
            try {
                IMMDeviceEnumerator enumerator = GetEnumerator(pass == 1);
                int hr = enumerator.EnumAudioEndpoints(1, 1, out col);
                if ((hr == unchecked((int)0x800706BA) || hr == unchecked((int)0x80010108)) && pass == 0) continue;
                if (hr == 0 && col != null) {
                    uint count;
                    if (col.GetCount(out count) == 0) {
                        var list = new System.Collections.Generic.List<string>();
                        for (uint i = 0; i < count; i++) {
                            IMMDevice dev = null;
                            try {
                                if (col.Item(i, out dev) == 0 && dev != null) {
                                    string id;
                                    if (dev.GetId(out id) == 0 && !string.IsNullOrEmpty(id)) list.Add(id);
                                }
                            } finally { SafeRelease(dev); }
                        }
                        return list.ToArray();
                    }
                }
                break;
            } catch {
                GetEnumerator(true);
            } finally {
                SafeRelease(col);
            }
        }
        return new string[0];
    }

    public static string[] GetDefaultCaptureDeviceIds() {
        for (int pass = 0; pass < 2; pass++) {
            try {
                IMMDeviceEnumerator enumerator = GetEnumerator(pass == 1);
                int hr1, hr2;
                string consoleId = GetEndpointByRole(enumerator, 1, 0, out hr1);
                string commId = GetEndpointByRole(enumerator, 1, 2, out hr2);
                if ((hr1 == unchecked((int)0x800706BA) || hr1 == unchecked((int)0x80010108)) && pass == 0) continue;

                bool hasConsole = !string.IsNullOrEmpty(consoleId);
                bool hasComm = !string.IsNullOrEmpty(commId);

                if (hasConsole && hasComm && commId != consoleId) {
                    return new string[] { consoleId, commId };
                }
                if (hasConsole) return new string[] { consoleId };
                if (hasComm) return new string[] { commId };
                break;
            } catch {
                GetEnumerator(true);
            }
        }
        return new string[0];
    }

    public static void SetEndpointMute(string endpointId, bool mute) {
        if (string.IsNullOrEmpty(endpointId)) return;
        for (int pass = 0; pass < 2; pass++) {
            IMMDevice device = null;
            object epvObj = null;
            try {
                IMMDeviceEnumerator enumerator = GetEnumerator(pass == 1);
                int hr = enumerator.GetDevice(endpointId, out device);
                if ((hr == unchecked((int)0x800706BA) || hr == unchecked((int)0x80010108)) && pass == 0) continue;
                if (hr == 0 && device != null) {
                    Guid iid = new Guid("5CDF2C82-841E-4546-9722-0CF74078229A");
                    if (device.Activate(ref iid, 23, IntPtr.Zero, out epvObj) == 0 && epvObj != null) {
                        IAudioEndpointVolume epv = (IAudioEndpointVolume)epvObj;
                        Guid ctx = Guid.Empty;
                        epv.SetMute(mute, ref ctx);
                    }
                }
                break;
            } catch {
                GetEnumerator(true);
            }
            finally {
                SafeRelease(epvObj);
                SafeRelease(device);
            }
        }
    }

    static int ReadMuteForRole(IMMDeviceEnumerator enumerator, int role, out int hr) {
        IMMDevice device = null;
        object epvObj = null;
        hr = 0;
        try {
            hr = enumerator.GetDefaultAudioEndpoint(1, role, out device);
            if (hr == 0 && device != null) {
                Guid iid = new Guid("5CDF2C82-841E-4546-9722-0CF74078229A");
                hr = device.Activate(ref iid, 23, IntPtr.Zero, out epvObj);
                if (hr == 0 && epvObj != null) {
                    IAudioEndpointVolume epv = (IAudioEndpointVolume)epvObj;
                    bool muted;
                    hr = epv.GetMute(out muted);
                    if (hr == 0) return muted ? 1 : 0;
                }
            }
        } catch { hr = -1; }
        finally {
            SafeRelease(epvObj);
            SafeRelease(device);
        }
        return -1;
    }

    public static int GetActualMicMuteState() {
        for (int pass = 0; pass < 2; pass++) {
            try {
                IMMDeviceEnumerator enumerator = GetEnumerator(pass == 1);
                int hr1, hr2;
                int res = ReadMuteForRole(enumerator, 0, out hr1);
                if (res != -1) return res;
                res = ReadMuteForRole(enumerator, 2, out hr2);
                if (res != -1) return res;
                if ((hr1 == unchecked((int)0x800706BA) || hr1 == unchecked((int)0x80010108)) && pass == 0) continue;
                break;
            } catch {
                GetEnumerator(true);
            }
        }
        return -1;
    }
}
