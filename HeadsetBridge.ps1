# ==============================================================================
# SINGLE INSTANCE GUARD
# ==============================================================================
$appMutex = New-Object System.Threading.Mutex($false, "Local\HeadsetBridge_SingleInstance_Mutex")
$hasMutex = $false
try {
    $hasMutex = $appMutex.WaitOne(500, $false)
} catch [System.Threading.AbandonedMutexException] {
    $hasMutex = $true
}
if (-not $hasMutex) {
    if ($null -ne $appMutex) { $appMutex.Dispose() }
    exit 0
}

# === PATHS ===
$svvPath    = Join-Path $PSScriptRoot "SoundVolumeView.exe"
$configPath = Join-Path $PSScriptRoot "config.json"

if (-not (Test-Path $svvPath)) {
    try { $appMutex.ReleaseMutex() } catch {}
    $appMutex.Dispose()
    exit 1
}

# ==============================================================================
# CONFIGURATION (Auto-generate & Hot-Reload config.json)
# ==============================================================================
$wSpeakers = -join ([char[]](0x0414,0x0438,0x043D,0x0430,0x043C,0x0438,0x043A,0x0438))
$wMic      = -join ([char[]](0x041C,0x0438,0x043A,0x0440,0x043E,0x0444,0x043E,0x043D))

$defaultConfig = [ordered]@{
    connectOutputSwitch     = $true
    disconnectOutputSwitch  = $true
    connectMicSwitch        = $true
    disconnectMicSwitch     = $true
    switchMicButton         = $true
    syncHardwareMute        = $true
    showNotifications       = $true
    showMicIndicator        = $true
    indicatorRipple         = $true
    indicatorAnchor         = "TopRight"
    indicatorOffsetX        = 12
    indicatorOffsetY        = 12
    indicatorSize           = 16
    indicatorOpacity        = 0.95
    lowBatteryWarning       = $true
    lowBatteryThreshold     = 15
    batteryCheckIntervalSec = 300
    headsetOutId            = "HyperX Cloud III S Wireless\Device\$wSpeakers\Render"
    speakersOutId           = "Realtek(R) Audio\Device\$wSpeakers\Render"
    headsetMicId            = "HyperX Cloud III S Wireless\Device\$wMic\Capture"
    defaultMicId            = "5- USB PnP Audio Device\Device\$wMic\Capture"
}

function Save-ConfigFile([System.Collections.IDictionary]$cfgData) {
    try {
        $json = $cfgData | ConvertTo-Json -Depth 3
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText($configPath, $json, $utf8NoBom)
    } catch {}
}

