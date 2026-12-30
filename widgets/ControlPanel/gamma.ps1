# Software dimmer at the display driver level: scales the gamma ramp of every
# connected monitor, so everything on screen is dimmed - windowed apps, fullscreen
# and exclusive-fullscreen apps, hardware video planes and topmost windows alike.
# -Level 0..100 is the slider value; -Max is the fraction of brightness removed at
# 100 (0.85 leaves 15%). A watchdog copy resets the ramp to identity when the YASB
# process exits, so the screen never stays dimmed after YASB is gone.
param(
    [int]$Level = 0,
    [double]$Max = 0.85,
    [switch]$Watchdog
)

$lock = $null
if ($Watchdog) {
    # Acquire exclusive lock BEFORE compiling Add-Type so rapid slider drags
    # never spawn duplicate csc.exe watchdog processes.
    $lockPath = Join-Path $env:TEMP "yasb-gamma-watchdog.lock"
    try {
        $lock = [System.IO.File]::Open($lockPath, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
    } catch { return }
}

Add-Type -TypeDefinition @"
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
public static class YasbGamma {
    [StructLayout(LayoutKind.Sequential)]
    struct RECT { public int Left, Top, Right, Bottom; }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct MONITORINFOEX {
        public int cbSize; public RECT rcMonitor; public RECT rcWork; public uint dwFlags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string szDevice;
    }
    delegate bool MonitorEnumProc(IntPtr hMonitor, IntPtr hdcMonitor, ref RECT rect, IntPtr data);
    [DllImport("user32.dll")] static extern bool EnumDisplayMonitors(IntPtr hdc, IntPtr clip, MonitorEnumProc callback, IntPtr data);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool GetMonitorInfo(IntPtr hMonitor, ref MONITORINFOEX info);
    [DllImport("gdi32.dll", CharSet = CharSet.Unicode)] static extern IntPtr CreateDC(string driver, string device, string output, IntPtr init);
    [DllImport("gdi32.dll")] static extern bool DeleteDC(IntPtr dc);
    [DllImport("gdi32.dll")] static extern bool SetDeviceGammaRamp(IntPtr dc, IntPtr ramp);

    public static void SetLevel(double scale) {
        var ramp = new ushort[768];
        // The driver rejects ramps whose mid entry (128) drops below ~16384 or whose
        // top entry (255) drops below ~32768 (slider past ~59%), so below that scale
        // the ramp keeps those anchors and darkens by curving convexly (power > 1):
        // shadows and midtones keep falling while highlights stay at the limit.
        double sLow = Math.Max(scale, 0.4985);
        int midVal = (int)Math.Round(128 * 257 * sLow);
        double topVal = Math.Max(65535 * scale, 32768);
        double p = Math.Min(1.0 + (0.4985 - scale) * 4.0, 2.2);
        for (int i = 0; i < 256; i++) {
            double v;
            if (scale >= 0.4985)
                v = i * 257 * scale;
            else if (i <= 128)
                v = midVal * Math.Pow(i / 128.0, p);
            else
                v = midVal + (topVal - midVal) * Math.Pow((i - 128) / 127.0, p);
            ushort uv = (ushort)Math.Min(65535, Math.Round(v));
            ramp[i] = uv; ramp[256 + i] = uv; ramp[512 + i] = uv;
        }
        var devices = new List<string>();
        EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, delegate (IntPtr h, IntPtr hdcMon, ref RECT rect, IntPtr data) {
            var info = new MONITORINFOEX();
            info.cbSize = Marshal.SizeOf(typeof(MONITORINFOEX));
            if (GetMonitorInfo(h, ref info)) devices.Add(info.szDevice);
            return true;
        }, IntPtr.Zero);
        GCHandle pinned = GCHandle.Alloc(ramp, GCHandleType.Pinned);
        try {
            if (devices.Count == 0) devices.Add(null);
            foreach (string dev in devices) {
                IntPtr hdc = CreateDC("DISPLAY", dev, null, IntPtr.Zero);
                if (hdc != IntPtr.Zero) {
                    SetDeviceGammaRamp(hdc, pinned.AddrOfPinnedObject());
                    DeleteDC(hdc);
                }
            }
        } finally { pinned.Free(); }
    }
}
"@

if ($Watchdog) {
    try {
        while (Get-Process -Name yasb -ErrorAction SilentlyContinue) { Start-Sleep -Seconds 2 }
        $dimFile = Join-Path $env:LOCALAPPDATA "YASB\data\ControlPanel\dimmer.txt"
        $savedDim = 1
        if (Test-Path -LiteralPath $dimFile) {
            $raw = (Get-Content -LiteralPath $dimFile -ErrorAction SilentlyContinue | Select-Object -First 1)
            $parsed = 0
            if ($raw -and [int]::TryParse($raw.Trim(), [ref]$parsed)) { $savedDim = $parsed }
        }
        if ($savedDim -gt 0) {
            [YasbGamma]::SetLevel(1.0)
        }
    } finally {
        if ($lock) { $lock.Dispose() }
    }
    return
}

$Level = [math]::Max(0, [math]::Min(100, $Level))
$scale = 1.0 - ($Level / 100.0) * $Max
[YasbGamma]::SetLevel($scale)

if ($Level -gt 0) {
    # Spawn the watchdog (detached: survives YASB, restores identity ramp when YASB
    # exits) only when no live watchdog holds the lock; checking here avoids a
    # throwaway PowerShell process - and any window flash - on every apply.
    $lockPath = Join-Path $env:TEMP "yasb-gamma-watchdog.lock"
    $canSpawn = $false
    try {
        $stream = [System.IO.File]::Open($lockPath, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
        $stream.Dispose()
        $canSpawn = $true
    } catch { }
    if ($canSpawn) {
        $launcher = Join-Path $PSScriptRoot "gamma.vbs"
        $cmd = "wscript //B `"$launcher`" `"$PSCommandPath`" -Watchdog"
        Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{ CommandLine = $cmd } | Out-Null
    }
}