$script:lastConfigWriteUtc = [DateTime]::MinValue
$script:winFormsLoaded     = $false
$notify                    = $null
$hideTrayAt                = [DateTime]::MaxValue
$indicator                 = $null
function Sync-Config([bool]$isBoot) {
    if (-not (Test-Path $configPath)) {
        if ($isBoot) {
            $initCfg = [ordered]@{}
            foreach ($k in $defaultConfig.Keys) { $initCfg[$k] = $defaultConfig[$k] }
            Save-ConfigFile $initCfg
        } else {
            return $false
        }
    }

    $writeUtc = [System.IO.File]::GetLastWriteTimeUtc($configPath)
    if (-not $isBoot -and $writeUtc -eq $script:lastConfigWriteUtc) { return $false }

    $cfg = [ordered]@{}
    foreach ($k in $defaultConfig.Keys) { $cfg[$k] = $defaultConfig[$k] }

    try {
        $rawJson = [System.IO.File]::ReadAllText($configPath, [System.Text.Encoding]::UTF8)
        $loaded = $rawJson | ConvertFrom-Json
        foreach ($k in $defaultConfig.Keys) {
            $prop = $loaded.PSObject.Properties[$k]
            if ($null -ne $prop) { $cfg[$k] = $prop.Value }
        }
        $script:lastConfigWriteUtc = $writeUtc
    } catch {
        if (-not $isBoot) { return $false }
    }

    $script:connectOutputSwitch     = [bool]$cfg.connectOutputSwitch
    $script:disconnectOutputSwitch  = [bool]$cfg.disconnectOutputSwitch
    $script:connectMicSwitch        = [bool]$cfg.connectMicSwitch
    $script:disconnectMicSwitch     = [bool]$cfg.disconnectMicSwitch
    $script:switchMicButton         = [bool]$cfg.switchMicButton
    $script:syncHardwareMute        = [bool]$cfg.syncHardwareMute
    $script:showNotifications       = [bool]$cfg.showNotifications
    $script:showMicIndicator        = [bool]$cfg.showMicIndicator
    $script:indicatorRipple         = [bool]$cfg.indicatorRipple
    $script:indicatorAnchor         = [string]$cfg.indicatorAnchor
    $script:indicatorOffsetX        = [int]$cfg.indicatorOffsetX
    $script:indicatorOffsetY        = [int]$cfg.indicatorOffsetY
    $script:indicatorSize           = [int]$cfg.indicatorSize
    $script:indicatorOpacity        = [Math]::Max(0.1, [Math]::Min(1.0, [double]$cfg.indicatorOpacity))
    $script:lowBatteryWarning       = [bool]$cfg.lowBatteryWarning
    $script:lowBatteryThreshold     = [int]$cfg.lowBatteryThreshold
    $script:batteryCheckIntervalSec = [Math]::Max(30, [int]$cfg.batteryCheckIntervalSec)
    $script:headsetOutId            = [string]$cfg.headsetOutId
    $script:speakersOutId           = [string]$cfg.speakersOutId
    $script:headsetMicId            = [string]$cfg.headsetMicId
    $script:defaultMicId            = [string]$cfg.defaultMicId

    if (($script:showNotifications -or $script:showMicIndicator) -and -not $script:winFormsLoaded) {
        Add-Type -AssemblyName System.Windows.Forms
        Add-Type -AssemblyName System.Drawing
        $script:winFormsLoaded = $true
    }

    if ($script:showNotifications) {
        if ($null -eq $script:notify) {
            $script:notify = New-Object System.Windows.Forms.NotifyIcon
            $script:notify.Icon = [System.Drawing.SystemIcons]::Information
            $script:notify.Visible = $false
        }
    } elseif ($null -ne $script:notify) {
        $script:notify.Visible = $false
        $script:notify.Dispose()
        $script:notify = $null
        $script:hideTrayAt = [DateTime]::MaxValue
    }

    return $true
}

[void](Sync-Config $true)
function Show-Popup([string]$title, [string]$text) {
    if (-not $showNotifications -or $null -eq $notify) { return }
    try {
        $notify.BalloonTipTitle = $title
        $notify.BalloonTipText = $text
        $notify.Visible = $true
        $notify.ShowBalloonTip(2500)
        [System.Windows.Forms.Application]::DoEvents()
        $script:hideTrayAt = (Get-Date).AddSeconds(3)
    } catch {
        try { $notify.Visible = $false } catch {}
        $script:hideTrayAt = [DateTime]::MaxValue
    }
}

function Set-DefaultAudioDevice([string]$deviceId) {
    if ([string]::IsNullOrWhiteSpace($deviceId)) { return }
    try {
        $p = Start-Process -FilePath $svvPath -ArgumentList "/SetDefault `"$deviceId`" all" -NoNewWindow -PassThru
        if ($null -ne $p) {
            [void]$p.WaitForExit(500)
            $p.Dispose()
        }
    } catch {}
}

$script:adapterNameCache = @{}
function Get-CaptureDeviceAdapterName([string]$endpointId) {
    if ([string]::IsNullOrWhiteSpace($endpointId)) { return "" }
    if ($script:adapterNameCache.ContainsKey($endpointId)) {
        return $script:adapterNameCache[$endpointId]
    }
    if ($endpointId -match "\}\.\{([0-9a-fA-F\-]+)\}$") {
        $guid = "{$($matches[1])}"
        $regPath = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\Capture\$guid\Properties"
        if (Test-Path $regPath) {
            $props = Get-ItemProperty -Path $regPath -ErrorAction SilentlyContinue
            if ($null -ne $props) {
                $p1 = $props.PSObject.Properties["{b3f8fa53-0004-438e-9003-51a46e139bfc},6"]
                $name = if ($null -ne $p1) { [string]$p1.Value } else { "" }
                if ([string]::IsNullOrWhiteSpace($name)) {
                    $p2 = $props.PSObject.Properties["{a45c254e-df1c-4efd-8020-67d146a850e0},14"]
                    $name = if ($null -ne $p2) { [string]$p2.Value } else { "" }
                }
                if (-not [string]::IsNullOrWhiteSpace($name)) {
                    if ($script:adapterNameCache.Count -ge 32) { $script:adapterNameCache.Clear() }
                    $script:adapterNameCache[$endpointId] = $name
                }
                return $name
            }
        }
    }
    return ""
}

function Get-FriendlyMicLabel([string]$endpointId) {
    $adapter = Get-CaptureDeviceAdapterName $endpointId
    if ($adapter -like "*HyperX Cloud III S*") { return "Headset mic" }
    if ($adapter -like "*USB PnP Audio*") { return "Default PC mic" }
    if (-not [string]::IsNullOrWhiteSpace($adapter)) { return "$adapter mic" }
    return "Active mic"
}

function Get-CombinedMicLabel([string[]]$endpointIds) {
    $labels = @()
    foreach ($id in $endpointIds) {
        $lbl = Get-FriendlyMicLabel $id
        if ($labels -notcontains $lbl) { $labels += $lbl }
    }
    if ($labels.Count -eq 0) { return "Active mic" }
    return ($labels -join " & ")
}

function Get-HeadsetCaptureEndpointId {
    if ([string]::IsNullOrWhiteSpace($headsetMicId)) { return "" }
    $ids = @([HyperXStatus]::GetActiveCaptureDeviceIds())
    $headsetPrefix = ($headsetMicId -split "\\")[0]
    foreach ($id in $ids) {
        if ($id -ieq $headsetMicId) { return $id }
        $adapter = Get-CaptureDeviceAdapterName $id
        if ($adapter -ilike "*HyperX Cloud III S*") { return $id }
        if (-not [string]::IsNullOrWhiteSpace($headsetPrefix) -and $adapter -ilike "*$headsetPrefix*") { return $id }
    }
    return ""
}

function Test-IsHeadsetMicActive {
    $hsId = Get-HeadsetCaptureEndpointId
    if ([string]::IsNullOrEmpty($hsId)) { return $false }
    $defaultIds = @([HyperXStatus]::GetDefaultCaptureDeviceIds())
    return ($defaultIds -contains $hsId)
}
# === NATIVE HID, CORE AUDIO & OVERLAY ===
$hidCode = @"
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
        this.anchorSetting = anchor ?? "TopRight";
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

    // Returns: [0] = state (-3..2), [1] = battery % (0..100 or -1 if not queried/unavailable)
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

    static string GetEndpointByRole(IMMDeviceEnumerator enumerator, int role, out int hr) {
        IMMDevice device = null;
        hr = 0;
        try {
            hr = enumerator.GetDefaultAudioEndpoint(1, role, out device);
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
                string consoleId = GetEndpointByRole(enumerator, 0, out hr1);
                string commId = GetEndpointByRole(enumerator, 2, out hr2);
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
"@
function Update-IndicatorInstance([bool]$forceRecreate) {
    if ($script:showMicIndicator) {
        if ($forceRecreate -and $null -ne $script:indicator) {
            if (-not $script:indicator.IsDisposed) { $script:indicator.Close(); $script:indicator.Dispose() }
            $script:indicator = $null
        }
        if ($null -eq $script:indicator) {
            $script:indicator = New-Object MicIndicatorForm($script:indicatorAnchor, $script:indicatorOffsetX, $script:indicatorOffsetY, $script:indicatorSize, $script:indicatorOpacity, $script:indicatorRipple)
            $script:indicator.SetMuteVisual([HyperXStatus]::GetActualMicMuteState())
            [System.Windows.Forms.Application]::DoEvents()
        }
    } elseif ($null -ne $script:indicator) {
        if (-not $script:indicator.IsDisposed) { $script:indicator.Close(); $script:indicator.Dispose() }
        $script:indicator = $null
    }
}

$donglePath = $null
$dongleEverFound = $false
$nextDongleSearchTime = [DateTime]::MinValue
$lastConnected = $null
$cleanOffStreak = 0
$usbLostStreak = 0

$prevHwMuteState = $null
$lastMuteToggleTime = [DateTime]::MinValue
$lastAppliedMuteState = $null
$lastActiveCaptureIds = @()
$ignoreHwMuteUntil = [DateTime]::MinValue
$pendingHsResync = $false

$nextBatteryCheckTime = [DateTime]::MinValue
$lastLowBatAlertTime  = [DateTime]::MinValue

try {
    if (-not ([System.Management.Automation.PSTypeName]'HyperXStatus').Type) {
        Add-Type -TypeDefinition $hidCode -ReferencedAssemblies System.Windows.Forms, System.Drawing
    }
    [HyperXStatus]::Cleanup()
    Update-IndicatorInstance $false

    while ($true) {
        try {
            $now = Get-Date
            $prevHsOut = $headsetOutId; $prevSpkOut = $speakersOutId
            $prevHsMic = $headsetMicId; $prevDefMic = $defaultMicId

            if (Sync-Config $false) {
                Update-IndicatorInstance $true
                if ($lowBatteryWarning) { $nextBatteryCheckTime = $now.AddSeconds(2) }

                # Apply changed device IDs immediately for current connection state
                if ($lastConnected -eq $true) {
                    if ($connectOutputSwitch -and $headsetOutId -ne $prevHsOut) { Set-DefaultAudioDevice $headsetOutId }
                    if ($connectMicSwitch -and $headsetMicId -ne $prevHsMic) { Set-DefaultAudioDevice $headsetMicId }
                } elseif ($lastConnected -eq $false) {
                    if ($disconnectOutputSwitch -and $speakersOutId -ne $prevSpkOut) { Set-DefaultAudioDevice $speakersOutId }
                    if ($disconnectMicSwitch -and $defaultMicId -ne $prevDefMic) { Set-DefaultAudioDevice $defaultMicId }
                }
            }

            if ($null -ne $notify -and $notify.Visible -and $now -ge $hideTrayAt) {
                $notify.BalloonTipText = ""
                $notify.Visible = $false
                [System.Windows.Forms.Application]::DoEvents()
                $hideTrayAt = [DateTime]::MaxValue
            }

            if (-not $donglePath -and $now -ge $nextDongleSearchTime) {
                $dev = Get-PnpDevice -Class HIDClass -Status OK -ErrorAction SilentlyContinue |
                       Where-Object { $_.InstanceId -like "HID\VID_03F0&PID_06BE*COL05*" } |
                       Select-Object -First 1
                if ($dev) {
                    $donglePath = "\\?\" + ($dev.InstanceId -replace "\\", "#") + "#{4d1e55b2-f16f-11cf-88cb-001111000030}"
                    $dongleEverFound = $true
                } else {
                    $nextDongleSearchTime = $now.AddMilliseconds(2000)
                }
            }

            $checkMute = ($switchMicButton -or $syncHardwareMute)
            $doBatCheck = ($lowBatteryWarning -and $lastConnected -eq $true -and $now -ge $nextBatteryCheckTime)
            $poll = [HyperXStatus]::PollDongle($donglePath, $checkMute, $doBatCheck)
            $state = $poll[0]
            $batLevel = $poll[1]

            $targetConnected = $lastConnected
            $desiredWindowsMute = $lastAppliedMuteState
            $buttonDoublePressed = $false
            $hwMuteChanged = $false

            if ($state -eq 0) {
                $usbLostStreak = 0
                $cleanOffStreak++
                if ($cleanOffStreak -ge 2) {
                    $targetConnected = $false
                    $prevHwMuteState = $null
                    $lastMuteToggleTime = [DateTime]::MinValue
                    $desiredWindowsMute = $false
                    $ignoreHwMuteUntil = [DateTime]::MinValue
                    $pendingHsResync = $false
                }
            } elseif ($state -eq -3 -or $state -eq -1) {
                if ($state -eq -3) {
                    $donglePath = $null
                    $nextDongleSearchTime = $now.AddMilliseconds(1500)
                }
                $cleanOffStreak = 0
                $usbLostStreak++
                $neededUsbStreak = if ($null -eq $lastConnected) { if ($dongleEverFound) { 2 } else { 4 } } else { 8 }
                if ($usbLostStreak -ge $neededUsbStreak) {
                    $targetConnected = $false
                    $prevHwMuteState = $null
                    $lastMuteToggleTime = [DateTime]::MinValue
                    $desiredWindowsMute = $false
                    $ignoreHwMuteUntil = [DateTime]::MinValue
                    $pendingHsResync = $false
                }
            } elseif ($state -eq -2) {
                # Transient mic query timeout: keep current states
            } else {
                $cleanOffStreak = 0
                $usbLostStreak = 0
                $targetConnected = $true
                $isEchoFromUsb = ($now -lt $ignoreHwMuteUntil)

                if ($isEchoFromUsb) {
                    $prevHwMuteState = $state
                } else {
                    # Check if headset missed a fast double-click from Windows UI
                    if ($pendingHsResync -and $null -ne $lastAppliedMuteState -and (($state -eq 2) -ne $lastAppliedMuteState)) {
                        $hsCapId = Get-HeadsetCaptureEndpointId
                        if (-not [string]::IsNullOrEmpty($hsCapId)) {
                            [HyperXStatus]::SetEndpointMute($hsCapId, [bool]$lastAppliedMuteState)
                        }
                        $ignoreHwMuteUntil = $now.AddMilliseconds(1200)
                        $pendingHsResync = $false
                        $prevHwMuteState = $state
                    } else {
                        $pendingHsResync = $false
                        $hwMuteChanged = ($null -ne $prevHwMuteState -and $state -ne $prevHwMuteState)
                        if ($null -eq $prevHwMuteState -or $hwMuteChanged) {
                            $desiredWindowsMute = ($state -eq 2)
                        }

                        if ($switchMicButton -and $hwMuteChanged) {
                            $deltaMs = ($now - $lastMuteToggleTime).TotalMilliseconds
                            if ($deltaMs -ge 0 -and $deltaMs -le 2000) {
                                $buttonDoublePressed = $true
                                $lastMuteToggleTime = [DateTime]::MinValue
                            } else {
                                $lastMuteToggleTime = $now
                            }
                        }
                        $prevHwMuteState = $state
                    }
                }
            }
            $isInitialBoot = ($null -eq $lastConnected)
            $msgs = @()

            # 1. Connection state & Playback Output switching
            $connectionChanged = ($null -ne $targetConnected -and $targetConnected -ne $lastConnected)
            if ($connectionChanged) {
                $lastConnected = $targetConnected
                $lastMuteToggleTime = [DateTime]::MinValue
                if ($targetConnected) {
                    Start-Sleep -Milliseconds 250
                    $nextBatteryCheckTime = (Get-Date).AddSeconds(5)
                } else {
                    $lastLowBatAlertTime = [DateTime]::MinValue
                }
                if (-not $isInitialBoot -or $targetConnected) {
                    $msgs += if ($targetConnected) { "Headset connected" } else { "Headset disconnected" }
                }

                if ($targetConnected -and $connectOutputSwitch) {
                    Set-DefaultAudioDevice $headsetOutId
                } elseif (-not $targetConnected -and $disconnectOutputSwitch) {
                    Set-DefaultAudioDevice $speakersOutId
                }
            }

            # 2. Microphone switching (Connect, Disconnect, or independent Double-Press)
            $micAction = $null
            if ($connectionChanged) {
                if ($targetConnected -and $connectMicSwitch) {
                    $micAction = "headset"
                } elseif (-not $targetConnected -and $disconnectMicSwitch) {
                    $micAction = "default"
                }
            }
            if ($buttonDoublePressed -and $switchMicButton) {
                $currentlyHeadset = if ($null -ne $micAction) { ($micAction -eq "headset") } else { Test-IsHeadsetMicActive }
                $micAction = if ($currentlyHeadset) { "default" } else { "headset" }
            }

            if ($null -ne $micAction) {
                $useHeadset = ($micAction -eq "headset")
                $micId = if ($useHeadset) { $headsetMicId } else { $defaultMicId }
                if (-not [string]::IsNullOrWhiteSpace($micId)) {
                    Set-DefaultAudioDevice $micId
                    for ($w = 0; $w -lt 8; $w++) {
                        Start-Sleep -Milliseconds 25
                        $isNowHeadset = Test-IsHeadsetMicActive
                        if (($useHeadset -and $isNowHeadset) -or (-not $useHeadset -and -not $isNowHeadset)) { break }
                    }
                    if (-not $isInitialBoot -or $targetConnected -or $buttonDoublePressed) {
                        $msgs += if ($useHeadset) { "Headset mic active" } else { "Default PC mic active" }
                    }
                }
            }

            # 3. Two-Way Sync: Hardware Mute <-> Windows Core Audio (including UI clicks)
            if ($syncHardwareMute) {
                if ($targetConnected -eq $true) {
                    $currentIds = @([HyperXStatus]::GetDefaultCaptureDeviceIds())
                    $actualWinMute = [HyperXStatus]::GetActualMicMuteState()
                    $winUiChanged = (-not $hwMuteChanged -and -not $connectionChanged -and $null -ne $lastAppliedMuteState -and $actualWinMute -ne -1 -and (($actualWinMute -eq 1) -ne $lastAppliedMuteState))

                    if ($winUiChanged) {
                        $desiredWindowsMute = ($actualWinMute -eq 1)
                        $ignoreHwMuteUntil = (Get-Date).AddMilliseconds(2600)
                        $lastMuteToggleTime = [DateTime]::MinValue
                        $pendingHsResync = $true
                    }

                    if ($currentIds.Count -gt 0 -and $null -ne $desiredWindowsMute) {
                        $muteStateChanged = ($desiredWindowsMute -ne $lastAppliedMuteState)
                        $captureDevChanged = (($currentIds -join "|") -ne ($lastActiveCaptureIds -join "|"))

                        if ($muteStateChanged -or $captureDevChanged) {
                            foreach ($oldId in $lastActiveCaptureIds) {
                                if ($currentIds -notcontains $oldId) {
                                    [HyperXStatus]::SetEndpointMute($oldId, $false)
                                }
                            }

                            foreach ($cid in $currentIds) {
                                [HyperXStatus]::SetEndpointMute($cid, [bool]$desiredWindowsMute)
                            }

                            # Propagate Mute to Headset endpoint so headset hardware mirrors Windows UI state
                            $hsCapId = Get-HeadsetCaptureEndpointId
                            if (-not [string]::IsNullOrEmpty($hsCapId) -and $currentIds -notcontains $hsCapId) {
                                [HyperXStatus]::SetEndpointMute($hsCapId, [bool]$desiredWindowsMute)
                            }

                            $suppressUnmuteOnConnect = ($connectionChanged -and -not $desiredWindowsMute)
                            if (-not $isInitialBoot -or $desiredWindowsMute) {
                                if (($muteStateChanged -or $desiredWindowsMute) -and -not $suppressUnmuteOnConnect -and -not ($buttonDoublePressed -and -not $desiredWindowsMute)) {
                                    $micLabel = Get-CombinedMicLabel $currentIds
                                    $muteWord = if ($desiredWindowsMute) { "muted" } else { "unmuted" }
                                    $msgs += "$micLabel $muteWord"
                                }
                            }

                            $lastAppliedMuteState = $desiredWindowsMute
                            $lastActiveCaptureIds = $currentIds
                        }
                    }
                } elseif ($connectionChanged -and $targetConnected -eq $false) {
                    $currentIds = @([HyperXStatus]::GetDefaultCaptureDeviceIds())
                    $allToUnmute = @($lastActiveCaptureIds + $currentIds | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique)
                    foreach ($uid in $allToUnmute) {
                        [HyperXStatus]::SetEndpointMute($uid, $false)
                    }
                    $lastAppliedMuteState = $false
                    $lastActiveCaptureIds = @()
                }
            }

            # 4. Evaluate Low Battery Check result from PollDongle
            if ($doBatCheck) {
                if ($batLevel -lt 0) {
                    $nextBatteryCheckTime = (Get-Date).AddSeconds(60)
                } else {
                    $nextBatteryCheckTime = (Get-Date).AddSeconds($batteryCheckIntervalSec)
                    if ($batLevel -le $lowBatteryThreshold) {
                        if (((Get-Date) - $lastLowBatAlertTime).TotalMinutes -ge 15) {
                            $msgs += "Low battery: $batLevel%"
                            $lastLowBatAlertTime = Get-Date
                        }
                    } else {
                        $lastLowBatAlertTime = [DateTime]::MinValue
                    }
                }
            }

            if ($msgs.Count -gt 0) {
                Show-Popup "HeadsetBridge" ($msgs -join "`n")
            }

            # 5. Update independent real-time Windows mic indicator dot & pump animation frames
            if ($showMicIndicator -and $null -ne $indicator) {
                $indicator.SetMuteVisual([HyperXStatus]::GetActualMicMuteState())
                [System.Windows.Forms.Application]::DoEvents()
            } elseif ($null -ne $notify) {
                [System.Windows.Forms.Application]::DoEvents()
            }
        } catch {
            $donglePath = $null
            $nextDongleSearchTime = (Get-Date).AddMilliseconds(2000)
        }

        if ($showMicIndicator -and $null -ne $indicator -and $indicator.IsAnimating) {
            $waitUntil = (Get-Date).AddMilliseconds(650)
            while ((Get-Date) -lt $waitUntil) {
                [System.Windows.Forms.Application]::DoEvents()
                if (-not $indicator.IsAnimating) {
                    $remMs = [int]($waitUntil - (Get-Date)).TotalMilliseconds
                    if ($remMs -gt 0) { Start-Sleep -Milliseconds $remMs }
                    break
                }
                Start-Sleep -Milliseconds 16
            }
        } else {
            Start-Sleep -Milliseconds 650
        }
    }
} finally {
    if ($null -ne $notify) { $notify.Visible = $false; $notify.Dispose() }
    if ($null -ne $indicator -and -not $indicator.IsDisposed) { $indicator.Close(); $indicator.Dispose() }
    [HyperXStatus]::Cleanup()
    if ($null -ne $appMutex) {
        try { $appMutex.ReleaseMutex() } catch {}
        $appMutex.Dispose()
    }
}
