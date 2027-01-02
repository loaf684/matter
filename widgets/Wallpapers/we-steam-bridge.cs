// Steamworks ISteamUGC bridge for Wallpaper Engine (AppID 431960).
// Compiled on-demand via Windows built-in .NET Framework csc.exe (zero external deps).
// Uses Wallpaper Engine's own steam_api64.dll via official Valve Steamworks flat C API.

using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Globalization;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using Microsoft.Win32;

namespace WeSteamBridge
{
    internal static class Program
    {
        private const uint WE_APP_ID = 431960;
        private const int CB_UGC_QUERY_COMPLETED = 3401;
        private const int CB_SUBSCRIBE_RESULT = 1313;
        private const int CB_UNSUBSCRIBE_RESULT = 1315;

        // EItemState flags
        private const uint ITEM_SUBSCRIBED = 1;
        private const uint ITEM_INSTALLED = 4;
        private const uint ITEM_NEEDS_UPDATE = 8;
        private const uint ITEM_DOWNLOADING = 16;
        private const uint ITEM_DOWNLOAD_PENDING = 32;
        private const uint ITEM_DISABLED_LOCALLY = 64;

        // EUGCQuery values
        private const int Q_RANKED_BY_VOTE = 0;
        private const int Q_RANKED_BY_PUB_DATE = 1;
        private const int Q_RANKED_BY_TREND = 3;
        private const int Q_RANKED_BY_VOTES_UP = 10;
        private const int Q_RANKED_BY_TEXT_SEARCH = 11;
        private const int Q_RANKED_BY_SUBSCRIPTIONS = 12;
        private const int Q_RANKED_BY_UPDATED_DATE = 19;

        // EUGCMatchingUGCType
        private const int MATCH_ITEMS_READY = 2;

        // EItemStatistic
        private const int STAT_NUM_SUBSCRIPTIONS = 0;
        private const int STAT_NUM_FAVORITES = 1;

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool SetDllDirectoryW(string lpPathName);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern IntPtr LoadLibraryW(string lpLibFileName);

        [DllImport("kernel32.dll", CharSet = CharSet.Ansi, SetLastError = true)]
        private static extern IntPtr GetProcAddress(IntPtr hModule, string lpProcName);

        [StructLayout(LayoutKind.Sequential)]
        private struct POINT { public int X; public int Y; }

        [StructLayout(LayoutKind.Sequential)]
        private struct RECT { public int Left; public int Top; public int Right; public int Bottom; }

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern IntPtr FindWindowW(string lpClassName, string lpWindowName);

        [DllImport("user32.dll")]
        private static extern IntPtr GetForegroundWindow();

        [DllImport("user32.dll")]
        private static extern bool IsWindow(IntPtr hWnd);

        [DllImport("user32.dll")]
        private static extern bool IsIconic(IntPtr hWnd);

        [DllImport("user32.dll")]
        private static extern bool IsZoomed(IntPtr hWnd);

        [DllImport("user32.dll", EntryPoint = "GetWindowLongW")]
        private static extern int GetWindowLongW(IntPtr hWnd, int nIndex);

        [DllImport("user32.dll")]
        private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);

        [DllImport("user32.dll")]
        private static extern IntPtr MonitorFromWindow(IntPtr hWnd, uint dwFlags);

        [DllImport("user32.dll")]
        private static extern IntPtr MonitorFromPoint(POINT pt, uint dwFlags);

        [DllImport("user32.dll")]
        private static extern bool GetLayeredWindowAttributes(IntPtr hWnd, out uint pcrKey, out byte pbAlpha, out uint pdwFlags);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern bool GetMonitorInfoW(IntPtr hMonitor, ref MONITORINFO lpmi);

        [DllImport("shell32.dll")]
        private static extern int SHQueryUserNotificationState(out int pquns);

        [StructLayout(LayoutKind.Sequential)]
        private struct MONITORINFO
        {
            public int cbSize;
            public RECT rcMonitor;
            public RECT rcWork;
            public uint dwFlags;
        }

        [DllImport("user32.dll")]
        private static extern bool IsWindowVisible(IntPtr hWnd);

        [DllImport("user32.dll")]
        private static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);

        [DllImport("user32.dll")]
        private static extern bool GetCursorPos(out POINT lpPoint);

        [DllImport("user32.dll")]
        private static extern short GetAsyncKeyState(int vKey);

        [DllImport("user32.dll")]
        private static extern IntPtr SetProcessDpiAwarenessContext(IntPtr dpiContext);

        private delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
        private delegate bool MonitorEnumProc(IntPtr hMonitor, IntPtr hdcMonitor, ref RECT lprcMonitor, IntPtr dwData);

        [DllImport("user32.dll")]
        private static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);

        [DllImport("user32.dll")]
        private static extern bool EnumDisplayMonitors(IntPtr hdc, IntPtr lprcClip, MonitorEnumProc lpfnEnum, IntPtr dwData);

        [DllImport("user32.dll")]
        private static extern bool EnumChildWindows(IntPtr hWndParent, EnumWindowsProc lpEnumFunc, IntPtr lParam);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern int GetClassNameW(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern int GetWindowTextW(IntPtr hWnd, StringBuilder lpString, int nMaxCount);

        [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool SystemParametersInfoW(uint uiAction, uint uiParam, string pvParam, uint fWinIni);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool SystemParametersInfoW(uint uiAction, uint uiParam, out int pvParam, uint fWinIni);

        [DllImport("dwmapi.dll")]
        private static extern int DwmFlush();

        [DllImport("dwmapi.dll")]
        private static extern int DwmSetWindowAttribute(IntPtr hwnd, int dwAttribute, ref int pvAttribute, int cbAttribute);

        [DllImport("dwmapi.dll")]
        private static extern int DwmGetWindowAttribute(IntPtr hwnd, int dwAttribute, out int pvAttribute, int cbAttribute);

        [DllImport("dwmapi.dll")]
        private static extern int DwmGetWindowAttribute(IntPtr hwnd, int dwAttribute, out RECT pvAttribute, int cbAttribute);

        private const int DWMWA_EXTENDED_FRAME_BOUNDS = 9;
        private const int DWMWA_CLOAKED = 14;

        [DllImport("user32.dll", EntryPoint = "SetWindowLongW")]
        private static extern int SetWindowLongW(IntPtr hWnd, int nIndex, int dwNewLong);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool SetLayeredWindowAttributes(IntPtr hWnd, uint crKey, byte bAlpha, uint dwFlags);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);

        [DllImport("user32.dll")]
        private static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool PostMessageW(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);

        private const uint WM_CLOSE = 0x0010U;
        private const int DWMWA_DISALLOW_PEEK = 11;
        private const int DWMWA_EXCLUDED_FROM_PEEK = 12;

        [ComImport]
        [Guid("56FDF342-FD6D-11d0-958A-006097C9A090")]
        [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        private interface ITaskbarList
        {
            void HrInit();
            void AddTab(IntPtr hwnd);
            void DeleteTab(IntPtr hwnd);
            void ActivateTab(IntPtr hwnd);
            void SetActiveAlt(IntPtr hwnd);
        }

        private static readonly Guid CLSID_TaskbarList = new Guid("56FDF344-FD6D-11d0-958A-006097C9A090");

        private static void TryRemoveFromTaskbar(IntPtr hwnd)
        {
            if (hwnd == IntPtr.Zero || !IsWindow(hwnd)) return;
            ITaskbarList tb = null;
            try
            {
                Type t = Type.GetTypeFromCLSID(CLSID_TaskbarList, false);
                if (t == null) return;
                tb = (ITaskbarList)Activator.CreateInstance(t);
                if (tb != null)
                {
                    tb.HrInit();
                    tb.DeleteTab(hwnd);
                }
            }
            catch { }
            finally
            {
                if (tb != null) { try { Marshal.ReleaseComObject(tb); } catch { } }
            }
        }

        private static void TryExcludeFromPeek(IntPtr hwnd)
        {
            if (hwnd == IntPtr.Zero || !IsWindow(hwnd)) return;
            try
            {
                int one = 1;
                DwmSetWindowAttribute(hwnd, DWMWA_EXCLUDED_FROM_PEEK, ref one, 4);
                DwmSetWindowAttribute(hwnd, DWMWA_DISALLOW_PEEK, ref one, 4);
            }
            catch { }
        }

        // Closes ONLY a named -playInWindow preview window without touching the desktop wallpaper!
        // Note: WE's `-control closeWallpaper` takes `-location "<name>"` (NOT `-playInWindow`, which WE
        // ignores and treats as bare `closeWallpaper`, closing EVERY desktop wallpaper!).
        private static void CloseNamedWeWindow(string weExe, string winName)
        {
            if (string.IsNullOrEmpty(winName)) return;
            IntPtr h = FindWindowW(null, winName);
            if (h == IntPtr.Zero) return;

            if (!string.IsNullOrEmpty(weExe) && File.Exists(weExe) && IsWeUiResponsive(350))
            {
                for (int attempt = 0; attempt < 2; attempt++)
                {
                    if (attempt > 0) Thread.Sleep(260);
                    if (FindWindowW(null, winName) == IntPtr.Zero) return;
                    bool muxOk;
                    Mutex mux = AcquireWeControlMutex(2500, out muxOk);
                    try
                    {
                        InvokeWeExe(weExe, "-control closeWallpaper -location \"" + winName + "\"", 3500);
                    }
                    finally
                    {
                        ReleaseWeControlMutex(mux, muxOk);
                    }
                    var sw = Stopwatch.StartNew();
                    while (sw.ElapsedMilliseconds < 400)
                    {
                        if (FindWindowW(null, winName) == IntPtr.Zero) return;
                        Thread.Sleep(25);
                    }
                }
            }

            // Safe per-HWND fallback: never touches desktop WPELiveWallpaper
            h = FindWindowW(null, winName);
            if (h != IntPtr.Zero && IsWindow(h))
            {
                PostMessageW(h, WM_CLOSE, IntPtr.Zero, IntPtr.Zero);
                var sw2 = Stopwatch.StartNew();
                while (sw2.ElapsedMilliseconds < 350)
                {
                    if (FindWindowW(null, winName) == IntPtr.Zero) break;
                    Thread.Sleep(25);
                }
            }
        }

        [DllImport("user32.dll")]
        private static extern bool IsHungAppWindow(IntPtr hWnd);

        [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern IntPtr SendMessageTimeoutW(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam, uint fuFlags, uint uTimeout, out IntPtr lpdwResult);

        [DllImport("user32.dll")]
        private static extern int SetWindowRgn(IntPtr hWnd, IntPtr hRgn, bool bRedraw);

        [DllImport("user32.dll")]
        private static extern bool GetClientRect(IntPtr hWnd, out RECT lpRect);

        [DllImport("user32.dll")]
        private static extern IntPtr GetDC(IntPtr hWnd);

        [DllImport("user32.dll")]
        private static extern int ReleaseDC(IntPtr hWnd, IntPtr hDC);

        [DllImport("user32.dll")]
        private static extern bool PrintWindow(IntPtr hWnd, IntPtr hdcBlt, uint nFlags);

        [DllImport("user32.dll")]
        private static extern bool SetForegroundWindow(IntPtr hWnd);

        [DllImport("user32.dll")]
        private static extern IntPtr GetWindow(IntPtr hWnd, uint uCmd);

        [DllImport("user32.dll")]
        private static extern IntPtr GetParent(IntPtr hWnd);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern IntPtr FindWindowExW(IntPtr hwndParent, IntPtr hwndChildAfter, string lpszClass, string lpszWindow);

        [DllImport("user32.dll")]
        private static extern int GetSystemMetrics(int nIndex);

        // Wallpaper Engine's `-control openWallpaper -playInWindow ... -x <X> -y <Y>` CLI parser
        // treats negative coordinates (e.g. `-x -32000`) as flags and clamps them to (0, 0), causing
        // a visible black top-left box flicker! Always place hidden/offscreen WE windows at strictly
        // positive coordinates well past the virtual desktop bounds.
        private static void GetPositiveOffscreenPoint(out int offX, out int offY)
        {
            const int SM_XVIRTUALSCREEN = 76;
            const int SM_YVIRTUALSCREEN = 77;
            const int SM_CXVIRTUALSCREEN = 78;
            const int SM_CYVIRTUALSCREEN = 79;
            int right = 1920;
            int bottom = 1080;
            try
            {
                int vx = GetSystemMetrics(SM_XVIRTUALSCREEN);
                int vy = GetSystemMetrics(SM_YVIRTUALSCREEN);
                int vw = GetSystemMetrics(SM_CXVIRTUALSCREEN);
                int vh = GetSystemMetrics(SM_CYVIRTUALSCREEN);
                if (vw > 0) right = vx + vw;
                if (vh > 0) bottom = vy + vh;
            }
            catch { }
            offX = Math.Min(30000, Math.Max(20000, right + 8000));
            offY = Math.Min(30000, Math.Max(20000, bottom + 8000));
        }

        [DllImport("gdi32.dll")]
        private static extern IntPtr CreateRoundRectRgn(int x1, int y1, int x2, int y2, int cx, int cy);

        [DllImport("gdi32.dll")]
        private static extern IntPtr CreateRectRgn(int x1, int y1, int x2, int y2);

        [DllImport("gdi32.dll")]
        private static extern IntPtr CreateEllipticRgn(int x1, int y1, int x2, int y2);

        [DllImport("gdi32.dll")]
        private static extern IntPtr CreatePolygonRgn(POINT[] lppt, int cPoints, int fnPolyFillMode);

        [DllImport("gdi32.dll")]
        private static extern int CombineRgn(IntPtr hrgnDest, IntPtr hrgnSrc1, IntPtr hrgnSrc2, int fnCombineMode);

        [DllImport("gdi32.dll")]
        private static extern bool DeleteObject(IntPtr hObject);

        [DllImport("gdi32.dll")]
        private static extern IntPtr CreateCompatibleDC(IntPtr hdc);

        [DllImport("gdi32.dll")]
        private static extern IntPtr CreateCompatibleBitmap(IntPtr hdc, int nWidth, int nHeight);

        [DllImport("gdi32.dll")]
        private static extern IntPtr SelectObject(IntPtr hdc, IntPtr hgdiobj);

        [DllImport("gdi32.dll")]
        private static extern bool DeleteDC(IntPtr hdc);

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct PROCESSENTRY32W
        {
            public uint dwSize;
            public uint cntUsage;
            public uint th32ProcessID;
            public IntPtr th32DefaultHeapID;
            public uint th32ModuleID;
            public uint cntThreads;
            public uint th32ParentProcessID;
            public int pcPriClassBase;
            public uint dwFlags;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)]
            public string szExeFile;
        }

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern IntPtr CreateToolhelp32Snapshot(uint dwFlags, uint th32ProcessID);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool Process32FirstW(IntPtr hSnapshot, ref PROCESSENTRY32W lppe);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool Process32NextW(IntPtr hSnapshot, ref PROCESSENTRY32W lppe);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern IntPtr OpenProcess(uint dwDesiredAccess, bool bInheritHandle, uint dwProcessId);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool QueryFullProcessImageNameW(IntPtr hProcess, uint dwFlags, StringBuilder lpExeName, ref uint lpdwSize);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool CloseHandle(IntPtr hObject);

        private const uint PROCESS_QUERY_LIMITED_INFORMATION = 0x1000U;

        private static string GetProcessBaseNameFast(uint pid)
        {
            if (pid == 0) return "";
            IntPtr h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid);
            if (h == IntPtr.Zero) return "";
            try
            {
                var sb = new StringBuilder(260);
                uint len = (uint)sb.Capacity;
                if (!QueryFullProcessImageNameW(h, 0, sb, ref len) || len == 0)
                    return "";
                string full = sb.ToString(0, (int)len);
                int slash = full.LastIndexOf('\\');
                string name = slash >= 0 ? full.Substring(slash + 1) : full;
                if (name.EndsWith(".exe", StringComparison.OrdinalIgnoreCase))
                    name = name.Substring(0, name.Length - 4);
                return name;
            }
            catch
            {
                return "";
            }
            finally
            {
                CloseHandle(h);
            }
        }

        private static bool HasAnyProcessNamed(params string[] names)
        {
            for (int i = 0; i < names.Length; i++)
            {
                try
                {
                    Process[] procs = Process.GetProcessesByName(names[i]);
                    bool any = procs.Length > 0;
                    for (int j = 0; j < procs.Length; j++)
                    {
                        try { procs[j].Dispose(); } catch { }
                    }
                    if (any) return true;
                }
                catch { }
            }
            return false;
        }

        private static bool IsWeProcessRunning(bool trustTrayWindow = true)
        {
            if (trustTrayWindow && FindWindowW("WPETrayWindow", null) != IntPtr.Zero)
                return true;
            return HasAnyProcessNamed("wallpaper64", "wallpaper32");
        }

        private static void SweepStaleTmpFiles(string dir, string baseName, double maxAgeSec = 30.0)
        {
            if (string.IsNullOrEmpty(dir)) return;
            try
            {
                DateTime cutoff = DateTime.UtcNow.AddSeconds(-maxAgeSec);
                string prefix = string.IsNullOrEmpty(baseName) ? "" : (baseName + ".");
                foreach (string fp in Directory.EnumerateFiles(dir, "*.tmp", SearchOption.TopDirectoryOnly))
                {
                    try
                    {
                        string fn = Path.GetFileName(fp) ?? "";
                        if (!fn.StartsWith("transition_old_", StringComparison.OrdinalIgnoreCase)
                            && (string.IsNullOrEmpty(prefix) || !fn.StartsWith(prefix, StringComparison.OrdinalIgnoreCase)))
                            continue;
                        if (File.GetLastWriteTimeUtc(fp) < cutoff)
                            File.Delete(fp);
                    }
                    catch { }
                }
            }
            catch { }
        }

        private static bool IsWpeLiveChild(IntPtr ch)
        {
            if (!IsWindowVisible(ch)) return false;
            var cls = new StringBuilder(128);
            var title = new StringBuilder(128);
            GetClassNameW(ch, cls, cls.Capacity);
            GetWindowTextW(ch, title, title.Capacity);
            string c = cls.ToString();
            string t = title.ToString();
            if (c == "WPEUIFadeWindow" || c == "WPETrayWindow" || c == "WPEEventWindow") return false;
            return t == "WPELiveWallpaper" || t == "WPEVideoWallpaper"
                || c.StartsWith("WPEDesktop", StringComparison.OrdinalIgnoreCase)
                || c.StartsWith("WPEVideo", StringComparison.OrdinalIgnoreCase)
                || c.StartsWith("WPEApp", StringComparison.OrdinalIgnoreCase);
        }

        private static void AtomicReplaceFile(string tmpPath, string targetPath)
        {
            if (File.Exists(targetPath))
            {
                try
                {
                    File.Replace(tmpPath, targetPath, null, true);
                    return;
                }
                catch { }
                try { File.Delete(targetPath); } catch { }
            }
            File.Move(tmpPath, targetPath);
        }

        private static string UniqueTmpPath(string targetPath)
        {
            return targetPath + "." + Process.GetCurrentProcess().Id + "." + Thread.CurrentThread.ManagedThreadId + ".tmp";
        }

        private static IntPtr GetActiveWpeHwnd()
        {
            if (!IsWeProcessRunning(true)) return IntPtr.Zero;
            IntPtr found = IntPtr.Zero;
            EnumWindowsProc childCb = (ch, lp) =>
            {
                if (IsWpeLiveChild(ch)) { found = ch; return false; }
                return true;
            };
            IntPtr progman = FindWindowW("Progman", null);
            if (progman != IntPtr.Zero) EnumChildWindows(progman, childCb, IntPtr.Zero);
            if (found == IntPtr.Zero)
            {
                EnumWindows((hwnd, lp) =>
                {
                    var cls = new StringBuilder(64);
                    GetClassNameW(hwnd, cls, cls.Capacity);
                    if (cls.ToString() == "WorkerW")
                    {
                        EnumChildWindows(hwnd, childCb, IntPtr.Zero);
                        if (found != IntPtr.Zero) return false;
                    }
                    return true;
                }, IntPtr.Zero);
            }
            return found;
        }

        private static bool IsWpeDesktopActive()
        {
            return GetActiveWpeHwnd() != IntPtr.Zero;
        }

        private static bool IsWpeFadeWindowVisible()
        {
            bool found = false;
            EnumWindowsProc clsCb = (h, lp) =>
            {
                if (!IsWindowVisible(h)) return true;
                var cls = new StringBuilder(64);
                GetClassNameW(h, cls, cls.Capacity);
                if (cls.ToString() == "WPEUIFadeWindow")
                {
                    found = true;
                    return false;
                }
                return true;
            };
            EnumWindows((hwnd, lp) =>
            {
                if (IsWindowVisible(hwnd))
                {
                    var cls = new StringBuilder(64);
                    GetClassNameW(hwnd, cls, cls.Capacity);
                    string cs = cls.ToString();
                    if (cs == "WPEUIFadeWindow") { found = true; return false; }
                    if (cs == "Progman" || cs == "WorkerW")
                    {
                        EnumChildWindows(hwnd, clsCb, IntPtr.Zero);
                        if (found) return false;
                    }
                }
                return true;
            }, IntPtr.Zero);
            return found;
        }

        private static void RunWaitWeSettle(
            int fadeMs,
            bool wasActive,
            long beforeHwnd,
            int extraMs,
            string oldFrameHint = "",
            string metaType = "",
            bool sameTarget = false,
            string genFile = "",
            long expectedGen = 0)
        {
            try { SetProcessDpiAwarenessContext(new IntPtr(-4)); } catch { }
            int clampedFade = Math.Max(0, Math.Min(3000, fadeMs));
            int clampedExtra = Math.Max(0, Math.Min(2000, extraMs));
            string normType = (metaType ?? "").Trim().ToLowerInvariant();
            bool isWeb = normType == "web" || normType == "application";
            bool isVideo = normType == "video";

            byte[] staticBaselineRgb = SampleWindowsStaticBaselineFingerprint();
            byte[] oldFrameRgb = !string.IsNullOrEmpty(oldFrameHint) ? SampleImageBaselineFingerprint(oldFrameHint) : null;
            byte[] baselineRgb = oldFrameRgb;
            if (baselineRgb == null && wasActive && beforeHwnd != 0)
            {
                int bw, bh;
                double bm, bs, be;
                byte[] bGrid;
                if (CaptureDesktopWpeToJpeg(new IntPtr(beforeHwnd), null, 0, out bw, out bh, out bm, out bs, out be, false, out bGrid, true) && bGrid != null)
                    baselineRgb = bGrid;
            }
            if (baselineRgb == null)
                baselineRgb = staticBaselineRgb;

            int minFadeWaitMs = clampedFade > 0 ? (clampedFade + 180) : 120;
            int maxWindowWaitMs = Math.Max(clampedFade + 2400, 3600);

            bool sawFade = false;
            bool superseded = false;
            long fadeGoneAtMs = -1;
            long hwndSwappedAtMs = -1;
            IntPtr lastHwnd = IntPtr.Zero;
            var sw = Stopwatch.StartNew();

            while (sw.ElapsedMilliseconds < maxWindowWaitMs)
            {
                if (IsGenSuperseded(genFile, expectedGen))
                {
                    superseded = true;
                    break;
                }
                long elapsed = sw.ElapsedMilliseconds;
                bool fadeVis = IsWpeFadeWindowVisible();
                IntPtr curHwnd = GetActiveWpeHwnd();
                lastHwnd = curHwnd;

                if (fadeVis)
                {
                    sawFade = true;
                    fadeGoneAtMs = -1;
                }
                else if (sawFade && fadeGoneAtMs < 0)
                {
                    fadeGoneAtMs = elapsed;
                }

                if (beforeHwnd != 0 && curHwnd != IntPtr.Zero && curHwnd.ToInt64() != beforeHwnd && hwndSwappedAtMs < 0)
                    hwndSwappedAtMs = elapsed;

                if (sawFade && !fadeVis && curHwnd != IntPtr.Zero && fadeGoneAtMs >= 0 && (elapsed - fadeGoneAtMs) >= 40)
                    break;

                bool swapReady = (hwndSwappedAtMs < 0) || ((elapsed - hwndSwappedAtMs) >= 120);
                if (!fadeVis && curHwnd != IntPtr.Zero && elapsed >= minFadeWaitMs && swapReady)
                    break;

                Thread.Sleep(30);
            }

            bool frameReady = false;
            if (!superseded && lastHwnd != IntPtr.Zero)
            {
                int frameMaxMs = isWeb
                    ? 5000
                    : (isVideo ? Math.Max(3600, clampedExtra + 2600) : Math.Max(2800, clampedExtra + 2200));
                bool requireDiff = !(sameTarget && wasActive);
                byte[] fRgb;
                double fm, fs, fe;
                frameReady = WaitForLiveWpeFrameReady(
                    lastHwnd,
                    baselineRgb,
                    staticBaselineRgb,
                    requireDiff,
                    normType,
                    genFile,
                    expectedGen,
                    frameMaxMs,
                    out superseded,
                    out fRgb,
                    out fm,
                    out fs,
                    out fe);
            }

            if (!superseded)
            {
                try { DwmFlush(); DwmFlush(); } catch { }
            }
            var sb = new StringBuilder(200);
            sb.Append("{\"ok\":").Append(superseded ? "false" : "true")
              .Append(",\"superseded\":").Append(superseded ? "true" : "false")
              .Append(",\"frameReady\":").Append(frameReady ? "true" : "false")
              .Append(",\"waitedMs\":").Append(sw.ElapsedMilliseconds)
              .Append(",\"sawFade\":").Append(sawFade ? "true" : "false")
              .Append(",\"hwndSwapped\":").Append(hwndSwappedAtMs >= 0 ? "true" : "false")
              .Append(",\"hwnd\":").Append(lastHwnd.ToInt64())
              .Append('}');
            Console.WriteLine(sb.ToString());
        }

        private static string ResolveRunningWeExe(string hintWeExe)
        {
            if (!string.IsNullOrEmpty(hintWeExe) && File.Exists(hintWeExe))
                return hintWeExe;
            foreach (string procName in new[] { "wallpaper64", "wallpaper32" })
            {
                string found = "";
                try
                {
                    Process[] procs = Process.GetProcessesByName(procName);
                    for (int i = 0; i < procs.Length; i++)
                    {
                        try
                        {
                            if (string.IsNullOrEmpty(found))
                            {
                                string fn = procs[i].MainModule != null ? procs[i].MainModule.FileName : "";
                                if (!string.IsNullOrEmpty(fn) && File.Exists(fn)) found = fn;
                            }
                        }
                        catch { }
                        finally
                        {
                            try { procs[i].Dispose(); } catch { }
                        }
                    }
                }
                catch { }
                if (!string.IsNullOrEmpty(found)) return found;
            }
            return "";
        }

        private static int AppendDesktopLayoutJson(StringBuilder sb)
        {
            try { SetProcessDpiAwarenessContext(new IntPtr(-4)); } catch { } // PER_MONITOR_AWARE_V2

            string fitMode = "fill";
            int maxVirtualDesktop = 0;
            int maxMonitor = 0;
            double panoramaThreshold = 2.22;
            string bgColor = "#000000";

            try
            {
                using (var key = Registry.CurrentUser.OpenSubKey(@"Control Panel\Desktop"))
                {
                    if (key != null)
                    {
                        string tile = Convert.ToString(key.GetValue("TileWallpaper", "0"), CultureInfo.InvariantCulture) ?? "0";
                        string style = Convert.ToString(key.GetValue("WallpaperStyle", "10"), CultureInfo.InvariantCulture) ?? "10";
                        tile = tile.Trim();
                        style = style.Trim();
                        if (tile == "1") fitMode = "tile";
                        else if (style == "0") fitMode = "center";
                        else if (style == "2") fitMode = "stretch";
                        else if (style == "6") fitMode = "fit";
                        else if (style == "22") fitMode = "span";
                        else fitMode = "fill";

                        object mvd = key.GetValue("MaxVirtualDesktopDimension", null);
                        if (mvd != null) int.TryParse(Convert.ToString(mvd, CultureInfo.InvariantCulture), out maxVirtualDesktop);
                        object mm = key.GetValue("MaxMonitorDimension", null);
                        if (mm != null) int.TryParse(Convert.ToString(mm, CultureInfo.InvariantCulture), out maxMonitor);
                        object pt = key.GetValue("PanoramaThreshold", null);
                        int ptVal;
                        if (pt != null && int.TryParse(Convert.ToString(pt, CultureInfo.InvariantCulture), out ptVal) && ptVal > 0)
                            panoramaThreshold = ptVal / 1000.0;
                    }
                }
            }
            catch { }

            try
            {
                using (var key = Registry.CurrentUser.OpenSubKey(@"Control Panel\Colors"))
                {
                    if (key != null)
                    {
                        string bg = Convert.ToString(key.GetValue("Background", ""), CultureInfo.InvariantCulture) ?? "";
                        string[] parts = bg.Trim().Split(new[] { ' ', '\t' }, StringSplitOptions.RemoveEmptyEntries);
                        int r, g, b;
                        if (parts.Length >= 3
                            && int.TryParse(parts[0], out r)
                            && int.TryParse(parts[1], out g)
                            && int.TryParse(parts[2], out b))
                        {
                            r = Math.Max(0, Math.Min(255, r));
                            g = Math.Max(0, Math.Min(255, g));
                            b = Math.Max(0, Math.Min(255, b));
                            bgColor = string.Format(CultureInfo.InvariantCulture, "#{0:X2}{1:X2}{2:X2}", r, g, b);
                        }
                    }
                }
            }
            catch { }

            var mons = new List<RECT>();
            try
            {
                EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, delegate(IntPtr hMon, IntPtr hdcMon, ref RECT rc, IntPtr data)
                {
                    if (rc.Right > rc.Left && rc.Bottom > rc.Top)
                        mons.Add(rc);
                    return true;
                }, IntPtr.Zero);
            }
            catch { }

            sb.Append("{\"fitMode\":"); AppendJsonString(sb, fitMode);
            sb.Append(",\"bgColor\":"); AppendJsonString(sb, bgColor);
            sb.Append(",\"maxVirtualDesktop\":").Append(maxVirtualDesktop);
            sb.Append(",\"maxMonitor\":").Append(maxMonitor);
            sb.Append(",\"panoramaThreshold\":").Append(panoramaThreshold.ToString("0.###", CultureInfo.InvariantCulture));
            sb.Append(",\"monitors\":[");
            int minX = int.MaxValue, minY = int.MaxValue, maxX = int.MinValue, maxY = int.MinValue;
            for (int i = 0; i < mons.Count; i++)
            {
                RECT rc = mons[i];
                if (rc.Left < minX) minX = rc.Left;
                if (rc.Top < minY) minY = rc.Top;
                if (rc.Right > maxX) maxX = rc.Right;
                if (rc.Bottom > maxY) maxY = rc.Bottom;
                if (i > 0) sb.Append(',');
                sb.Append("{\"x\":").Append(rc.Left)
                  .Append(",\"y\":").Append(rc.Top)
                  .Append(",\"w\":").Append(rc.Right - rc.Left)
                  .Append(",\"h\":").Append(rc.Bottom - rc.Top)
                  .Append('}');
            }
            sb.Append("],\"virtualRect\":");
            if (mons.Count > 0)
            {
                sb.Append("{\"x\":").Append(minX)
                  .Append(",\"y\":").Append(minY)
                  .Append(",\"w\":").Append(maxX - minX)
                  .Append(",\"h\":").Append(maxY - minY)
                  .Append('}');
            }
            else
            {
                sb.Append("null");
            }
            sb.Append('}');
            return mons.Count;
        }

        private static void RunDesktopLayout()
        {
            var sb = new StringBuilder(512);
            sb.Append("{\"ok\":true,\"desktopLayout\":");
            AppendDesktopLayoutJson(sb);
            sb.Append('}');
            Console.WriteLine(sb.ToString());
        }

        private static bool IsWindowCloaked(IntPtr hwnd)
        {
            int cloaked = 0;
            try
            {
                if (DwmGetWindowAttribute(hwnd, DWMWA_CLOAKED, out cloaked, 4) == 0 && cloaked != 0)
                    return true;
            }
            catch { }
            return false;
        }

        private static bool GetVisualWindowRect(IntPtr hwnd, out RECT visRc)
        {
            visRc = new RECT();
            try
            {
                if (DwmGetWindowAttribute(hwnd, DWMWA_EXTENDED_FRAME_BOUNDS, out visRc, Marshal.SizeOf(typeof(RECT))) == 0
                    && visRc.Right > visRc.Left && visRc.Bottom > visRc.Top)
                    return true;
            }
            catch { }
            return GetWindowRect(hwnd, out visRc) && visRc.Right > visRc.Left && visRc.Bottom > visRc.Top;
        }

        private static bool IsTaskSwitcherClass(string cls)
        {
            return cls == "XamlExplorerHostIslandWindow"
                || cls == "MultitaskingViewFrame"
                || cls == "TaskSwitcherWnd"
                || cls == "TaskSwitcherOverlayWnd"
                || cls == "ForegroundStaging";
        }

        private static bool IsIgnoredFullscreenShellClass(string cls)
        {
            return cls == "Progman"
                || cls == "WorkerW"
                || cls == "Shell_TrayWnd"
                || cls == "Shell_SecondaryTrayWnd"
                || cls == "Windows.UI.Core.CoreWindow"
                || cls == "TopLevelWindowForOverflowXamlIsland"
                || cls == "Xaml_WindowedPopupClass"
                || cls == "NotifyIconOverflowWindow"
                || cls == "EdgeUiInputTopWndClass"
                || cls == "TaskListThumbnailWnd"
                || cls == "Shell_Dim"
                || cls == "DummyDWMListenerWindow"
                || cls == "MSCTFIME UI"
                || cls == "IME"
                || cls == "CicMarshalWndClass"
                || cls.StartsWith("WPE", StringComparison.OrdinalIgnoreCase);
        }

        private static bool IsIgnoredFullscreenProcess(IntPtr hwnd, Dictionary<uint, bool> cache)
        {
            uint pid = 0;
            GetWindowThreadProcessId(hwnd, out pid);
            if (pid == 0) return false;
            bool cached;
            if (cache != null && cache.TryGetValue(pid, out cached))
                return cached;
            string pn = GetProcessBaseNameFast(pid);
            bool ignored = !string.IsNullOrEmpty(pn) && (
                pn.Equals("yasb", StringComparison.OrdinalIgnoreCase)
                || pn.Equals("yasb_themes", StringComparison.OrdinalIgnoreCase)
                || pn.Equals("wallpaper64", StringComparison.OrdinalIgnoreCase)
                || pn.Equals("wallpaper32", StringComparison.OrdinalIgnoreCase)
                || pn.Equals("TextInputHost", StringComparison.OrdinalIgnoreCase)
                || pn.Equals("SearchHost", StringComparison.OrdinalIgnoreCase)
                || pn.Equals("StartMenuExperienceHost", StringComparison.OrdinalIgnoreCase)
                || pn.Equals("ShellExperienceHost", StringComparison.OrdinalIgnoreCase)
                || pn.Equals("LockApp", StringComparison.OrdinalIgnoreCase)
                || pn.Equals("NVIDIA Overlay", StringComparison.OrdinalIgnoreCase)
                || pn.Equals("NVIDIA Share", StringComparison.OrdinalIgnoreCase));
            if (cache != null)
                cache[pid] = ignored;
            return ignored;
        }

        private static bool IsNonAppOverlayWindow(IntPtr hwnd)
        {
            const int GWL_EXSTYLE = -20;
            const int WS_EX_TRANSPARENT = 0x00000020;
            const int WS_EX_TOOLWINDOW = 0x00000080;
            const int WS_EX_APPWINDOW = 0x00040000;
            const int WS_EX_LAYERED = 0x00080000;
            const uint LWA_ALPHA = 0x00000002;
            int ex = GetWindowLongW(hwnd, GWL_EXSTYLE);
            if ((ex & WS_EX_LAYERED) != 0)
            {
                // Click-through layered overlays (FPS counters, HUDs, TransitionOverlay)
                if ((ex & WS_EX_TRANSPARENT) != 0)
                    return true;
                uint key;
                byte alpha;
                uint flags;
                if (GetLayeredWindowAttributes(hwnd, out key, out alpha, out flags)
                    && (flags & LWA_ALPHA) != 0 && alpha == 0)
                    return true;
            }
            if ((ex & WS_EX_TOOLWINDOW) != 0 && (ex & WS_EX_APPWINDOW) == 0)
                return true;
            return false;
        }

        private static bool IsFullscreenOnMonitor(IntPtr hwnd, RECT visRc, RECT mr, RECT wr, out bool hasCaption)
        {
            const int GWL_STYLE = -16;
            const int WS_CAPTION = 0x00C00000;
            hasCaption = false;
            bool coversMon = visRc.Left <= mr.Left + 2
                && visRc.Top <= mr.Top + 2
                && visRc.Right >= mr.Right - 2
                && visRc.Bottom >= mr.Bottom - 2;
            if (!coversMon)
                return false;
            int style = GetWindowLongW(hwnd, GWL_STYLE);
            hasCaption = (style & WS_CAPTION) == WS_CAPTION;
            bool workEqualsMon = mr.Left == wr.Left && mr.Top == wr.Top && mr.Right == wr.Right && mr.Bottom == wr.Bottom;
            // Fullscreen / borderless covers full rcMonitor without standard titlebar,
            // OR covers full rcMonitor when work area is smaller (taskbar / reserved bar),
            // OR covers full rcMonitor without being a normal maximized captioned window.
            return !hasCaption || !workEqualsMon || !IsZoomed(hwnd);
        }

        private static bool IsMaximizedOnMonitor(IntPtr hwnd, RECT visRc, RECT wr)
        {
            bool coversWork = visRc.Left <= wr.Left + 8
                && visRc.Top <= wr.Top + 8
                && visRc.Right >= wr.Right - 8
                && visRc.Bottom >= wr.Bottom - 8;
            return IsZoomed(hwnd) || coversWork;
        }

        private static bool RectIntersectsTarget(RECT mr, int reqX, int reqY, int reqW, int reqH, IntPtr fallbackMon, IntPtr winMon)
        {
            if (reqW > 0 && reqH > 0)
            {
                int ix0 = Math.Max(mr.Left, reqX);
                int iy0 = Math.Max(mr.Top, reqY);
                int ix1 = Math.Min(mr.Right, reqX + reqW);
                int iy1 = Math.Min(mr.Bottom, reqY + reqH);
                if (ix1 > ix0 && iy1 > iy0)
                    return true;
                if (fallbackMon != IntPtr.Zero)
                    return winMon == fallbackMon;
                return false;
            }
            if (fallbackMon != IntPtr.Zero)
                return winMon == fallbackMon;
            return true;
        }

        private static void RunIsFullscreen(int reqX, int reqY, int reqW, int reqH)
        {
            try { SetProcessDpiAwarenessContext(new IntPtr(-4)); } catch { }
            bool isFs = false;
            bool isMax = false;
            string reason = "";
            string fgClass = "";

            // Resolve cursor monitor as fallback (for bare invocations or mixed-DPI virtual coordinate skew)
            IntPtr fallbackMon = IntPtr.Zero;
            try
            {
                bool reqMatchedAnyMon = false;
                if (reqW > 0 && reqH > 0)
                {
                    EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, (IntPtr hm, IntPtr hdc, ref RECT r, IntPtr data) =>
                    {
                        int ix0 = Math.Max(r.Left, reqX);
                        int iy0 = Math.Max(r.Top, reqY);
                        int ix1 = Math.Min(r.Right, reqX + reqW);
                        int iy1 = Math.Min(r.Bottom, reqY + reqH);
                        if (ix1 > ix0 && iy1 > iy0) { reqMatchedAnyMon = true; return false; }
                        return true;
                    }, IntPtr.Zero);
                }
                if (!reqMatchedAnyMon)
                {
                    POINT cp;
                    if (GetCursorPos(out cp))
                        fallbackMon = MonitorFromPoint(cp, 2); // MONITOR_DEFAULTTONEAREST
                }
            }
            catch { }

            try
            {
                int quns = 0;
                if (SHQueryUserNotificationState(out quns) == 0)
                {
                    // QUNS_RUNNING_D3D_FULL_SCREEN (3) or QUNS_PRESENTATION_MODE (4)
                    if (quns == 3 || quns == 4)
                    {
                        isFs = true;
                        reason = quns == 3 ? "d3d_fullscreen" : "presentation";
                    }
                }
            }
            catch { }

            // Suppress while Alt is physically held (Alt+Tab initiation / preview before switcher activates)
            if (!isFs)
            {
                try
                {
                    const int VK_MENU = 0x12;
                    if ((GetAsyncKeyState(VK_MENU) & 0x8000) != 0)
                    {
                        isFs = true;
                        reason = "alt_held";
                    }
                }
                catch { }
            }

            var ignoredProcCache = new Dictionary<uint, bool>(16);

            // Check foreground window first (Alt+Tab switcher or focused fullscreen/borderless app)
            if (!isFs)
            {
                try
                {
                    IntPtr fg = GetForegroundWindow();
                    if (fg != IntPtr.Zero && IsWindow(fg) && IsWindowVisible(fg) && !IsIconic(fg) && !IsWindowCloaked(fg))
                    {
                        var cls = new StringBuilder(128);
                        GetClassNameW(fg, cls, cls.Capacity);
                        fgClass = cls.ToString();

                        if (IsTaskSwitcherClass(fgClass))
                        {
                            isFs = true;
                            reason = "alt_tab_switcher";
                        }
                        else if (!IsIgnoredFullscreenShellClass(fgClass) && !IsNonAppOverlayWindow(fg))
                        {
                            RECT visRc;
                            if (GetVisualWindowRect(fg, out visRc))
                            {
                                IntPtr hMon = MonitorFromWindow(fg, 2); // MONITOR_DEFAULTTONEAREST
                                var mi = new MONITORINFO { cbSize = Marshal.SizeOf(typeof(MONITORINFO)) };
                                if (hMon != IntPtr.Zero && GetMonitorInfoW(hMon, ref mi)
                                    && RectIntersectsTarget(mi.rcMonitor, reqX, reqY, reqW, reqH, fallbackMon, hMon))
                                {
                                    bool hasCaption;
                                    bool candFs = IsFullscreenOnMonitor(fg, visRc, mi.rcMonitor, mi.rcWork, out hasCaption);
                                    bool candMax = !candFs && IsMaximizedOnMonitor(fg, visRc, mi.rcWork);
                                    if ((candFs || candMax) && !IsIgnoredFullscreenProcess(fg, ignoredProcCache))
                                    {
                                        if (candFs)
                                        {
                                            isFs = true;
                                            reason = hasCaption ? "fullscreen_cover" : "borderless_fullscreen";
                                        }
                                        else
                                        {
                                            isMax = true;
                                            reason = IsZoomed(fg) ? "maximized" : "workarea_cover";
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                catch { }
            }

            // Walk visible Z-order top-to-bottom on target monitor:
            // catches visible Alt+Tab switchers, unfocused borderless fullscreen windows, and visible maximized windows
            // (e.g. after clicking the top bar, taskbar, a small floating dialog, or focusing another monitor).
            // Stops at the desktop icon layer (SHELLDLL_DefView) so Win+D (Show Desktop) still allows right-edge hover.
            if (!isFs && !isMax)
            {
                try
                {
                    var clsBuf = new StringBuilder(128);
                    EnumWindows((IntPtr hwnd, IntPtr lParam) =>
                    {
                        if (!IsWindowVisible(hwnd) || IsIconic(hwnd) || IsWindowCloaked(hwnd))
                            return true;

                        RECT visRc;
                        if (!GetVisualWindowRect(hwnd, out visRc))
                            return true;
                        int w = visRc.Right - visRc.Left;
                        int h = visRc.Bottom - visRc.Top;
                        if (w < 32 || h < 32)
                            return true;

                        clsBuf.Clear();
                        GetClassNameW(hwnd, clsBuf, clsBuf.Capacity);
                        string cls = clsBuf.ToString();

                        if (IsTaskSwitcherClass(cls))
                        {
                            isFs = true;
                            reason = "alt_tab_switcher";
                            fgClass = cls;
                            return false;
                        }

                        // Reaching the desktop shell icon layer means the desktop is shown above any windows below it (e.g. Win+D)
                        if ((cls == "Progman" || cls == "WorkerW")
                            && FindWindowExW(hwnd, IntPtr.Zero, "SHELLDLL_DefView", null) != IntPtr.Zero)
                            return false;

                        if (IsIgnoredFullscreenShellClass(cls) || IsNonAppOverlayWindow(hwnd))
                            return true;

                        IntPtr hMon = MonitorFromWindow(hwnd, 2); // MONITOR_DEFAULTTONEAREST
                        var mi = new MONITORINFO { cbSize = Marshal.SizeOf(typeof(MONITORINFO)) };
                        if (hMon == IntPtr.Zero || !GetMonitorInfoW(hMon, ref mi))
                            return true;
                        if (!RectIntersectsTarget(mi.rcMonitor, reqX, reqY, reqW, reqH, fallbackMon, hMon))
                            return true;

                        bool hasCaption;
                        bool candFs = IsFullscreenOnMonitor(hwnd, visRc, mi.rcMonitor, mi.rcWork, out hasCaption);
                        bool candMax = !candFs && IsMaximizedOnMonitor(hwnd, visRc, mi.rcWork);
                        if (!candFs && !candMax)
                            return true;

                        if (IsIgnoredFullscreenProcess(hwnd, ignoredProcCache))
                            return true;

                        if (candFs)
                        {
                            isFs = true;
                            reason = hasCaption ? "fullscreen_cover_unfocused" : "borderless_fullscreen_unfocused";
                            fgClass = cls;
                            return false;
                        }

                        isMax = true;
                        reason = IsZoomed(hwnd) ? "maximized_unfocused" : "workarea_cover_unfocused";
                        fgClass = cls;
                        return false;
                    }, IntPtr.Zero);
                }
                catch { }
            }

            bool blocked = isFs || isMax;
            var sb = new StringBuilder(200);
            sb.Append("{\"ok\":true,\"fullscreen\":").Append(isFs ? "true" : "false")
              .Append(",\"maximized\":").Append(isMax ? "true" : "false")
              .Append(",\"blocked\":").Append(blocked ? "true" : "false")
              .Append(",\"reason\":"); AppendJsonString(sb, reason);
            sb.Append(",\"className\":"); AppendJsonString(sb, fgClass);
            sb.Append('}');
            Console.WriteLine(sb.ToString());
        }

        private static void RunProbeActive()
        {
            bool hasTray = FindWindowW("WPETrayWindow", null) != IntPtr.Zero;
            bool running = hasTray || HasAnyProcessNamed("wallpaper64", "wallpaper32");
            IntPtr activeHwnd = running ? GetActiveWpeHwnd() : IntPtr.Zero;
            bool found = activeHwnd != IntPtr.Zero;
            var sb = new StringBuilder(512);
            sb.Append("{\"ok\":true,\"running\":").Append(running ? "true" : "false")
              .Append(",\"active\":").Append(found ? "true" : "false")
              .Append(",\"hwnd\":").Append(activeHwnd.ToInt64())
              .Append(",\"hasTray\":").Append(hasTray ? "true" : "false")
              .Append(",\"desktopLayout\":");
            AppendDesktopLayoutJson(sb);
            sb.Append('}');
            Console.WriteLine(sb.ToString());
        }

        private static void RunScanMtimes(string pipeDirs)
        {
            var epoch = new DateTime(1970, 1, 1, 0, 0, 0, DateTimeKind.Utc);
            var exts = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
            {
                ".jpg", ".jpeg", ".png", ".webp", ".bmp", ".gif", ".avif", ".jfif"
            };
            var sb = new StringBuilder(4096);
            sb.Append("{\"ok\":true,\"mtimes\":{");
            bool first = true;
            if (!string.IsNullOrEmpty(pipeDirs))
            {
                foreach (string raw in pipeDirs.Split(new[] { '|' }, StringSplitOptions.RemoveEmptyEntries))
                {
                    string dir = raw.Trim();
                    if (string.IsNullOrEmpty(dir) || !Directory.Exists(dir)) continue;
                    try
                    {
                        foreach (string f in Directory.EnumerateFiles(dir, "*.*", SearchOption.AllDirectories))
                        {
                            string ext = Path.GetExtension(f);
                            if (string.IsNullOrEmpty(ext) || !exts.Contains(ext)) continue;
                            try
                            {
                                string full = Path.GetFullPath(f).ToLowerInvariant();
                                long sec = (long)(File.GetLastWriteTimeUtc(f) - epoch).TotalSeconds;
                                if (!first) sb.Append(',');
                                first = false;
                                AppendJsonString(sb, full);
                                sb.Append(':').Append(sec);
                            }
                            catch { }
                        }
                    }
                    catch { }
                }
            }
            sb.Append("}}");
            Console.WriteLine(sb.ToString());
        }

        private static string DecodeB64OrRaw(string raw)
        {
            if (string.IsNullOrEmpty(raw)) return "";
            string t = raw.Trim();
            if (t.StartsWith("b64:", StringComparison.OrdinalIgnoreCase))
            {
                try
                {
                    byte[] bytes = Convert.FromBase64String(t.Substring(4));
                    return Encoding.UTF8.GetString(bytes).Trim();
                }
                catch { return ""; }
            }
            return t;
        }

        private static bool InvokeWeExe(string exePath, string rawArgs, int timeoutMs = 8000)
        {
            if (string.IsNullOrEmpty(exePath) || !File.Exists(exePath)) return false;
            try
            {
                // UseShellExecute=true prevents spawned WE / CEF child processes from inheriting our
                // stdout/stderr pipes (which otherwise hangs YASB's Process runner until timeout).
                var psi = new ProcessStartInfo
                {
                    FileName = exePath,
                    Arguments = rawArgs,
                    UseShellExecute = true,
                    WindowStyle = ProcessWindowStyle.Hidden
                };
                using (var p = Process.Start(psi))
                {
                    if (p != null) return p.WaitForExit(timeoutMs);
                }
            }
            catch { }
            return false;
        }

        private static void RunExitWe(int timeoutMs)
        {
            int capMs = Math.Max(500, Math.Min(15000, timeoutMs > 0 ? timeoutMs : 3500));
            if (!HasAnyProcessNamed("wallpaper64", "wallpaper32"))
            {
                Console.WriteLine("{\"ok\":true,\"wasRunning\":false,\"exited\":true,\"sentClose\":false}");
                return;
            }

            bool sentClose = false;
            bool exited = false;
            bool muxOk;
            Mutex mux = AcquireWeControlMutex(2500, out muxOk);
            try
            {
                IntPtr evHwnd = FindWindowW("WPEEventWindow", null);
                if (evHwnd != IntPtr.Zero && IsWindow(evHwnd))
                {
                    if (PostMessageW(evHwnd, WM_CLOSE, IntPtr.Zero, IntPtr.Zero))
                        sentClose = true;
                }
                else
                {
                    foreach (string pname in new[] { "wallpaper64", "wallpaper32" })
                    {
                        try
                        {
                            foreach (Process p in Process.GetProcessesByName(pname))
                            {
                                try { if (p.CloseMainWindow()) sentClose = true; } catch { }
                                try { p.Dispose(); } catch { }
                            }
                        }
                        catch { }
                    }
                }

                var sw = Stopwatch.StartNew();
                long lastPostMs = sentClose ? 0 : -1000;
                while (sw.ElapsedMilliseconds < capMs)
                {
                    if (!HasAnyProcessNamed("wallpaper64", "wallpaper32"))
                    {
                        exited = true;
                        break;
                    }
                    if (!sentClose || (sw.ElapsedMilliseconds - lastPostMs >= 900))
                    {
                        IntPtr retryHwnd = FindWindowW("WPEEventWindow", null);
                        if (retryHwnd != IntPtr.Zero && IsWindow(retryHwnd))
                        {
                            if (PostMessageW(retryHwnd, WM_CLOSE, IntPtr.Zero, IntPtr.Zero))
                            {
                                sentClose = true;
                                lastPostMs = sw.ElapsedMilliseconds;
                            }
                        }
                    }
                    Thread.Sleep(50);
                }
                if (!exited && !HasAnyProcessNamed("wallpaper64", "wallpaper32"))
                    exited = true;
                if (exited)
                    Thread.Sleep(120);
            }
            finally
            {
                ReleaseWeControlMutex(mux, muxOk);
            }

            Console.WriteLine(
                "{\"ok\":true,\"wasRunning\":true,\"exited\":" + (exited ? "true" : "false") +
                ",\"sentClose\":" + (sentClose ? "true" : "false") + "}");
        }

        private static string NormalizeProjectDirLower(string rawPath)
        {
            if (string.IsNullOrEmpty(rawPath)) return "";
            try
            {
                string trimmed = rawPath.Trim().Replace('/', '\\');
                string full = Path.GetFullPath(trimmed);
                if (File.Exists(full) || full.EndsWith(".json", StringComparison.OrdinalIgnoreCase))
                    full = Path.GetDirectoryName(full) ?? "";
                return full.TrimEnd('\\', '/').ToLowerInvariant();
            }
            catch
            {
                return "";
            }
        }

        private static bool DirMatchesTargetLower(string dirLower, string targetDirLower)
        {
            if (string.IsNullOrEmpty(dirLower) || string.IsNullOrEmpty(targetDirLower)) return false;
            return string.Equals(dirLower, targetDirLower, StringComparison.Ordinal)
                || dirLower.StartsWith(targetDirLower + "\\", StringComparison.Ordinal);
        }

        private static void RunApplyProps(string weExe, string weDir, string rawPayload, int monitor, string expectedProjectPath)
        {
            if (!IsWeProcessRunning(true))
            {
                WriteError("Wallpaper Engine is not running");
                return;
            }
            if (!IsWpeDesktopActive())
            {
                Console.WriteLine("{\"ok\":true,\"skipped\":true,\"reason\":\"not_active\"}");
                return;
            }
            string json = DecodeB64OrRaw(rawPayload);
            if (string.IsNullOrEmpty(json) || !json.StartsWith("{") || !json.EndsWith("}"))
            {
                WriteError("Invalid properties JSON");
                return;
            }
            json = json.Replace("\r", " ").Replace("\n", " ");
            if (json.IndexOf(")~END", StringComparison.Ordinal) >= 0)
                json = json.Replace(")~END", "\\u0029~END");

            List<int> targetMonitors = null;
            if (!string.IsNullOrEmpty(expectedProjectPath))
            {
                string targetDirLower = NormalizeProjectDirLower(expectedProjectPath);
                if (string.IsNullOrEmpty(targetDirLower))
                {
                    Console.WriteLine("{\"ok\":true,\"skipped\":true,\"reason\":\"target_not_active\"}");
                    return;
                }
                string cfgDir = "";
                try
                {
                    if (!string.IsNullOrEmpty(weExe))
                        cfgDir = Path.GetDirectoryName(weExe) ?? "";
                }
                catch { }
                if (string.IsNullOrEmpty(cfgDir) || !File.Exists(Path.Combine(cfgDir, "config.json")))
                    cfgDir = weDir ?? "";
                string cfgPath = !string.IsNullOrEmpty(cfgDir) ? Path.Combine(cfgDir, "config.json") : "";

                Dictionary<int, string> monDirs;
                List<string> activeDirs;
                bool cfgOk;
                ReadWeSelectedMonitorDirs(cfgPath, out monDirs, out activeDirs, out cfgOk);
                if (!cfgOk || activeDirs.Count == 0)
                {
                    Console.WriteLine("{\"ok\":true,\"skipped\":true,\"reason\":\"target_not_active\"}");
                    return;
                }
                if (monitor >= 0)
                {
                    string monDir;
                    bool matched = monDirs.TryGetValue(monitor, out monDir)
                        ? DirMatchesTargetLower(monDir, targetDirLower)
                        : SelectedDirsMatchTarget(activeDirs, targetDirLower);
                    if (!matched)
                    {
                        Console.WriteLine("{\"ok\":true,\"skipped\":true,\"reason\":\"target_not_active\"}");
                        return;
                    }
                }
                else
                {
                    var matchedMons = new List<int>();
                    foreach (var kv in monDirs)
                    {
                        if (DirMatchesTargetLower(kv.Value, targetDirLower))
                            matchedMons.Add(kv.Key);
                    }
                    if (monDirs.Count > 0)
                    {
                        if (matchedMons.Count == 0)
                        {
                            Console.WriteLine("{\"ok\":true,\"skipped\":true,\"reason\":\"target_not_active\"}");
                            return;
                        }
                        if (matchedMons.Count < monDirs.Count)
                        {
                            matchedMons.Sort();
                            targetMonitors = matchedMons;
                        }
                    }
                    else if (!SelectedDirsMatchTarget(activeDirs, targetDirLower))
                    {
                        Console.WriteLine("{\"ok\":true,\"skipped\":true,\"reason\":\"target_not_active\"}");
                        return;
                    }
                }
            }

            bool ok = true;
            if (targetMonitors != null && targetMonitors.Count > 0)
            {
                for (int i = 0; i < targetMonitors.Count; i++)
                {
                    string rawArgs = "-control applyProperties -properties RAW~(" + json + ")~END -monitor "
                        + targetMonitors[i].ToString(CultureInfo.InvariantCulture);
                    if (!InvokeWeExe(weExe, rawArgs))
                        ok = false;
                }
            }
            else
            {
                string rawArgs = "-control applyProperties -properties RAW~(" + json + ")~END";
                if (monitor >= 0) rawArgs += " -monitor " + monitor.ToString(CultureInfo.InvariantCulture);
                ok = InvokeWeExe(weExe, rawArgs);
            }

            var sb = new StringBuilder();
            sb.Append("{\"ok\":").Append(ok ? "true" : "false").Append(",\"applied\":");
            AppendJsonString(sb, json);
            sb.Append("}");
            Console.WriteLine(sb.ToString());
        }

        private static int SkipJsonWs(string s, int i, int end)
        {
            while (i < end)
            {
                char c = s[i];
                if (c != ' ' && c != '\t' && c != '\r' && c != '\n') break;
                i++;
            }
            return i;
        }

        private static bool TryReadJsonString(string s, ref int i, int end, out string val)
        {
            val = "";
            i = SkipJsonWs(s, i, end);
            if (i >= end || s[i] != '"') return false;
            i++;
            var sb = new StringBuilder();
            while (i < end)
            {
                char c = s[i++];
                if (c == '"') { val = sb.ToString(); return true; }
                if (c == '\\' && i < end)
                {
                    char e = s[i++];
                    switch (e)
                    {
                        case '"': sb.Append('"'); break;
                        case '\\': sb.Append('\\'); break;
                        case '/': sb.Append('/'); break;
                        case 'b': sb.Append('\b'); break;
                        case 'f': sb.Append('\f'); break;
                        case 'n': sb.Append('\n'); break;
                        case 'r': sb.Append('\r'); break;
                        case 't': sb.Append('\t'); break;
                        case 'u':
                            if (i + 4 <= end)
                            {
                                int code;
                                if (int.TryParse(s.Substring(i, 4), NumberStyles.HexNumber, CultureInfo.InvariantCulture, out code))
                                    sb.Append((char)code);
                                i += 4;
                            }
                            break;
                        default: sb.Append(e); break;
                    }
                }
                else
                {
                    sb.Append(c);
                }
            }
            return false;
        }

        private static int SkipJsonValue(string s, int i, int end)
        {
            i = SkipJsonWs(s, i, end);
            if (i >= end) return end;
            char c = s[i];
            if (c == '"')
            {
                i++;
                while (i < end)
                {
                    char ch = s[i++];
                    if (ch == '\\') { if (i < end) i++; }
                    else if (ch == '"') break;
                }
                return i;
            }
            if (c == '{' || c == '[')
            {
                int depth = 1;
                i++;
                while (i < end && depth > 0)
                {
                    char ch = s[i++];
                    if (ch == '"')
                    {
                        while (i < end)
                        {
                            char sc = s[i++];
                            if (sc == '\\') { if (i < end) i++; }
                            else if (sc == '"') break;
                        }
                    }
                    else if (ch == '{' || ch == '[') depth++;
                    else if (ch == '}' || ch == ']') depth--;
                }
                return i;
            }
            while (i < end)
            {
                char ch = s[i];
                if (ch == ',' || ch == '}' || ch == ']' || ch == ' ' || ch == '\t' || ch == '\r' || ch == '\n') break;
                i++;
            }
            return i;
        }

        private static bool TryFindJsonMember(string s, int objStart, int objEnd, string targetKey, out int valStart, out int valEnd)
        {
            valStart = 0; valEnd = 0;
            int i = SkipJsonWs(s, objStart, objEnd);
            if (i >= objEnd || s[i] != '{') return false;
            int close = SkipJsonValue(s, i, objEnd);
            int limit = (close > i && s[close - 1] == '}') ? close - 1 : objEnd;
            i++;
            while (i < limit)
            {
                i = SkipJsonWs(s, i, limit);
                if (i >= limit || s[i] == '}') break;
                if (s[i] == ',') { i++; continue; }
                string key;
                if (!TryReadJsonString(s, ref i, limit, out key)) break;
                i = SkipJsonWs(s, i, limit);
                if (i >= limit || s[i] != ':') break;
                i = SkipJsonWs(s, i + 1, limit);
                int ve = SkipJsonValue(s, i, limit);
                if (string.Equals(key, targetKey, StringComparison.Ordinal))
                {
                    valStart = i;
                    valEnd = ve;
                    return true;
                }
                i = ve;
            }
            return false;
        }

        private static string ReadJsonStringMember(string s, int objStart, int objEnd, string targetKey)
        {
            int vs, ve;
            if (!TryFindJsonMember(s, objStart, objEnd, targetKey, out vs, out ve)) return "";
            int p = vs;
            string v;
            if (TryReadJsonString(s, ref p, ve, out v)) return v;
            return "";
        }

        private static bool TryReadSelectedDirs(string s, int profileStart, int profileEnd, out List<string> dirsLower)
        {
            Dictionary<int, string> ignored;
            return TryReadSelectedMonitorDirs(s, profileStart, profileEnd, out ignored, out dirsLower);
        }

        private static bool TryReadSelectedMonitorDirs(
            string s,
            int profileStart,
            int profileEnd,
            out Dictionary<int, string> monDirsLower,
            out List<string> dirsLower)
        {
            monDirsLower = new Dictionary<int, string>();
            dirsLower = new List<string>();
            int gs, ge, wcs, wce, ss, se;
            if (!TryFindJsonMember(s, profileStart, profileEnd, "general", out gs, out ge)) return false;
            if (!TryFindJsonMember(s, gs, ge, "wallpaperconfig", out wcs, out wce)) return false;
            if (!TryFindJsonMember(s, wcs, wce, "selectedwallpapers", out ss, out se)) return false;
            int i = SkipJsonWs(s, ss, se);
            if (i >= se || s[i] != '{') return false;
            int close = SkipJsonValue(s, i, se);
            int limit = (close > i && s[close - 1] == '}') ? close - 1 : se;
            i++;
            while (i < limit)
            {
                i = SkipJsonWs(s, i, limit);
                if (i >= limit || s[i] == '}') break;
                if (s[i] == ',') { i++; continue; }
                string mk;
                if (!TryReadJsonString(s, ref i, limit, out mk)) break;
                i = SkipJsonWs(s, i, limit);
                if (i >= limit || s[i] != ':') break;
                int vs = SkipJsonWs(s, i + 1, limit);
                int ve = SkipJsonValue(s, vs, limit);
                string file = ReadJsonStringMember(s, vs, ve, "file");
                if (!string.IsNullOrEmpty(file))
                {
                    try
                    {
                        string norm = file.Replace('/', '\\').Trim();
                        string dir = Path.GetDirectoryName(norm);
                        if (!string.IsNullOrEmpty(dir))
                        {
                            string dl = dir.TrimEnd('\\', '/').ToLowerInvariant();
                            if (!string.IsNullOrEmpty(dl))
                            {
                                if (!dirsLower.Contains(dl))
                                    dirsLower.Add(dl);
                                if (!string.IsNullOrEmpty(mk) && mk.StartsWith("Monitor", StringComparison.OrdinalIgnoreCase))
                                {
                                    int mIdx;
                                    if (int.TryParse(mk.Substring(7), NumberStyles.Integer, CultureInfo.InvariantCulture, out mIdx) && mIdx >= 0)
                                        monDirsLower[mIdx] = dl;
                                }
                            }
                        }
                    }
                    catch { }
                }
                i = ve;
            }
            return dirsLower.Count > 0;
        }

        private static bool SelectedDirsMatchTarget(List<string> dirsLower, string targetDirLower)
        {
            if (dirsLower == null || dirsLower.Count == 0 || string.IsNullOrEmpty(targetDirLower)) return false;
            string prefix = targetDirLower + "\\";
            for (int i = 0; i < dirsLower.Count; i++)
            {
                string d = dirsLower[i];
                if (string.Equals(d, targetDirLower, StringComparison.Ordinal)
                    || d.StartsWith(prefix, StringComparison.Ordinal))
                    return true;
            }
            return false;
        }

        private static bool TryReadBrowseFadeMs(string s, int profileStart, int profileEnd, out bool hasTransition, out int fadeMs)
        {
            hasTransition = false;
            fadeMs = 0;
            int gs, ge, us, ue, bts, bte;
            if (!TryFindJsonMember(s, profileStart, profileEnd, "general", out gs, out ge)) return false;
            if (!TryFindJsonMember(s, gs, ge, "user", out us, out ue)) return false;
            if (!TryFindJsonMember(s, us, ue, "browsetransition", out bts, out bte)) return false;
            int ts, te;
            if (!TryFindJsonMember(s, bts, bte, "transition", out ts, out te)) return false;
            string tRaw = s.Substring(ts, te - ts).Trim();
            if (tRaw == "null") return false;
            string tStr = ReadJsonStringMember(s, bts, bte, "transition");
            if (tStr == "" && tRaw.StartsWith("\"")) return false;
            if (tStr == "" && !tRaw.StartsWith("\"")) tStr = tRaw;
            hasTransition = true;
            if (tStr == "-1" || tStr == "-2" || string.Equals(tStr, "none", StringComparison.OrdinalIgnoreCase))
            {
                fadeMs = 0;
                return true;
            }
            int tts, tte;
            int rawFade = 1000;
            if (TryFindJsonMember(s, bts, bte, "transitiontime", out tts, out tte))
            {
                string ttRaw = s.Substring(tts, tte - tts).Trim().Trim('"');
                int parsed;
                if (int.TryParse(ttRaw, NumberStyles.Integer, CultureInfo.InvariantCulture, out parsed) && parsed >= 0)
                    rawFade = parsed;
            }
            fadeMs = Math.Max(0, Math.Min(3000, rawFade));
            return true;
        }

        private static void ReadWeSelectedMonitorDirs(
            string cfgPath,
            out Dictionary<int, string> selectedMonitorDirsLower,
            out List<string> selectedDirsLower,
            out bool readOk)
        {
            int ignoredFade;
            ReadWeConfigStateCore(cfgPath, out selectedMonitorDirsLower, out selectedDirsLower, out ignoredFade, out readOk);
        }

        private static void ReadWeConfigState(string cfgPath, out List<string> selectedDirsLower, out int fadeMs, out bool readOk)
        {
            Dictionary<int, string> ignoredMon;
            ReadWeConfigStateCore(cfgPath, out ignoredMon, out selectedDirsLower, out fadeMs, out readOk);
        }

        private static void ReadWeConfigStateCore(
            string cfgPath,
            out Dictionary<int, string> selectedMonitorDirsLower,
            out List<string> selectedDirsLower,
            out int fadeMs,
            out bool readOk)
        {
            selectedMonitorDirsLower = new Dictionary<int, string>();
            selectedDirsLower = new List<string>();
            fadeMs = 0;
            readOk = false;
            if (string.IsNullOrEmpty(cfgPath) || !File.Exists(cfgPath)) return;
            string s;
            try
            {
                using (var fs = new FileStream(cfgPath, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                using (var sr = new StreamReader(fs, Encoding.UTF8))
                    s = sr.ReadToEnd();
            }
            catch { return; }
            if (string.IsNullOrEmpty(s)) return;
            int len = s.Length;
            int i = SkipJsonWs(s, 0, len);
            if (i >= len || s[i] != '{') return;
            int close = SkipJsonValue(s, i, len);
            int limit = (close > i && s[close - 1] == '}') ? close - 1 : len;
            i++;

            string curUser = Environment.UserName ?? "";
            int prefStart = 0, prefEnd = 0;
            bool hasPref = false;
            bool hasCurUser = false;
            bool prefHasSelected = false;
            int ownerStart = 0, ownerEnd = 0;
            bool hasOwner = false;
            List<string> ownerDirs = null;
            Dictionary<int, string> ownerMonDirs = null;

            while (i < limit)
            {
                i = SkipJsonWs(s, i, limit);
                if (i >= limit || s[i] == '}') break;
                if (s[i] == ',') { i++; continue; }
                string key;
                if (!TryReadJsonString(s, ref i, limit, out key)) break;
                i = SkipJsonWs(s, i, limit);
                if (i >= limit || s[i] != ':') break;
                int vs = SkipJsonWs(s, i + 1, limit);
                int ve = SkipJsonValue(s, vs, limit);
                if (!string.Equals(key, "?installdirectory", StringComparison.OrdinalIgnoreCase) && vs < ve && s[vs] == '{')
                {
                    bool isCurUser = !string.IsNullOrEmpty(curUser) && string.Equals(key, curUser, StringComparison.OrdinalIgnoreCase);
                    Dictionary<int, string> monDirs;
                    List<string> dirs;
                    bool hasSel = TryReadSelectedMonitorDirs(s, vs, ve, out monDirs, out dirs);
                    if (isCurUser)
                    {
                        int gs, ge;
                        bool hasGen = TryFindJsonMember(s, vs, ve, "general", out gs, out ge);
                        if (hasGen)
                        {
                            prefStart = vs; prefEnd = ve; hasPref = true; hasCurUser = true;
                            selectedMonitorDirsLower = monDirs;
                            selectedDirsLower = dirs;
                            prefHasSelected = hasSel;
                        }
                    }
                    else if (!hasPref)
                    {
                        int gs, ge;
                        if (TryFindJsonMember(s, vs, ve, "general", out gs, out ge))
                        {
                            prefStart = vs; prefEnd = ve; hasPref = true;
                        }
                    }
                    if (hasSel && !hasOwner)
                    {
                        ownerStart = vs; ownerEnd = ve; ownerDirs = dirs; ownerMonDirs = monDirs; hasOwner = true;
                    }
                }
                i = ve;
            }
            if (!hasCurUser && selectedDirsLower.Count == 0 && ownerDirs != null)
            {
                selectedDirsLower = ownerDirs;
                if (ownerMonDirs != null) selectedMonitorDirsLower = ownerMonDirs;
            }
            bool hasTrans = false;
            if (hasCurUser)
            {
                TryReadBrowseFadeMs(s, prefStart, prefEnd, out hasTrans, out fadeMs);
            }
            else
            {
                if (hasPref && prefHasSelected)
                    TryReadBrowseFadeMs(s, prefStart, prefEnd, out hasTrans, out fadeMs);
                if (!hasTrans && hasOwner)
                    TryReadBrowseFadeMs(s, ownerStart, ownerEnd, out hasTrans, out fadeMs);
                if (!hasTrans && hasPref && !prefHasSelected)
                    TryReadBrowseFadeMs(s, prefStart, prefEnd, out hasTrans, out fadeMs);
            }
            readOk = true;
        }

        private static string ResolveFallbackProjectPreview(string dir, string declPreview)
        {
            if (!string.IsNullOrEmpty(declPreview))
            {
                try
                {
                    string p = Path.Combine(dir, declPreview);
                    if (File.Exists(p)) return Path.GetFullPath(p);
                }
                catch { }
            }
            foreach (string name in new[] { "preview.jpg", "preview.png", "preview.webp", "preview.jpeg", "preview.gif" })
            {
                try
                {
                    string cand = Path.Combine(dir, name);
                    if (File.Exists(cand)) return Path.GetFullPath(cand);
                }
                catch { }
            }
            return "";
        }

        private static Process StartWeExeAsync(string exePath, string rawArgs)
        {
            if (string.IsNullOrEmpty(exePath) || !File.Exists(exePath)) return null;
            try
            {
                // UseShellExecute=true prevents the detached WE CLI process from inheriting our
                // stdout/stderr pipes (otherwise callers block waiting for EOF until WE CLI exits).
                var psi = new ProcessStartInfo
                {
                    FileName = exePath,
                    Arguments = rawArgs,
                    UseShellExecute = true,
                    WindowStyle = ProcessWindowStyle.Hidden
                };
                return Process.Start(psi);
            }
            catch { return null; }
        }

        private const uint SMTO_BLOCK = 0x0001U;
        private const uint SMTO_ABORTIFHUNG = 0x0002U;
        private const string WeControlMutexName = @"Local\MatterWeControlMutex";

        private static bool IsWindowResponsive(IntPtr hwnd, int timeoutMs = 450)
        {
            if (hwnd == IntPtr.Zero || !IsWindow(hwnd)) return false;
            try
            {
                if (IsHungAppWindow(hwnd)) return false;
                IntPtr res;
                IntPtr ok = SendMessageTimeoutW(hwnd, 0, IntPtr.Zero, IntPtr.Zero, SMTO_ABORTIFHUNG | SMTO_BLOCK, (uint)Math.Max(50, timeoutMs), out res);
                return ok != IntPtr.Zero;
            }
            catch
            {
                return false;
            }
        }

        private static bool IsWeUiResponsive(int timeoutMs = 450)
        {
            IntPtr tray = FindWindowW("WPETrayWindow", null);
            return tray != IntPtr.Zero && IsWindowResponsive(tray, timeoutMs);
        }

        private static Mutex AcquireWeControlMutex(int timeoutMs, out bool acquired)
        {
            acquired = false;
            try
            {
                var m = new Mutex(false, WeControlMutexName);
                try
                {
                    acquired = m.WaitOne(Math.Max(0, timeoutMs));
                }
                catch (AbandonedMutexException)
                {
                    acquired = true;
                }
                if (!acquired)
                {
                    try { m.Dispose(); } catch { }
                    return null;
                }
                return m;
            }
            catch
            {
                return null;
            }
        }

        private static void ReleaseWeControlMutex(Mutex m, bool acquired)
        {
            if (m == null) return;
            if (acquired)
            {
                try { m.ReleaseMutex(); } catch { }
            }
            try { m.Dispose(); } catch { }
        }

        private static void ResetWeFaultyShutdownRegistry()
        {
            try
            {
                using (RegistryKey key = Registry.CurrentUser.OpenSubKey(@"Software\WallpaperEngine", true))
                {
                    if (key != null)
                        key.SetValue("faultyShutdown", 0, RegistryValueKind.DWord);
                }
            }
            catch { }
        }

        private static bool RecoverHungWallpaperEngine(string weExe, int maxWaitMs = 5500)
        {
            if (string.IsNullOrEmpty(weExe) || !File.Exists(weExe)) return false;
            bool acquired;
            Mutex m = AcquireWeControlMutex(3000, out acquired);
            try
            {
                foreach (string pname in new[] { "wallpaper64", "wallpaper32", "webwallpaper64", "webwallpaper32" })
                {
                    try
                    {
                        foreach (Process p in Process.GetProcessesByName(pname))
                        {
                            try { p.Kill(); } catch { }
                            try { p.Dispose(); } catch { }
                        }
                    }
                    catch { }
                }

                var exitSw = Stopwatch.StartNew();
                while (exitSw.ElapsedMilliseconds < 2200)
                {
                    if (!IsWeProcessRunning(false))
                        break;
                    Thread.Sleep(40);
                }

                ResetWeFaultyShutdownRegistry();
                Process launched = StartWeExeAsync(weExe, "");
                if (launched != null) { try { launched.Dispose(); } catch { } }

                var waitSw = Stopwatch.StartNew();
                while (waitSw.ElapsedMilliseconds < maxWaitMs)
                {
                    if (IsWeUiResponsive(400))
                    {
                        Thread.Sleep(260);
                        return true;
                    }
                    Thread.Sleep(80);
                }
                return IsWeUiResponsive(400);
            }
            finally
            {
                ReleaseWeControlMutex(m, acquired);
            }
        }

        private static string ComputeMd5Key16(string normLower)
        {
            using (var md5 = MD5.Create())
            {
                byte[] hash = md5.ComputeHash(Encoding.UTF8.GetBytes(normLower ?? ""));
                var sb = new StringBuilder(16);
                for (int i = 0; i < 8 && i < hash.Length; i++)
                    sb.Append(hash[i].ToString("x2", CultureInfo.InvariantCulture));
                return sb.ToString();
            }
        }

        private static bool CaptureHwndToJpeg(
            IntPtr hwnd,
            string outPath,
            int maxDim,
            out int outW,
            out int outH,
            out double meanLuma,
            out double stdLuma,
            out double meanEdge,
            bool rejectBlank = true,
            Rectangle? cropRect = null)
        {
            byte[] ignored;
            return CaptureHwndToJpeg(hwnd, outPath, maxDim, out outW, out outH, out meanLuma, out stdLuma, out meanEdge, rejectBlank, cropRect, out ignored, false);
        }

        private static bool CaptureHwndToJpeg(
            IntPtr hwnd,
            string outPath,
            int maxDim,
            out int outW,
            out int outH,
            out double meanLuma,
            out double stdLuma,
            out double meanEdge,
            bool rejectBlank,
            Rectangle? cropRect,
            out byte[] rgbGrid,
            bool collectRgb,
            byte[] rejectRgb1 = null,
            byte[] rejectRgb2 = null,
            double minRejectMad = 7.5,
            double minRichMean = 0.0,
            double minRichStd = 0.0,
            double minRichEdge = 0.0)
        {
            outW = 0;
            outH = 0;
            meanLuma = 0.0;
            stdLuma = 0.0;
            meanEdge = 0.0;
            rgbGrid = null;
            if (hwnd == IntPtr.Zero || !IsWindow(hwnd) || !IsWindowResponsive(hwnd, 350)) return false;

            RECT cr;
            int w = 0, h = 0;
            if (GetClientRect(hwnd, out cr))
            {
                w = cr.Right - cr.Left;
                h = cr.Bottom - cr.Top;
            }
            if (w < 16 || h < 16)
            {
                RECT wr;
                if (GetWindowRect(hwnd, out wr))
                {
                    w = wr.Right - wr.Left;
                    h = wr.Bottom - wr.Top;
                }
            }
            if (w < 16 || h < 16 || w > 8192 || h > 8192) return false;

            IntPtr hdcWin = GetDC(hwnd);
            if (hdcWin == IntPtr.Zero) return false;
            IntPtr memDc = IntPtr.Zero;
            IntPtr hBmp = IntPtr.Zero;
            IntPtr oldObj = IntPtr.Zero;
            try
            {
                memDc = CreateCompatibleDC(hdcWin);
                if (memDc == IntPtr.Zero) return false;
                hBmp = CreateCompatibleBitmap(hdcWin, w, h);
                if (hBmp == IntPtr.Zero) return false;
                oldObj = SelectObject(memDc, hBmp);

                bool printed = PrintWindow(hwnd, memDc, 2); // PW_RENDERFULLCONTENT
                if (!printed) printed = PrintWindow(hwnd, memDc, 0);
                if (!printed) return false;

                using (Bitmap rawBmp = Image.FromHbitmap(hBmp))
                {
                    Rectangle srcRect = new Rectangle(0, 0, rawBmp.Width, rawBmp.Height);
                    if (cropRect.HasValue)
                    {
                        Rectangle c = Rectangle.Intersect(srcRect, cropRect.Value);
                        if (c.Width >= 16 && c.Height >= 16)
                            srcRect = c;
                    }
                    bool isCropped = srcRect.X != 0 || srcRect.Y != 0
                        || srcRect.Width != rawBmp.Width || srcRect.Height != rawBmp.Height;

                    // Fast 24x14 luminance mean/std (+ optional RGB fingerprint) probe via LockBits
                    var fullRect = new Rectangle(0, 0, rawBmp.Width, rawBmp.Height);
                    BitmapData bd = rawBmp.LockBits(fullRect, ImageLockMode.ReadOnly, PixelFormat.Format32bppRgb);
                    try
                    {
                        int stride = Math.Abs(bd.Stride);
                        byte[] rowBuf = new byte[stride];
                        const int cols = 24;
                        const int rows = 14;
                        double[] grid = new double[rows * cols];
                        bool needRgb = collectRgb || rejectRgb1 != null || rejectRgb2 != null;
                        byte[] rgb = needRgb ? new byte[rows * cols * 3] : null;
                        double sum = 0.0;
                        double sumSq = 0.0;
                        int count = 0;
                        for (int r = 0; r < rows; r++)
                        {
                            // Sample interior 10%..90% so window chrome/borders never skew luminance variance
                            int y = srcRect.Y + Math.Min(srcRect.Height - 1, Math.Max(0, (int)((0.10 + 0.80 * ((r + 0.5) / rows)) * srcRect.Height)));
                            IntPtr rowPtr = new IntPtr(bd.Scan0.ToInt64() + (long)y * bd.Stride);
                            Marshal.Copy(rowPtr, rowBuf, 0, stride);
                            for (int c = 0; c < cols; c++)
                            {
                                int x = srcRect.X + Math.Min(srcRect.Width - 1, Math.Max(0, (int)((0.10 + 0.80 * ((c + 0.5) / cols)) * srcRect.Width)));
                                int off = x * 4;
                                if (off + 2 >= stride) continue;
                                byte bVal = rowBuf[off];
                                byte gVal = rowBuf[off + 1];
                                byte rVal = rowBuf[off + 2];
                                double luma = 0.114 * bVal + 0.587 * gVal + 0.299 * rVal;
                                int idx = r * cols + c;
                                grid[idx] = luma;
                                if (rgb != null)
                                {
                                    int ro = idx * 3;
                                    rgb[ro] = rVal;
                                    rgb[ro + 1] = gVal;
                                    rgb[ro + 2] = bVal;
                                }
                                sum += luma;
                                sumSq += luma * luma;
                                count++;
                            }
                        }
                        if (rgb != null && count == rows * cols)
                            rgbGrid = rgb;
                        if (count > 0)
                        {
                            meanLuma = sum / count;
                            double varL = (sumSq / count) - (meanLuma * meanLuma);
                            stdLuma = varL > 0.0 ? Math.Sqrt(varL) : 0.0;
                            double edgeSum = 0.0;
                            int edgeCnt = 0;
                            for (int r = 0; r < rows; r++)
                            {
                                for (int c = 0; c < cols; c++)
                                {
                                    double cur = grid[r * cols + c];
                                    if (c > 0) { edgeSum += Math.Abs(cur - grid[r * cols + (c - 1)]); edgeCnt++; }
                                    if (r > 0) { edgeSum += Math.Abs(cur - grid[(r - 1) * cols + c]); edgeCnt++; }
                                }
                            }
                            if (edgeCnt > 0) meanEdge = edgeSum / edgeCnt;
                        }
                    }
                    finally
                    {
                        rawBmp.UnlockBits(bd);
                    }

                    outW = srcRect.Width;
                    outH = srcRect.Height;
                    if (string.IsNullOrEmpty(outPath)) return true;
                    // Never write a pure-black / blank PrintWindow failure to disk!
                    if (rejectBlank && meanLuma < 4.0 && stdLuma < 3.0) return false;
                    // Reject low-detail / loading frames when richness floors are requested
                    if ((minRichMean > 0.0 && meanLuma < minRichMean)
                        || (minRichStd > 0.0 && stdLuma < minRichStd)
                        || (minRichEdge > 0.0 && meanEdge < minRichEdge))
                        return false;
                    // Reject static desktop wallpaper or stale pre-apply baseline frames BEFORE touching disk
                    if (rgbGrid != null)
                    {
                        if (rejectRgb1 != null)
                        {
                            double m1 = ComputeRgbMad(rgbGrid, rejectRgb1);
                            if (m1 >= 0.0 && m1 < minRejectMad) return false;
                        }
                        if (rejectRgb2 != null)
                        {
                            double m2 = ComputeRgbMad(rgbGrid, rejectRgb2);
                            if (m2 >= 0.0 && m2 < minRejectMad) return false;
                        }
                    }

                    int dstW = srcRect.Width;
                    int dstH = srcRect.Height;
                    if (maxDim > 0 && Math.Max(dstW, dstH) > maxDim)
                    {
                        double sc = (double)maxDim / (double)Math.Max(dstW, dstH);
                        dstW = Math.Max(1, (int)Math.Round(dstW * sc));
                        dstH = Math.Max(1, (int)Math.Round(dstH * sc));
                    }

                    string dir = Path.GetDirectoryName(outPath);
                    if (!string.IsNullOrEmpty(dir) && !Directory.Exists(dir))
                        Directory.CreateDirectory(dir);
                    SweepStaleTmpFiles(dir, Path.GetFileName(outPath));

                    string tmpPath = UniqueTmpPath(outPath);
                    try
                    {
                        ImageCodecInfo jpgEnc = GetJpegEncoder();
                        if (isCropped || dstW != rawBmp.Width || dstH != rawBmp.Height)
                        {
                            using (var scaled = new Bitmap(dstW, dstH, PixelFormat.Format24bppRgb))
                            {
                                using (Graphics g = Graphics.FromImage(scaled))
                                {
                                    g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                                    g.SmoothingMode = SmoothingMode.HighQuality;
                                    g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                                    g.DrawImage(rawBmp, new Rectangle(0, 0, dstW, dstH), srcRect, GraphicsUnit.Pixel);
                                }
                                if (jpgEnc != null)
                                {
                                    using (var ep = new EncoderParameters(1))
                                    {
                                        ep.Param[0] = new EncoderParameter(System.Drawing.Imaging.Encoder.Quality, 92L);
                                        scaled.Save(tmpPath, jpgEnc, ep);
                                    }
                                }
                                else
                                {
                                    scaled.Save(tmpPath, ImageFormat.Jpeg);
                                }
                            }
                        }
                        else
                        {
                            if (jpgEnc != null)
                            {
                                using (var ep = new EncoderParameters(1))
                                {
                                    ep.Param[0] = new EncoderParameter(System.Drawing.Imaging.Encoder.Quality, 92L);
                                    rawBmp.Save(tmpPath, jpgEnc, ep);
                                }
                            }
                            else
                            {
                                rawBmp.Save(tmpPath, ImageFormat.Jpeg);
                            }
                        }
                        AtomicReplaceFile(tmpPath, outPath);
                        outW = dstW;
                        outH = dstH;
                        return true;
                    }
                    finally
                    {
                        try { if (File.Exists(tmpPath)) File.Delete(tmpPath); } catch { }
                    }
                }
            }
            catch
            {
                return false;
            }
            finally
            {
                if (memDc != IntPtr.Zero && oldObj != IntPtr.Zero) SelectObject(memDc, oldObj);
                if (hBmp != IntPtr.Zero) DeleteObject(hBmp);
                if (memDc != IntPtr.Zero) DeleteDC(memDc);
                ReleaseDC(hwnd, hdcWin);
            }
        }

        // On Windows 10/11 (especially 24H2+), PrintWindow(PW_RENDERFULLCONTENT) on child windows like
        // WPEDesktopDX11Window / WPEDesktopCEFWindow / WPEVideoWallpaper returns solid black (0.0),
        // whereas their parent WorkerW (behind SHELLDLL_DefView -> zero desktop icons, zero YASB bar)
        // and CEF's `Intermediate D3D Window` child return the exact live desktop wallpaper frame!
        private static bool CaptureDesktopWpeToJpeg(
            IntPtr wpeHwnd,
            string outPath,
            int maxDim,
            out int outW,
            out int outH,
            out double meanLuma,
            out double stdLuma,
            out double meanEdge,
            bool rejectBlank = true)
        {
            byte[] ignored;
            return CaptureDesktopWpeToJpeg(wpeHwnd, outPath, maxDim, out outW, out outH, out meanLuma, out stdLuma, out meanEdge, rejectBlank, out ignored, false);
        }

        private static bool CaptureDesktopWpeToJpeg(
            IntPtr wpeHwnd,
            string outPath,
            int maxDim,
            out int outW,
            out int outH,
            out double meanLuma,
            out double stdLuma,
            out double meanEdge,
            bool rejectBlank,
            out byte[] rgbGrid,
            bool collectRgb = true,
            byte[] rejectRgb1 = null,
            byte[] rejectRgb2 = null,
            double minRejectMad = 7.5,
            double minRichMean = 0.0,
            double minRichStd = 0.0,
            double minRichEdge = 0.0)
        {
            outW = 0;
            outH = 0;
            meanLuma = 0.0;
            stdLuma = 0.0;
            meanEdge = 0.0;
            rgbGrid = null;
            if (wpeHwnd == IntPtr.Zero || !IsWindow(wpeHwnd)) return false;

            var candidates = new List<KeyValuePair<IntPtr, Rectangle?>>(4);

            // 1) Parent WorkerW (no SHELLDLL_DefView -> zero desktop icons; works for Scene, Web & Video!)
            IntPtr par = GetParent(wpeHwnd);
            if (par != IntPtr.Zero && IsWindow(par))
            {
                var pCls = new StringBuilder(64);
                GetClassNameW(par, pCls, pCls.Capacity);
                if (pCls.ToString() == "WorkerW"
                    && FindWindowExW(par, IntPtr.Zero, "SHELLDLL_DefView", null) == IntPtr.Zero)
                {
                    Rectangle? crop = null;
                    RECT pr, wr;
                    if (GetWindowRect(par, out pr) && GetWindowRect(wpeHwnd, out wr))
                    {
                        int parW = pr.Right - pr.Left;
                        int parH = pr.Bottom - pr.Top;
                        int relX = wr.Left - pr.Left;
                        int relY = wr.Top - pr.Top;
                        int relW = wr.Right - wr.Left;
                        int relH = wr.Bottom - wr.Top;
                        if (relW >= 16 && relH >= 16 && (relX > 0 || relY > 0 || relW < parW || relH < parH))
                        {
                            int cx = Math.Max(0, relX);
                            int cy = Math.Max(0, relY);
                            int cw = Math.Min(parW - cx, relW - Math.Max(0, -relX));
                            int ch = Math.Min(parH - cy, relH - Math.Max(0, -relY));
                            if (cw >= 16 && ch >= 16)
                                crop = new Rectangle(cx, cy, cw, ch);
                        }
                    }
                    candidates.Add(new KeyValuePair<IntPtr, Rectangle?>(par, crop));
                }
            }

            // 2) Visible CEF/Web GPU swapchain child (`Intermediate D3D Window`)
            IntPtr d3dChild = IntPtr.Zero;
            EnumChildWindows(wpeHwnd, (ch, lp) =>
            {
                if (!IsWindowVisible(ch)) return true;
                var cc = new StringBuilder(64);
                GetClassNameW(ch, cc, cc.Capacity);
                if (cc.ToString() == "Intermediate D3D Window")
                {
                    d3dChild = ch;
                    return false;
                }
                return true;
            }, IntPtr.Zero);
            if (d3dChild != IntPtr.Zero)
                candidates.Add(new KeyValuePair<IntPtr, Rectangle?>(d3dChild, null));

            // 3) Direct WPE child HWND fallback
            candidates.Add(new KeyValuePair<IntPtr, Rectangle?>(wpeHwnd, null));

            for (int i = 0; i < candidates.Count; i++)
            {
                int cw, ch;
                double mL, sL, eL;
                byte[] grid;
                bool ok = CaptureHwndToJpeg(
                    candidates[i].Key,
                    outPath,
                    maxDim,
                    out cw,
                    out ch,
                    out mL,
                    out sL,
                    out eL,
                    rejectBlank,
                    candidates[i].Value,
                    out grid,
                    collectRgb,
                    rejectRgb1,
                    rejectRgb2,
                    minRejectMad,
                    minRichMean,
                    minRichStd,
                    minRichEdge);
                if (ok && (!rejectBlank || !(mL < 4.0 && sL < 3.0)))
                {
                    outW = cw;
                    outH = ch;
                    meanLuma = mL;
                    stdLuma = sL;
                    meanEdge = eL;
                    rgbGrid = grid;
                    return true;
                }
                if (cw > 0 && ch > 0 && outW == 0)
                {
                    outW = cw;
                    outH = ch;
                    meanLuma = mL;
                    stdLuma = sL;
                    meanEdge = eL;
                    rgbGrid = grid;
                }
            }
            return false;
        }

        private static double ComputeRgbMad(byte[] a, byte[] b)
        {
            if (a == null || b == null || a.Length != b.Length || a.Length == 0) return -1.0;
            long sum = 0;
            for (int i = 0; i < a.Length; i++)
            {
                int d = a[i] - b[i];
                sum += d >= 0 ? d : -d;
            }
            return (double)sum / (double)a.Length;
        }

        // Compute the exact 24x14 interior RGB fingerprint of the Windows static desktop wallpaper
        // (matching Windows Fill/Span/Fit/Stretch/Center/Tile placement) so WaitForLiveWpeFrameReady
        // and snap capture reliably distinguish WE's frame-0 static wallpaper placeholder from live frames.
        private static byte[] SampleWindowsStaticBaselineFingerprint()
        {
            return SampleStaticBaselineFingerprintCore(null, true);
        }

        private static byte[] SampleImageBaselineFingerprint(string imagePath)
        {
            if (string.IsNullOrEmpty(imagePath) || !File.Exists(imagePath)) return null;
            return SampleStaticBaselineFingerprintCore(imagePath, false);
        }

        private static byte[] SampleStaticBaselineFingerprintCore(string explicitImagePath, bool includeWindowsStatic)
        {
            int sw = 0, sh = 0;
            try
            {
                sw = GetSystemMetrics(0); // SM_CXSCREEN
                sh = GetSystemMetrics(1); // SM_CYSCREEN
            }
            catch { }
            if (sw <= 0 || sh <= 0) { sw = 1920; sh = 1080; }

            string fitMode = "fill";
            byte bgR = 0, bgG = 0, bgB = 0;
            string regWall = "";
            if (includeWindowsStatic)
            {
                try
                {
                    using (var key = Registry.CurrentUser.OpenSubKey(@"Control Panel\Desktop"))
                    {
                        if (key != null)
                        {
                            string tile = (Convert.ToString(key.GetValue("TileWallpaper", "0"), CultureInfo.InvariantCulture) ?? "0").Trim();
                            string style = (Convert.ToString(key.GetValue("WallpaperStyle", "10"), CultureInfo.InvariantCulture) ?? "10").Trim();
                            if (tile == "1") fitMode = "tile";
                            else if (style == "0") fitMode = "center";
                            else if (style == "2") fitMode = "stretch";
                            else if (style == "6") fitMode = "fit";
                            else if (style == "22") fitMode = "span";
                            else fitMode = "fill";
                            regWall = (Convert.ToString(key.GetValue("WallPaper", ""), CultureInfo.InvariantCulture) ?? "").Trim();
                        }
                    }
                }
                catch { }
                try
                {
                    using (var key = Registry.CurrentUser.OpenSubKey(@"Control Panel\Colors"))
                    {
                        if (key != null)
                        {
                            string bg = (Convert.ToString(key.GetValue("Background", ""), CultureInfo.InvariantCulture) ?? "").Trim();
                            string[] parts = bg.Split(new[] { ' ', '\t' }, StringSplitOptions.RemoveEmptyEntries);
                            int r0, g0, b0;
                            if (parts.Length >= 3 && int.TryParse(parts[0], out r0) && int.TryParse(parts[1], out g0) && int.TryParse(parts[2], out b0))
                            {
                                bgR = (byte)Math.Max(0, Math.Min(255, r0));
                                bgG = (byte)Math.Max(0, Math.Min(255, g0));
                                bgB = (byte)Math.Max(0, Math.Min(255, b0));
                            }
                        }
                    }
                }
                catch { }
            }

            var paths = new List<string>(3);
            if (!string.IsNullOrEmpty(explicitImagePath) && File.Exists(explicitImagePath))
                paths.Add(explicitImagePath);
            if (includeWindowsStatic)
            {
                string appData = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
                string transcoded = !string.IsNullOrEmpty(appData)
                    ? Path.Combine(appData, @"Microsoft\Windows\Themes\TranscodedWallpaper")
                    : "";
                if (!string.IsNullOrEmpty(transcoded) && File.Exists(transcoded)) paths.Add(transcoded);
                if (!string.IsNullOrEmpty(regWall) && File.Exists(regWall)) paths.Add(regWall);
            }

            for (int pi = 0; pi < paths.Count; pi++)
            {
                try
                {
                    byte[] rawBytes = File.ReadAllBytes(paths[pi]);
                    if (rawBytes == null || rawBytes.Length < 64) continue;
                    using (var ms = new MemoryStream(rawBytes))
                    using (var srcImg = Image.FromStream(ms, false, false))
                    {
                        int iw = srcImg.Width;
                        int ih = srcImg.Height;
                        if (iw < 8 || ih < 8) continue;
                        using (var bmp = new Bitmap(iw, ih, PixelFormat.Format32bppRgb))
                        {
                            using (var g = Graphics.FromImage(bmp))
                            {
                                g.InterpolationMode = InterpolationMode.Bilinear;
                                g.DrawImage(srcImg, 0, 0, iw, ih);
                            }
                            var bd = bmp.LockBits(new Rectangle(0, 0, iw, ih), ImageLockMode.ReadOnly, PixelFormat.Format32bppRgb);
                            try
                            {
                                const int cols = 24;
                                const int rows = 14;
                                byte[] rgb = new byte[rows * cols * 3];
                                int stride = Math.Abs(bd.Stride);
                                byte[] rowBuf = new byte[stride];

                                double srcAsp = (double)iw / (double)ih;
                                double dstAsp = (double)sw / (double)sh;
                                double cropX = 0.0, cropY = 0.0, cropW = iw, cropH = ih;
                                double fitX = 0.0, fitY = 0.0, fitW = sw, fitH = sh;
                                if (fitMode == "fill" || fitMode == "span")
                                {
                                    if (srcAsp > dstAsp)
                                    {
                                        cropW = ih * dstAsp;
                                        cropX = (iw - cropW) * 0.5;
                                    }
                                    else
                                    {
                                        cropH = iw / dstAsp;
                                        cropY = (ih - cropH) * 0.5;
                                    }
                                }
                                else if (fitMode == "fit")
                                {
                                    double sc = Math.Min((double)sw / (double)iw, (double)sh / (double)ih);
                                    fitW = iw * sc;
                                    fitH = ih * sc;
                                    fitX = (sw - fitW) * 0.5;
                                    fitY = (sh - fitH) * 0.5;
                                }

                                int cachedPy = -1;
                                for (int r = 0; r < rows; r++)
                                {
                                    double v = 0.10 + 0.80 * ((r + 0.5) / rows);
                                    double sy = v * sh;
                                    for (int c = 0; c < cols; c++)
                                    {
                                        double u = 0.10 + 0.80 * ((c + 0.5) / cols);
                                        double sx = u * sw;
                                        int px = -1, py = -1;
                                        if (fitMode == "stretch")
                                        {
                                            px = (int)(u * iw);
                                            py = (int)(v * ih);
                                        }
                                        else if (fitMode == "fit")
                                        {
                                            if (sx >= fitX && sx < fitX + fitW && sy >= fitY && sy < fitY + fitH)
                                            {
                                                px = (int)(((sx - fitX) / Math.Max(1.0, fitW)) * iw);
                                                py = (int)(((sy - fitY) / Math.Max(1.0, fitH)) * ih);
                                            }
                                        }
                                        else if (fitMode == "center")
                                        {
                                            double ox = (sw - iw) * 0.5;
                                            double oy = (sh - ih) * 0.5;
                                            if (sx >= ox && sx < ox + iw && sy >= oy && sy < oy + ih)
                                            {
                                                px = (int)(sx - ox);
                                                py = (int)(sy - oy);
                                            }
                                        }
                                        else if (fitMode == "tile")
                                        {
                                            px = ((int)sx) % iw;
                                            py = ((int)sy) % ih;
                                        }
                                        else
                                        {
                                            px = (int)(cropX + u * cropW);
                                            py = (int)(cropY + v * cropH);
                                        }

                                        int ro = (r * cols + c) * 3;
                                        if (px < 0 || py < 0)
                                        {
                                            rgb[ro] = bgR;
                                            rgb[ro + 1] = bgG;
                                            rgb[ro + 2] = bgB;
                                            continue;
                                        }
                                        px = Math.Max(0, Math.Min(iw - 1, px));
                                        py = Math.Max(0, Math.Min(ih - 1, py));
                                        if (py != cachedPy)
                                        {
                                            IntPtr rowPtr = new IntPtr(bd.Scan0.ToInt64() + (long)py * bd.Stride);
                                            Marshal.Copy(rowPtr, rowBuf, 0, stride);
                                            cachedPy = py;
                                        }
                                        int off = px * 4;
                                        rgb[ro] = rowBuf[off + 2];
                                        rgb[ro + 1] = rowBuf[off + 1];
                                        rgb[ro + 2] = rowBuf[off];
                                    }
                                }
                                return rgb;
                            }
                            finally
                            {
                                bmp.UnlockBits(bd);
                            }
                        }
                    }
                }
                catch { }
            }
            return null;
        }

        // Wait behind our opaque TransitionOverlay until WPELiveWallpaper actually renders its first
        // non-placeholder, non-blank/loading frame (handles fast scenes in ~140ms, videos in ~400-550ms,
        // and heavy CEF/Live2D web wallpapers in ~1.2-2.4s so the transition NEVER wipes static->static!).
        private static bool WaitForLiveWpeFrameReady(
            IntPtr wpeHwnd,
            byte[] baselineRgb,
            byte[] staticBaselineRgb,
            bool requireDiffFromBaseline,
            string metaType,
            string genFile,
            long expectedGen,
            int maxWaitMs,
            out bool superseded,
            out byte[] finalRgb,
            out double finalMean,
            out double finalStd,
            out double finalEdge)
        {
            superseded = false;
            finalRgb = null;
            finalMean = 0.0;
            finalStd = 0.0;
            finalEdge = 0.0;

            bool isWeb = metaType == "web" || metaType == "application";
            bool checkStaticSep = staticBaselineRgb != null && !ReferenceEquals(staticBaselineRgb, baselineRgb);
            bool staticDiffersFromOld = checkStaticSep && baselineRgb != null && ComputeRgbMad(baselineRgb, staticBaselineRgb) >= 10.0;
            long firstRichAtMs = -1;
            long stableNonBlankStartMs = -1;
            long blankFrozenStartMs = -1;
            byte[] prevRgb = null;
            var sw = Stopwatch.StartNew();

            while (sw.ElapsedMilliseconds < maxWaitMs)
            {
                if (IsGenSuperseded(genFile, expectedGen))
                {
                    superseded = true;
                    return false;
                }
                long elapsed = sw.ElapsedMilliseconds;
                IntPtr cur = GetActiveWpeHwnd();
                wpeHwnd = cur;
                if (wpeHwnd == IntPtr.Zero || !IsWindow(wpeHwnd))
                {
                    firstRichAtMs = -1;
                    if (SleepInterruptible(25, genFile, expectedGen)) { superseded = true; return false; }
                    continue;
                }
                if (IsWpeFadeWindowVisible())
                {
                    firstRichAtMs = -1;
                    stableNonBlankStartMs = -1;
                    blankFrozenStartMs = -1;
                    if (SleepInterruptible(25, genFile, expectedGen)) { superseded = true; return false; }
                    continue;
                }

                int cw = 0, ch = 0;
                double meanL = 0.0, stdL = 0.0, edgeL = 0.0;
                byte[] curRgb = null;
                bool capOk = false;

                if (isWeb)
                {
                    var clsSb = new StringBuilder(64);
                    GetClassNameW(wpeHwnd, clsSb, clsSb.Capacity);
                    string wCls = clsSb.ToString();
                    if (requireDiffFromBaseline && wCls.StartsWith("WPEDesktopDX11", StringComparison.OrdinalIgnoreCase) && elapsed < 2200)
                    {
                        firstRichAtMs = -1;
                        if (SleepInterruptible(22, genFile, expectedGen)) { superseded = true; return false; }
                        continue;
                    }
                    IntPtr d3dChild = IntPtr.Zero;
                    EnumChildWindows(wpeHwnd, (chHw, lp) =>
                    {
                        if (!IsWindowVisible(chHw)) return true;
                        var cc = new StringBuilder(64);
                        GetClassNameW(chHw, cc, cc.Capacity);
                        if (cc.ToString() == "Intermediate D3D Window")
                        {
                            d3dChild = chHw;
                            return false;
                        }
                        return true;
                    }, IntPtr.Zero);

                    if (d3dChild != IntPtr.Zero)
                    {
                        int dw, dh;
                        double dMean, dStd, dEdge;
                        byte[] dRgb;
                        bool dOk = CaptureHwndToJpeg(d3dChild, null, 0, out dw, out dh, out dMean, out dStd, out dEdge, false, null, out dRgb, true);
                        bool dBlank = !dOk || dRgb == null || dStd < 4.5 || (dMean < 5.0 && dStd < 7.0);
                        if (dBlank)
                        {
                            firstRichAtMs = -1;
                            if (SleepInterruptible(22, genFile, expectedGen)) { superseded = true; return false; }
                            continue;
                        }
                        // Verify WorkerW composited the same live CEF frame (no black/partial flash!)
                        capOk = CaptureDesktopWpeToJpeg(wpeHwnd, null, 0, out cw, out ch, out meanL, out stdL, out edgeL, false, out curRgb, true);
                        bool parBlank = !capOk || curRgb == null || stdL < 4.5 || (meanL < 5.0 && stdL < 7.0);
                        if (parBlank || ComputeRgbMad(curRgb, dRgb) >= 26.0)
                        {
                            firstRichAtMs = -1;
                            if (SleepInterruptible(20, genFile, expectedGen)) { superseded = true; return false; }
                            continue;
                        }
                    }
                    else if (elapsed < 2600)
                    {
                        // Do not fall back to WorkerW before CEF creates Intermediate D3D Window (WorkerW shows static wallpaper!)
                        firstRichAtMs = -1;
                        if (SleepInterruptible(22, genFile, expectedGen)) { superseded = true; return false; }
                        continue;
                    }
                    else
                    {
                        capOk = CaptureDesktopWpeToJpeg(wpeHwnd, null, 0, out cw, out ch, out meanL, out stdL, out edgeL, false, out curRgb, true);
                    }
                }
                else
                {
                    capOk = CaptureDesktopWpeToJpeg(wpeHwnd, null, 0, out cw, out ch, out meanL, out stdL, out edgeL, false, out curRgb, true);
                }

                if (!capOk || curRgb == null)
                {
                    if (SleepInterruptible(25, genFile, expectedGen)) { superseded = true; return false; }
                    continue;
                }

                finalRgb = curRgb;
                finalMean = meanL;
                finalStd = stdL;
                finalEdge = edgeL;

                double madBase = (baselineRgb != null) ? ComputeRgbMad(curRgb, baselineRgb) : -1.0;
                double madStatic = checkStaticSep ? ComputeRgbMad(curRgb, staticBaselineRgb) : -1.0;
                double madPrev = (prevRgb != null) ? ComputeRgbMad(curRgb, prevRgb) : -1.0;
                // On BOTH Static->Live and Live->Live, WE exposes the Windows static desktop wallpaper
                // on WorkerW before WPEVideoWallpaper/WPELiveWallpaper paints frame 1. Never fall through
                // to isRich while the captured surface still matches baseline or the static desktop wallpaper!
                bool matchesOldBase = requireDiffFromBaseline && (madBase >= 0.0 && madBase < 7.5);
                bool matchesStaticPlaceholder = checkStaticSep
                    && (requireDiffFromBaseline || staticDiffersFromOld)
                    && (madStatic >= 0.0 && madStatic < 11.0);
                bool matchesBaseline = matchesOldBase || matchesStaticPlaceholder;
                bool isBlank = stdL < 4.5 || (meanL < 5.0 && stdL < 7.0);
                bool isRich = !isBlank && stdL >= 14.0 && edgeL >= 2.5;

                if (matchesBaseline)
                {
                    firstRichAtMs = -1;
                    stableNonBlankStartMs = -1;
                    blankFrozenStartMs = -1;
                }
                else if (isBlank)
                {
                    // Solid black/white/gray loading frame (common while CEF initializes Web/Live2D).
                    // If completely frozen for >= 2s (e.g. WE paused by a maximized window or broken preset), stop waiting.
                    firstRichAtMs = -1;
                    stableNonBlankStartMs = -1;
                    if (blankFrozenStartMs < 0 || madPrev >= 2.5)
                        blankFrozenStartMs = elapsed;
                    else if ((elapsed - blankFrozenStartMs) >= 2000)
                        return false;
                }
                else if (isRich)
                {
                    blankFrozenStartMs = -1;
                    if (!isWeb)
                        return true;
                    if (firstRichAtMs < 0)
                    {
                        firstRichAtMs = elapsed;
                    }
                    else if ((madPrev >= 0.0 && madPrev < 10.0 && (elapsed - firstRichAtMs) >= 120)
                        || (elapsed - firstRichAtMs) >= 450)
                    {
                        return true;
                    }
                }
                else
                {
                    // Low-contrast non-blank frame: could be a CEF loading splash OR a minimalist wallpaper
                    firstRichAtMs = -1;
                    blankFrozenStartMs = -1;
                    if (stableNonBlankStartMs < 0 || (madPrev >= 5.0))
                        stableNonBlankStartMs = elapsed;
                    else if ((elapsed - stableNonBlankStartMs) >= 950)
                        return true;
                }

                prevRgb = curRgb;
                if (SleepInterruptible(22, genFile, expectedGen)) { superseded = true; return false; }
            }

            // Timed out waiting for rich live frame: accept non-blank if we at least left baseline
            if (finalRgb != null)
            {
                bool isBlankEnd = finalStd < 4.5 || (finalMean < 5.0 && finalStd < 7.0);
                double madEnd = (baselineRgb != null) ? ComputeRgbMad(finalRgb, baselineRgb) : -1.0;
                double madEndStatic = checkStaticSep ? ComputeRgbMad(finalRgb, staticBaselineRgb) : -1.0;
                bool leftBase = (!requireDiffFromBaseline || madEnd < 0.0 || madEnd >= 7.5)
                    && (!(checkStaticSep && (requireDiffFromBaseline || staticDiffersFromOld)) || madEndStatic < 0.0 || madEndStatic >= 7.5);
                return leftBase && !isBlankEnd;
            }
            return false;
        }

        private static void RunCaptureDesktopWe(string outPath, int maxDim, bool rejectStatic = false, string oldFrameHint = "")
        {
            try { SetProcessDpiAwarenessContext(new IntPtr(-4)); } catch { }
            if (string.IsNullOrEmpty(outPath))
            {
                WriteError("Missing output path");
                return;
            }
            IntPtr hwnd = GetActiveWpeHwnd();
            if (hwnd == IntPtr.Zero)
            {
                Console.WriteLine("{\"ok\":false,\"active\":false,\"error\":\"No active Wallpaper Engine desktop window\"}");
                return;
            }
            if (rejectStatic && IsWpeFadeWindowVisible())
            {
                Console.WriteLine("{\"ok\":false,\"active\":true,\"fading\":true,\"error\":\"Wallpaper Engine fade in progress\"}");
                return;
            }
            byte[] staticRgb = rejectStatic ? SampleWindowsStaticBaselineFingerprint() : null;
            byte[] oldRgb = (rejectStatic && !string.IsNullOrEmpty(oldFrameHint)) ? SampleImageBaselineFingerprint(oldFrameHint) : null;
            int w, h;
            double meanL, stdL, edgeL;
            byte[] capRgb;
            bool ok = CaptureDesktopWpeToJpeg(
                hwnd,
                outPath,
                maxDim > 0 ? maxDim : 2560,
                out w,
                out h,
                out meanL,
                out stdL,
                out edgeL,
                true,
                out capRgb,
                rejectStatic,
                staticRgb,
                oldRgb,
                7.5,
                rejectStatic ? 10.0 : 0.0,
                rejectStatic ? 18.0 : 0.0,
                rejectStatic ? 4.0 : 0.0);
            bool rejectedStatic = false;
            if (!ok && rejectStatic && capRgb != null)
            {
                double ms = staticRgb != null ? ComputeRgbMad(capRgb, staticRgb) : -1.0;
                double mo = oldRgb != null ? ComputeRgbMad(capRgb, oldRgb) : -1.0;
                rejectedStatic = (ms >= 0.0 && ms < 7.5) || (mo >= 0.0 && mo < 7.5);
            }
            var sb = new StringBuilder(300);
            sb.Append("{\"ok\":").Append(ok ? "true" : "false")
              .Append(",\"active\":true,\"hwnd\":").Append(hwnd.ToInt64())
              .Append(",\"width\":").Append(w)
              .Append(",\"height\":").Append(h)
              .Append(",\"mean\":").Append(meanL.ToString("F1", CultureInfo.InvariantCulture))
              .Append(",\"std\":").Append(stdL.ToString("F1", CultureInfo.InvariantCulture))
              .Append(",\"edge\":").Append(edgeL.ToString("F1", CultureInfo.InvariantCulture));
            if (rejectedStatic)
                sb.Append(",\"rejectedStatic\":true");
            sb.Append(",\"path\":"); AppendJsonString(sb, ok ? outPath : "");
            sb.Append('}');
            Console.WriteLine(sb.ToString());
        }

        private static void RunApplyWe(
            string weExeHint,
            string weDir,
            string rawProjectPath,
            int monitor,
            int screenCount,
            bool muted,
            bool paused,
            string previewHint,
            string genFile,
            long expectedGen,
            string snapDir,
            string snapOut,
            string oldFrameHint = "")
        {
            try { SetProcessDpiAwarenessContext(new IntPtr(-4)); } catch { }
            if (IsGenSuperseded(genFile, expectedGen))
            {
                Console.WriteLine("{\"ok\":false,\"superseded\":true}");
                return;
            }
            if (string.IsNullOrEmpty(rawProjectPath))
            {
                WriteError("Missing wallpaper project path");
                return;
            }
            string target;
            try { target = Path.GetFullPath(rawProjectPath.Trim()); }
            catch { target = rawProjectPath.Trim(); }
            if (!File.Exists(target))
            {
                WriteError("Wallpaper project not found");
                return;
            }

            bool running = IsWeProcessRunning(true);
            string weExe = ResolveRunningWeExe(weExeHint);
            if (string.IsNullOrEmpty(weExe))
            {
                Console.WriteLine("{\"ok\":false,\"fallback\":true,\"reason\":\"exe_missing\"}");
                return;
            }
            if (string.IsNullOrEmpty(weDir))
            {
                try { weDir = Path.GetDirectoryName(weExe) ?? ""; } catch { weDir = ""; }
            }
            bool recoveredHung = false;
            if (running && !IsWeUiResponsive(450))
            {
                recoveredHung = RecoverHungWallpaperEngine(weExe, 5500);
                running = IsWeProcessRunning(true);
            }
            bool hasTray = running && FindWindowW("WPETrayWindow", null) != IntPtr.Zero;
            if (!running || !hasTray)
            {
                Console.WriteLine("{\"ok\":false,\"fallback\":true,\"reason\":\"not_ready\"}");
                return;
            }

            IntPtr beforeHwnd = GetActiveWpeHwnd();
            bool wasActive = beforeHwnd != IntPtr.Zero;
            var layoutSb = new StringBuilder(384);
            int actualMonCount = AppendDesktopLayoutJson(layoutSb);
            int effScreenCount = actualMonCount > 0 ? actualMonCount : Math.Max(1, screenCount);

            string targetDir = "";
            try { targetDir = (Path.GetDirectoryName(target) ?? "").TrimEnd('\\', '/').ToLowerInvariant(); } catch { }
            string cfgPath = !string.IsNullOrEmpty(weDir) ? Path.Combine(weDir, "config.json") : "";

            List<string> prevDirs;
            int weFadeMs = 0;
            bool cfgReadOk = false;
            long lastCfgTicks = 0;
            long lastCfgLen = -1;
            try
            {
                if (!string.IsNullOrEmpty(cfgPath) && File.Exists(cfgPath))
                {
                    var fi = new FileInfo(cfgPath);
                    lastCfgTicks = fi.LastWriteTimeUtc.Ticks;
                    lastCfgLen = fi.Length;
                }
            }
            catch { }
            ReadWeConfigState(cfgPath, out prevDirs, out weFadeMs, out cfgReadOk);

            string metaType = "";
            string metaFile = "";
            string metaPreviewDecl = "";
            try
            {
                string pj = File.ReadAllText(target, Encoding.UTF8);
                metaType = ReadJsonStringMember(pj, 0, pj.Length, "type").Trim().ToLowerInvariant();
                metaFile = ReadJsonStringMember(pj, 0, pj.Length, "file").Trim().ToLowerInvariant();
                metaPreviewDecl = ReadJsonStringMember(pj, 0, pj.Length, "preview");
            }
            catch { }
            bool isWeb = metaType == "web" || metaType == "application"
                || metaFile.EndsWith(".html") || metaFile.EndsWith(".htm");
            bool isVideo = metaType == "video"
                || metaFile.EndsWith(".mp4") || metaFile.EndsWith(".webm") || metaFile.EndsWith(".mkv")
                || metaFile.EndsWith(".mov") || metaFile.EndsWith(".avi") || metaFile.EndsWith(".wmv");

            // Capture ONLY the live window baseline (skipped if oldFrameHint already given -> saves ~80ms before openWallpaper!)
            // Static desktop baseline is deferred until AFTER openWallpaper is already loading in parallel!
            byte[] oldFrameRgb = null;
            byte[] baselineRgb = null;
            if (string.IsNullOrEmpty(oldFrameHint) && wasActive && beforeHwnd != IntPtr.Zero)
            {
                int bw, bh;
                double bm, bs, be;
                byte[] bGrid;
                if (CaptureDesktopWpeToJpeg(beforeHwnd, null, 0, out bw, out bh, out bm, out bs, out be, false, out bGrid, true) && bGrid != null)
                    baselineRgb = bGrid;
            }

            var launchedProcs = new List<Process>();
            Action<string> sendControlSerialized = (string ctlArgs) =>
            {
                bool muxOk;
                Mutex mux = AcquireWeControlMutex(2000, out muxOk);
                try
                {
                    var p = StartWeExeAsync(weExe, ctlArgs);
                    if (p != null) launchedProcs.Add(p);
                }
                finally
                {
                    ReleaseWeControlMutex(mux, muxOk);
                }
            };
            Action sendOpen = () =>
            {
                bool muxOk;
                Mutex mux = AcquireWeControlMutex(2500, out muxOk);
                try
                {
                    string quotedTarget = "\"" + target.Replace("\"", "\\\"") + "\"";
                    if (monitor >= 0)
                    {
                        var p = StartWeExeAsync(weExe, "-control openWallpaper -file " + quotedTarget + " -monitor " + monitor.ToString(CultureInfo.InvariantCulture));
                        if (p != null) launchedProcs.Add(p);
                    }
                    else if (effScreenCount > 1)
                    {
                        for (int m = 0; m < effScreenCount; m++)
                        {
                            string argsM = "-control openWallpaper -file " + quotedTarget + " -monitor " + m.ToString(CultureInfo.InvariantCulture);
                            if (m < effScreenCount - 1)
                                InvokeWeExe(weExe, argsM, 3000);
                            else
                            {
                                var p = StartWeExeAsync(weExe, argsM);
                                if (p != null) launchedProcs.Add(p);
                            }
                        }
                    }
                    else
                    {
                        var p = StartWeExeAsync(weExe, "-control openWallpaper -file " + quotedTarget);
                        if (p != null) launchedProcs.Add(p);
                    }
                }
                finally
                {
                    ReleaseWeControlMutex(mux, muxOk);
                }
            };

            bool sameTarget = SelectedDirsMatchTarget(prevDirs, targetDir);
            bool accepted = sameTarget;
            bool sawFade = false;
            bool superseded = false;
            bool played = false;
            bool sentMute = false;
            bool sentPause = false;
            bool frameReady = false;
            int retries = 0;
            long fadeGoneAtMs = -1;
            long hwndSwappedAtMs = -1;
            long lastCfgPollMs = 0;
            IntPtr settledHwnd = IntPtr.Zero;
            int minNoFadeMs = weFadeMs > 0 ? (weFadeMs + 100) : 35;
            int maxWaitMs = Math.Max(weFadeMs + 4200, 5600);

            var sw = Stopwatch.StartNew();
            byte[] staticBaselineRgb = null;
            try
            {
                sendOpen();

                // Compute static & old-frame baselines IN PARALLEL while Wallpaper Engine is already loading!
                staticBaselineRgb = SampleWindowsStaticBaselineFingerprint();
                if (baselineRgb == null && !string.IsNullOrEmpty(oldFrameHint))
                    oldFrameRgb = SampleImageBaselineFingerprint(oldFrameHint);
                if (baselineRgb == null)
                    baselineRgb = oldFrameRgb ?? staticBaselineRgb;

                while (sw.ElapsedMilliseconds < maxWaitMs)
                {
                    if (IsGenSuperseded(genFile, expectedGen))
                    {
                        superseded = true;
                        break;
                    }
                    long elapsed = sw.ElapsedMilliseconds;

                    if (!accepted && !string.IsNullOrEmpty(cfgPath))
                    {
                        try
                        {
                            if (File.Exists(cfgPath))
                            {
                                var fi = new FileInfo(cfgPath);
                                bool metaChanged = fi.LastWriteTimeUtc.Ticks != lastCfgTicks || fi.Length != lastCfgLen;
                                bool periodicDue = (elapsed - lastCfgPollMs) >= 140;
                                if (metaChanged || periodicDue)
                                {
                                    lastCfgTicks = fi.LastWriteTimeUtc.Ticks;
                                    lastCfgLen = fi.Length;
                                    lastCfgPollMs = elapsed;
                                    List<string> nowDirs;
                                    int nowFade;
                                    bool okNow;
                                    ReadWeConfigState(cfgPath, out nowDirs, out nowFade, out okNow);
                                    if (okNow && SelectedDirsMatchTarget(nowDirs, targetDir))
                                        accepted = true;
                                }
                            }
                        }
                        catch { }
                    }

                    bool fadeVis = IsWpeFadeWindowVisible();
                    IntPtr curHwnd = GetActiveWpeHwnd();
                    settledHwnd = curHwnd;

                    if (fadeVis)
                    {
                        sawFade = true;
                        fadeGoneAtMs = -1;
                    }
                    else if (sawFade && fadeGoneAtMs < 0)
                    {
                        fadeGoneAtMs = elapsed;
                    }

                    if (beforeHwnd != IntPtr.Zero && curHwnd != IntPtr.Zero && curHwnd != beforeHwnd && hwndSwappedAtMs < 0)
                        hwndSwappedAtMs = elapsed;

                    // Send mute immediately to avoid audio pops, but defer pause until AFTER frame 1 renders
                    // so Wallpaper Engine does not pause CEF/Scene before painting its first live frame!
                    if (accepted && !sentMute && muted)
                    {
                        sentMute = true;
                        sendControlSerialized("-control mute");
                    }

                    if (!accepted)
                    {
                        if (!played && elapsed >= 900 && curHwnd == IntPtr.Zero)
                        {
                            played = true;
                            sendControlSerialized("-control play");
                            if (SleepInterruptible(450, genFile, expectedGen))
                            {
                                superseded = true;
                                break;
                            }
                            sendOpen();
                        }
                        else if ((retries == 0 && elapsed >= 750) || (retries == 1 && elapsed >= 1700))
                        {
                            retries++;
                            sendOpen();
                        }
                        else if (!recoveredHung && retries >= 2 && elapsed >= 2600 && !IsWeUiResponsive(350))
                        {
                            recoveredHung = true;
                            if (RecoverHungWallpaperEngine(weExe, 5500))
                            {
                                maxWaitMs = (int)elapsed + Math.Max(weFadeMs + 2500, 3500);
                                sendOpen();
                            }
                        }
                    }
                    else if (curHwnd == IntPtr.Zero && !played && elapsed >= 850)
                    {
                        played = true;
                        sendControlSerialized("-control play");
                    }

                    if (accepted && curHwnd != IntPtr.Zero && !fadeVis)
                    {
                        if (sameTarget && wasActive && !sawFade && elapsed >= 100)
                            break;
                        if (sawFade && fadeGoneAtMs >= 0 && (elapsed - fadeGoneAtMs) >= 40)
                            break;
                        bool swapReady = (hwndSwappedAtMs < 0) || ((elapsed - hwndSwappedAtMs) >= 40);
                        if (!sawFade && elapsed >= minNoFadeMs && swapReady)
                            break;
                    }

                    Thread.Sleep(12);
                }

                // Wait until WPELiveWallpaper has ACTUALLY rendered its first real non-placeholder frame
                // BEHIND our opaque TransitionOverlay (critical for Web/Live2D, Video & heavy Scenes!).
                if (!superseded && settledHwnd != IntPtr.Zero)
                {
                    int frameMaxMs = isWeb ? 5200 : (isVideo ? 3600 : 2800);
                    bool requireDiff = !(sameTarget && wasActive);
                    byte[] fRgb;
                    double fm, fs, fe;
                    frameReady = WaitForLiveWpeFrameReady(
                        settledHwnd,
                        baselineRgb,
                        staticBaselineRgb,
                        requireDiff,
                        metaType,
                        genFile,
                        expectedGen,
                        frameMaxMs,
                        out superseded,
                        out fRgb,
                        out fm,
                        out fs,
                        out fe);
                }

                if (!superseded)
                {
                    if (!sentMute && muted)
                    {
                        sentMute = true;
                        sendControlSerialized("-control mute");
                    }
                    if (!sentPause && paused)
                    {
                        sentPause = true;
                        sendControlSerialized("-control pause");
                    }
                    try { DwmFlush(); DwmFlush(); } catch { }
                }
            }
            finally
            {
                for (int i = 0; i < launchedProcs.Count; i++)
                {
                    try { launchedProcs[i].Dispose(); } catch { }
                }
            }
            sw.Stop();

            // Only capture from WPELiveWallpaper if frameReady succeeded AND PrintWindow returns a genuinely rich,
            // non-static-desktop, non-baseline frame. Never populate we_hd_previews/<key>_ext.jpg from desktop
            // capture for video wallpapers (we-hd-preview.py extracts authoritative stills directly from the video!).
            string liveSnapPath = "";
            bool allowDesktopSnap = !isVideo || !string.IsNullOrEmpty(snapOut);
            if (!superseded && frameReady && allowDesktopSnap && !IsWpeFadeWindowVisible()
                && (!string.IsNullOrEmpty(snapOut) || !string.IsNullOrEmpty(snapDir)))
            {
                string dstSnap = snapOut;
                if (string.IsNullOrEmpty(dstSnap) && !string.IsNullOrEmpty(snapDir) && !string.IsNullOrEmpty(targetDir))
                    dstSnap = Path.Combine(snapDir, ComputeMd5Key16(targetDir) + "_ext.jpg");
                bool needSnap = !string.IsNullOrEmpty(dstSnap)
                    && (!File.Exists(dstSnap) || new FileInfo(dstSnap).Length < 5000);
                if (!string.IsNullOrEmpty(dstSnap) && (!string.IsNullOrEmpty(snapOut) || needSnap))
                {
                    IntPtr liveH = GetActiveWpeHwnd();
                    if (liveH != IntPtr.Zero)
                    {
                        int cw, ch;
                        double meanL, stdL, edgeL;
                        byte[] snapRgb;
                        bool requireDiffForSnap = !(sameTarget && wasActive);
                        if (CaptureDesktopWpeToJpeg(
                            liveH,
                            dstSnap,
                            1920,
                            out cw,
                            out ch,
                            out meanL,
                            out stdL,
                            out edgeL,
                            true,
                            out snapRgb,
                            true,
                            staticBaselineRgb,
                            requireDiffForSnap ? baselineRgb : null,
                            7.5,
                            10.0,
                            18.0,
                            4.0))
                        {
                            liveSnapPath = dstSnap;
                        }
                    }
                }
            }

            string outPreview = "";
            if (!string.IsNullOrEmpty(liveSnapPath) && File.Exists(liveSnapPath))
            {
                outPreview = liveSnapPath;
            }
            else if (!string.IsNullOrEmpty(previewHint) && File.Exists(previewHint))
            {
                try { outPreview = Path.GetFullPath(previewHint); } catch { outPreview = previewHint; }
            }
            else if (!string.IsNullOrEmpty(targetDir))
            {
                try { outPreview = ResolveFallbackProjectPreview(Path.GetDirectoryName(target) ?? "", metaPreviewDecl); } catch { }
            }

            bool applyOk = !superseded && (accepted || (sameTarget && GetActiveWpeHwnd() != IntPtr.Zero));
            var sb = new StringBuilder(680);
            sb.Append("{\"ok\":").Append(applyOk ? "true" : "false")
              .Append(",\"superseded\":").Append(superseded ? "true" : "false")
              .Append(",\"accepted\":").Append(accepted ? "true" : "false")
              .Append(",\"frameReady\":").Append(frameReady ? "true" : "false")
              .Append(",\"recoveredHung\":").Append(recoveredHung ? "true" : "false")
              .Append(",\"sameTarget\":").Append(sameTarget ? "true" : "false")
              .Append(",\"sawFade\":").Append(sawFade ? "true" : "false")
              .Append(",\"fadeMs\":").Append(weFadeMs)
              .Append(",\"waitedMs\":").Append(sw.ElapsedMilliseconds)
              .Append(",\"activeProjectPath\":"); AppendJsonString(sb, target);
            sb.Append(",\"previewPath\":"); AppendJsonString(sb, outPreview);
            sb.Append(",\"liveSnapPath\":"); AppendJsonString(sb, liveSnapPath);
            sb.Append(",\"desktopLayout\":").Append(layoutSb.ToString())
              .Append('}');
            Console.WriteLine(sb.ToString());
        }

        // ── Native Wallpaper Engine Live Preview Host Daemon (`live-host` / `live-host-start`) ──

        private static int ReadJsonIntMember(string s, int objStart, int objEnd, string key, int defVal)
        {
            int vs, ve;
            if (!TryFindJsonMember(s, objStart, objEnd, key, out vs, out ve)) return defVal;
            string raw = s.Substring(vs, ve - vs).Trim();
            double d;
            if (double.TryParse(raw, NumberStyles.Float, CultureInfo.InvariantCulture, out d))
                return (int)Math.Round(d);
            return defVal;
        }

        private static bool ReadJsonBoolMember(string s, int objStart, int objEnd, string key, bool defVal)
        {
            int vs, ve;
            if (!TryFindJsonMember(s, objStart, objEnd, key, out vs, out ve)) return defVal;
            string raw = s.Substring(vs, ve - vs).Trim().ToLowerInvariant();
            if (raw == "true" || raw == "1") return true;
            if (raw == "false" || raw == "0") return false;
            return defVal;
        }

        private static double[] ReadJsonDoubleArrayMember(string s, int objStart, int objEnd, string key)
        {
            int vs, ve;
            if (!TryFindJsonMember(s, objStart, objEnd, key, out vs, out ve)) return null;
            int i = SkipJsonWs(s, vs, ve);
            if (i >= ve || s[i] != '[') return null;
            i++;
            var list = new List<double>();
            while (i < ve)
            {
                i = SkipJsonWs(s, i, ve);
                if (i >= ve || s[i] == ']') break;
                int ns = i;
                while (i < ve && s[i] != ',' && s[i] != ']' && !char.IsWhiteSpace(s[i])) i++;
                double d;
                if (double.TryParse(s.Substring(ns, i - ns), NumberStyles.Float, CultureInfo.InvariantCulture, out d))
                    list.Add(d);
                i = SkipJsonWs(s, i, ve);
                if (i < ve && s[i] == ',') i++;
            }
            return list.Count > 0 ? list.ToArray() : null;
        }

        private static POINT[] ReadJsonPolyMember(string s, int objStart, int objEnd, string key)
        {
            int vs, ve;
            if (!TryFindJsonMember(s, objStart, objEnd, key, out vs, out ve)) return null;
            int i = SkipJsonWs(s, vs, ve);
            if (i >= ve || s[i] != '[') return null;
            i++;
            var pts = new List<POINT>();
            while (i < ve)
            {
                i = SkipJsonWs(s, i, ve);
                if (i >= ve || s[i] == ']') break;
                if (s[i] != '[') { i++; continue; }
                int pairEnd = SkipJsonValue(s, i, ve);
                double[] xy = ReadJsonDoubleArrayMember("{\"p\":" + s.Substring(i, pairEnd - i) + "}", 0, pairEnd - i + 6, "p");
                if (xy != null && xy.Length >= 2)
                {
                    POINT pt;
                    pt.X = (int)Math.Round(xy[0]);
                    pt.Y = (int)Math.Round(xy[1]);
                    pts.Add(pt);
                }
                i = SkipJsonWs(s, pairEnd, ve);
                if (i < ve && s[i] == ',') i++;
            }
            return pts.Count >= 3 ? pts.ToArray() : null;
        }

        private static int FindAncestorHostPid()
        {
            var parentMap = new Dictionary<int, int>();
            var nameMap = new Dictionary<int, string>();
            IntPtr snap = CreateToolhelp32Snapshot(2, 0); // TH32CS_SNAPPROCESS
            if (snap != IntPtr.Zero && snap != new IntPtr(-1))
            {
                try
                {
                    var pe = new PROCESSENTRY32W();
                    pe.dwSize = (uint)Marshal.SizeOf(typeof(PROCESSENTRY32W));
                    if (Process32FirstW(snap, ref pe))
                    {
                        do
                        {
                            int pid = (int)pe.th32ProcessID;
                            parentMap[pid] = (int)pe.th32ParentProcessID;
                            nameMap[pid] = (pe.szExeFile ?? "").ToLowerInvariant();
                        }
                        while (Process32NextW(snap, ref pe));
                    }
                }
                finally
                {
                    CloseHandle(snap);
                }
            }
            int cur = Process.GetCurrentProcess().Id;
            var visited = new HashSet<int>();
            int firstParent = 0;
            for (int depth = 0; depth < 8; depth++)
            {
                int ppid;
                if (!parentMap.TryGetValue(cur, out ppid) || ppid <= 4 || visited.Contains(ppid))
                    break;
                visited.Add(ppid);
                if (depth == 0) firstParent = ppid;
                string pname;
                if (nameMap.TryGetValue(ppid, out pname))
                {
                    if (pname.Contains("yasb") || pname == "pythonw.exe" || pname == "python.exe")
                        return ppid;
                }
                cur = ppid;
            }
            return firstParent;
        }

        private static bool IsPidAlive(int pid)
        {
            if (pid <= 0) return false;
            try
            {
                using (Process p = Process.GetProcessById(pid))
                {
                    return !p.HasExited;
                }
            }
            catch
            {
                return false;
            }
        }

        private static bool TryProbeLiveHostHealth(int port, string token, int timeoutMs)
        {
            if (port <= 0 || string.IsNullOrEmpty(token)) return false;
            try
            {
                using (var client = new TcpClient())
                {
                    IAsyncResult ar = client.BeginConnect(IPAddress.Loopback, port, null, null);
                    using (WaitHandle wh = ar.AsyncWaitHandle)
                    {
                        if (!wh.WaitOne(timeoutMs)) return false;
                    }
                    client.EndConnect(ar);
                    client.ReceiveTimeout = timeoutMs;
                    client.SendTimeout = timeoutMs;
                    using (NetworkStream ns = client.GetStream())
                    using (var ms = new MemoryStream())
                    {
                        string req = "GET /health?t=" + Uri.EscapeDataString(token) + " HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n";
                        byte[] reqBytes = Encoding.ASCII.GetBytes(req);
                        ns.Write(reqBytes, 0, reqBytes.Length);
                        byte[] buf = new byte[1024];
                        int n;
                        while ((n = ns.Read(buf, 0, buf.Length)) > 0)
                        {
                            ms.Write(buf, 0, n);
                            if (ms.Length > 8192) break;
                        }
                        string resp = Encoding.UTF8.GetString(ms.ToArray());
                        return resp.IndexOf("200 OK", StringComparison.OrdinalIgnoreCase) >= 0
                            && resp.IndexOf("\"ok\":true", StringComparison.Ordinal) >= 0;
                    }
                }
            }
            catch
            {
                return false;
            }
        }

        private sealed class LiveHostServer
        {
            private const string PreviewWinName = "MatterLivePreview";
            private const int GWL_STYLE = -16;
            private const int GWL_EXSTYLE = -20;
            private const uint WS_POPUP = 0x80000000U;
            private const uint WS_VISIBLE = 0x10000000U;
            private const uint WS_CLIPSIBLINGS = 0x04000000U;
            private const uint WS_CLIPCHILDREN = 0x02000000U;
            private const uint WS_BORDER_MASK = 0x00CF0000U; // CAPTION|THICKFRAME|BORDER|DLGFRAME|SYSMENU|MIN/MAX
            private const uint WS_EX_TOPMOST = 0x00000008U;
            private const uint WS_EX_APPWINDOW = 0x00040000U;
            private const uint WS_EX_TOOLWINDOW = 0x00000080U;
            private const uint WS_EX_NOACTIVATE = 0x08000000U;
            private const uint WS_EX_TRANSPARENT = 0x00000020U;
            private const uint WS_EX_LAYERED = 0x00080000U;
            private const uint SWP_NOACTIVATE = 0x0010U;
            private const uint SWP_SHOWWINDOW = 0x0040U;
            private const uint SWP_NOZORDER = 0x0004U;
            private const uint SWP_NOSIZE = 0x0001U;
            private const uint SWP_NOMOVE = 0x0002U;
            private const uint SWP_FRAMECHANGED = 0x0020U;
            private const uint SWP_NOSENDCHANGING = 0x0400U;
            private const uint SWP_ASYNCWINDOWPOS = 0x4000U;
            private const uint LWA_ALPHA = 0x0002U;
            private const int RGN_DIFF = 4;

            private readonly object _lock = new object();
            private readonly object _weOpLock = new object();
            private long _lastWeControlTicks = 0;
            private readonly string _weExeHint;
            private readonly string _stateFile;
            private readonly int _parentPid;
            private readonly string _token;
            private TcpListener _listener;
            private volatile bool _running = true;

            private long _loadSeq = 0;
            private bool _wantVisible = false;
            private bool _ready = false;
            private bool _snapReady = false;
            private string _projectPath = "";
            private string _loadedProjectPath = "";
            private string _snapPath = "";
            private string _lastError = "";
            private int _x = 0, _y = 0, _w = 640, _h = 360, _radius = 0;
            private POINT[] _poly = null;
            private double[] _excludeCircle = null;
            private string _anchorTitle = "";
            private bool _aboveAnchor = true;
            private byte _alpha = 255;
            private IntPtr _weHwnd = IntPtr.Zero;
            private IntPtr _taskbarCleanedHwnd = IntPtr.Zero;
            private long _hiddenSinceTicks = 0;
            private long _lastLaunchTicks = 0;
            private long _lastClientTicks = DateTime.UtcNow.Ticks;
            private bool _loadWorkerBusy = false;

            public LiveHostServer(string weExeHint, string stateFile, int parentPid)
            {
                _weExeHint = weExeHint ?? "";
                _stateFile = stateFile ?? "";
                _parentPid = parentPid;
                byte[] rnd = new byte[16];
                using (var rng = new RNGCryptoServiceProvider()) { rng.GetBytes(rnd); }
                var tsb = new StringBuilder(32);
                for (int i = 0; i < rnd.Length; i++) tsb.Append(rnd[i].ToString("x2", CultureInfo.InvariantCulture));
                _token = tsb.ToString();
            }

            public void Run()
            {
                try { SetProcessDpiAwarenessContext(new IntPtr(-4)); } catch { }
                bool createdNew = false;
                Mutex instanceMux = null;
                try
                {
                    instanceMux = new Mutex(true, @"Local\MatterLiveHostMutex_v1", out createdNew);
                    if (!createdNew)
                    {
                        // Another live-host instance is already active; exit cleanly without clobbering stateFile
                        try { instanceMux.Dispose(); } catch { }
                        return;
                    }
                }
                catch { }

                try
                {
                    _listener = new TcpListener(IPAddress.Loopback, 0);
                    _listener.Start();
                    int port = ((IPEndPoint)_listener.LocalEndpoint).Port;
                    WriteStateFile(port);

                    var wd = new Thread(WatchdogLoop);
                    wd.IsBackground = true;
                    wd.Start();

                    try
                    {
                        while (_running)
                        {
                            TcpClient client;
                            try { client = _listener.AcceptTcpClient(); }
                            catch { if (!_running) break; continue; }
                            ThreadPool.QueueUserWorkItem(HandleClient, client);
                        }
                    }
                    finally
                    {
                        _running = false;
                        try { _listener.Stop(); } catch { }
                        ClosePreviewWindowSync();
                        TryDeleteStateFile();
                    }
                }
                finally
                {
                    if (instanceMux != null)
                    {
                        try { if (createdNew) instanceMux.ReleaseMutex(); } catch { }
                        try { instanceMux.Dispose(); } catch { }
                    }
                }
            }

            private void WriteStateFile(int port)
            {
                if (string.IsNullOrEmpty(_stateFile)) return;
                string tmp = "";
                try
                {
                    string dir = Path.GetDirectoryName(_stateFile);
                    if (!string.IsNullOrEmpty(dir) && !Directory.Exists(dir))
                        Directory.CreateDirectory(dir);
                    var sb = new StringBuilder(160);
                    sb.Append("{\"ok\":true,\"pid\":").Append(Process.GetCurrentProcess().Id)
                      .Append(",\"port\":").Append(port)
                      .Append(",\"token\":"); AppendJsonString(sb, _token);
                    sb.Append('}');
                    tmp = UniqueTmpPath(_stateFile);
                    File.WriteAllText(tmp, sb.ToString(), new UTF8Encoding(false));
                    AtomicReplaceFile(tmp, _stateFile);
                }
                catch { }
                finally
                {
                    if (!string.IsNullOrEmpty(tmp))
                    {
                        try { if (File.Exists(tmp)) File.Delete(tmp); } catch { }
                    }
                }
            }

            private void TryDeleteStateFile()
            {
                if (string.IsNullOrEmpty(_stateFile)) return;
                try
                {
                    if (File.Exists(_stateFile))
                    {
                        string raw = File.ReadAllText(_stateFile, Encoding.UTF8);
                        if (raw.IndexOf(_token, StringComparison.Ordinal) >= 0)
                            File.Delete(_stateFile);
                    }
                }
                catch { }
            }

            private IntPtr ResolvePreviewHwndLocked()
            {
                if (_weHwnd != IntPtr.Zero && IsWindow(_weHwnd))
                    return _weHwnd;
                _weHwnd = FindWindowW(null, PreviewWinName);
                return _weHwnd;
            }

            private bool EnforcePreviewStyles(IntPtr hwnd, bool ensureHiddenAlpha, bool stripBorders = false)
            {
                if (hwnd == IntPtr.Zero || !IsWindow(hwnd) || !IsWindowResponsive(hwnd, 250)) return false;
                bool styleChanged = false;
                if (stripBorders)
                {
                    uint st = unchecked((uint)GetWindowLongW(hwnd, GWL_STYLE));
                    if ((st & WS_BORDER_MASK) != 0)
                    {
                        uint newSt = (st & ~WS_BORDER_MASK) | WS_POPUP | WS_CLIPSIBLINGS | WS_CLIPCHILDREN;
                        if (newSt != st)
                        {
                            SetWindowLongW(hwnd, GWL_STYLE, unchecked((int)newSt));
                            styleChanged = true;
                        }
                    }
                }

                uint ex = unchecked((uint)GetWindowLongW(hwnd, GWL_EXSTYLE));
                uint newEx = (ex & ~WS_EX_APPWINDOW) | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_TRANSPARENT | WS_EX_LAYERED;
                if (newEx != ex)
                {
                    SetWindowLongW(hwnd, GWL_EXSTYLE, unchecked((int)newEx));
                    styleChanged = true;
                }

                if (styleChanged)
                    SetWindowPos(hwnd, IntPtr.Zero, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED | SWP_ASYNCWINDOWPOS);

                if (styleChanged || _taskbarCleanedHwnd != hwnd)
                {
                    TryRemoveFromTaskbar(hwnd);
                    TryExcludeFromPeek(hwnd);
                    _taskbarCleanedHwnd = hwnd;
                }

                if (ensureHiddenAlpha)
                    SetLayeredWindowAttributes(hwnd, 0, 0, LWA_ALPHA);
                return styleChanged;
            }

            private static void ApplyRegion(IntPtr hwnd, int w, int h, int radius, POINT[] poly, double[] excludeCircle)
            {
                if (hwnd == IntPtr.Zero || !IsWindow(hwnd) || w < 2 || h < 2) return;
                IntPtr rgn = IntPtr.Zero;
                bool hasExclude = excludeCircle != null && excludeCircle.Length >= 3 && excludeCircle[2] > 1.0;

                if (poly != null && poly.Length >= 3)
                {
                    rgn = CreatePolygonRgn(poly, poly.Length, 1);
                }
                else if (radius > 0)
                {
                    int rr = Math.Min(radius, Math.Min(w / 2, h / 2));
                    rgn = CreateRoundRectRgn(0, 0, w + 1, h + 1, rr * 2, rr * 2);
                }
                else if (hasExclude)
                {
                    rgn = CreateRectRgn(0, 0, w, h);
                }

                if (hasExclude && rgn != IntPtr.Zero)
                {
                    int ecx = (int)Math.Round(excludeCircle[0]);
                    int ecy = (int)Math.Round(excludeCircle[1]);
                    int er = (int)Math.Ceiling(excludeCircle[2]);
                    IntPtr ell = CreateEllipticRgn(ecx - er, ecy - er, ecx + er + 1, ecy + er + 1);
                    if (ell != IntPtr.Zero)
                    {
                        CombineRgn(rgn, rgn, ell, RGN_DIFF);
                        DeleteObject(ell);
                    }
                }

                int ok = SetWindowRgn(hwnd, rgn, true);
                if (ok == 0 && rgn != IntPtr.Zero)
                    DeleteObject(rgn);
            }

            private bool PositionAndShow(IntPtr hwnd, int x, int y, int w, int h, int radius, POINT[] poly, double[] excludeCircle, string anchorTitle, bool aboveAnchor, byte alpha)
            {
                if (hwnd == IntPtr.Zero || !IsWindow(hwnd) || !IsWindowResponsive(hwnd, 300) || w < 8 || h < 8) return false;
                IntPtr anchorHwnd = IntPtr.Zero;
                if (!string.IsNullOrEmpty(anchorTitle))
                {
                    anchorHwnd = FindWindowW(null, anchorTitle);
                    if (anchorHwnd == IntPtr.Zero || !IsWindowVisible(anchorHwnd))
                        return false;
                }

                bool changed = EnforcePreviewStyles(hwnd, false, true);
                uint flags = SWP_NOACTIVATE | SWP_SHOWWINDOW | SWP_ASYNCWINDOWPOS | (changed ? SWP_FRAMECHANGED : 0U);
                if (anchorHwnd != IntPtr.Zero && !aboveAnchor)
                {
                    // Promote to TOPMOST band first so placing after a TOPMOST anchor keeps us above all normal app windows
                    uint curEx = unchecked((uint)GetWindowLongW(hwnd, GWL_EXSTYLE));
                    if ((curEx & WS_EX_TOPMOST) == 0)
                        SetWindowPos(hwnd, new IntPtr(-1), x, y, w, h, SWP_NOACTIVATE | SWP_NOSENDCHANGING | SWP_ASYNCWINDOWPOS);
                    SetWindowPos(hwnd, anchorHwnd, x, y, w, h, flags);
                }
                else
                {
                    SetWindowPos(hwnd, new IntPtr(-1), x, y, w, h, flags);
                }
                ApplyRegion(hwnd, w, h, radius, poly, excludeCircle);
                SetLayeredWindowAttributes(hwnd, 0, alpha, LWA_ALPHA);

                if (anchorHwnd != IntPtr.Zero && GetForegroundWindow() == hwnd)
                    SetForegroundWindow(anchorHwnd);
                return true;
            }

            private void MoveOffscreenAndCloak(IntPtr h)
            {
                if (h == IntPtr.Zero || !IsWindow(h)) return;
                int offX, offY;
                GetPositiveOffscreenPoint(out offX, out offY);
                uint ex = unchecked((uint)GetWindowLongW(h, GWL_EXSTYLE));
                if ((ex & WS_EX_TOOLWINDOW) == 0 || (ex & WS_EX_APPWINDOW) != 0 || (ex & WS_EX_LAYERED) == 0)
                    EnforcePreviewStyles(h, true, false);
                else
                    SetLayeredWindowAttributes(h, 0, 0, LWA_ALPHA);
                SetWindowPos(h, IntPtr.Zero, offX, offY, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_ASYNCWINDOWPOS);
            }

            private void HideWindowImmediateLocked()
            {
                // NEVER call synchronous ShowWindow(SW_HIDE) on WPEOverlappedWallpaper: toggling WS_VISIBLE
                // cross-process while WE's child WPEDesktopDX11Window thread tears down deadlocks wallpaper64.exe!
                // Alpha=0 + async positive offscreen move is instantaneous, click-through, and 100% deadlock-free.
                IntPtr h = ResolvePreviewHwndLocked();
                if (h != IntPtr.Zero && IsWindow(h))
                    MoveOffscreenAndCloak(h);
                _wantVisible = false;
                _ready = false;
                _hiddenSinceTicks = DateTime.UtcNow.Ticks;
            }

            private void EnforceWeControlSpacingLocked(int minGapMs)
            {
                long now = DateTime.UtcNow.Ticks;
                long minTicks = TimeSpan.FromMilliseconds(minGapMs).Ticks;
                long rem = (_lastWeControlTicks + minTicks) - now;
                if (rem > 0)
                    Thread.Sleep((int)Math.Min(minGapMs, rem / TimeSpan.TicksPerMillisecond + 1));
            }

            private bool ClosePreviewWindowSync(bool onlyIfHidden = false)
            {
                string weExe = ResolveRunningWeExe(_weExeHint);
                IntPtr h;
                lock (_lock)
                {
                    if (onlyIfHidden && _wantVisible)
                        return false;
                    _loadSeq++;
                    HideWindowImmediateLocked();
                    h = _weHwnd;
                    _weHwnd = IntPtr.Zero;
                    _loadedProjectPath = "";
                    _projectPath = "";
                    _snapReady = false;
                    _hiddenSinceTicks = 0;
                }
                // Wait for any in-flight loader operation before closing preview window so open & close never race inside WE!
                lock (_weOpLock)
                {
                    if (onlyIfHidden)
                    {
                        lock (_lock)
                        {
                            if (_wantVisible) return false;
                        }
                    }
                    if (h != IntPtr.Zero || FindWindowW(null, PreviewWinName) != IntPtr.Zero)
                    {
                        EnforceWeControlSpacingLocked(320);
                        if (onlyIfHidden)
                        {
                            lock (_lock)
                            {
                                if (_wantVisible) return false;
                            }
                        }
                        CloseNamedWeWindow(weExe, PreviewWinName);
                        _lastWeControlTicks = DateTime.UtcNow.Ticks;
                    }
                }
                return true;
            }

            private static bool IsWindowAbove(IntPtr topCand, IntPtr belowCand)
            {
                const uint GW_HWNDPREV = 3;
                IntPtr cur = belowCand;
                for (int i = 0; i < 64 && cur != IntPtr.Zero; i++)
                {
                    cur = GetWindow(cur, GW_HWNDPREV);
                    if (cur == topCand) return true;
                }
                return false;
            }

            private void WatchdogLoop()
            {
                while (_running)
                {
                    int sleepMs;
                    lock (_lock)
                    {
                        long nowTicks = DateTime.UtcNow.Ticks;
                        bool recentActivity = (_lastLaunchTicks > 0 && (nowTicks - _lastLaunchTicks) < TimeSpan.FromSeconds(1.8).Ticks)
                            || (_hiddenSinceTicks > 0 && (nowTicks - _hiddenSinceTicks) < TimeSpan.FromSeconds(1.5).Ticks);
                        if (_wantVisible && _ready) sleepMs = 100;
                        else if (recentActivity || _wantVisible) sleepMs = 60;
                        else sleepMs = 350;
                    }
                    Thread.Sleep(sleepMs);
                    if (!_running) break;

                    if (_parentPid > 0 && !IsPidAlive(_parentPid))
                    {
                        _running = false;
                        try { _listener.Stop(); } catch { }
                        break;
                    }
                    if (_parentPid <= 0)
                    {
                        bool orphanIdle;
                        lock (_lock)
                        {
                            orphanIdle = !_wantVisible && !_loadWorkerBusy
                                && (DateTime.UtcNow.Ticks - _lastClientTicks) > TimeSpan.FromMinutes(15).Ticks;
                        }
                        if (orphanIdle)
                        {
                            _running = false;
                            try { _listener.Stop(); } catch { }
                            break;
                        }
                    }

                    bool needIdleClose = false;
                    int offX, offY;
                    GetPositiveOffscreenPoint(out offX, out offY);
                    lock (_lock)
                    {
                        if (_wantVisible && !string.IsNullOrEmpty(_anchorTitle))
                        {
                            IntPtr ah = FindWindowW(null, _anchorTitle);
                            if (ah == IntPtr.Zero || !IsWindowVisible(ah))
                            {
                                _loadSeq++;
                                HideWindowImmediateLocked();
                            }
                            else if (_ready && _weHwnd != IntPtr.Zero && IsWindow(_weHwnd) && IsWindowResponsive(_weHwnd, 200))
                            {
                                uint curEx = unchecked((uint)GetWindowLongW(_weHwnd, GWL_EXSTYLE));
                                if ((curEx & WS_EX_TOOLWINDOW) == 0 || (curEx & WS_EX_APPWINDOW) != 0)
                                    EnforcePreviewStyles(_weHwnd, false, false);
                                if (_aboveAnchor)
                                {
                                    if (!IsWindowAbove(_weHwnd, ah))
                                        SetWindowPos(_weHwnd, new IntPtr(-1), 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_ASYNCWINDOWPOS);
                                }
                                else
                                {
                                    if ((curEx & WS_EX_TOPMOST) == 0)
                                        SetWindowPos(_weHwnd, new IntPtr(-1), 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_NOSENDCHANGING | SWP_ASYNCWINDOWPOS);
                                    if (GetWindow(_weHwnd, 3) != ah)
                                        SetWindowPos(_weHwnd, ah, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_ASYNCWINDOWPOS);
                                }
                            }
                            else if (!_ready)
                            {
                                // While loading a new preview, keep MatterLivePreview strictly offscreen & cloaked
                                IntPtr h = ResolvePreviewHwndLocked();
                                if (h != IntPtr.Zero && IsWindow(h))
                                {
                                    RECT wr;
                                    uint curEx = unchecked((uint)GetWindowLongW(h, GWL_EXSTYLE));
                                    bool onScreen = GetWindowRect(h, out wr) && (wr.Left < offX - 2000 && wr.Top < offY - 2000);
                                    if (onScreen || (curEx & WS_EX_TOOLWINDOW) == 0 || (curEx & WS_EX_APPWINDOW) != 0 || (curEx & WS_EX_LAYERED) == 0)
                                        MoveOffscreenAndCloak(h);
                                }
                            }
                        }
                        else if (!_wantVisible)
                        {
                            // Defend against late-arriving openWallpaper IPC after fast-scroll /hide
                            IntPtr h = ResolvePreviewHwndLocked();
                            if (h != IntPtr.Zero && IsWindow(h))
                            {
                                RECT wr;
                                uint curEx = unchecked((uint)GetWindowLongW(h, GWL_EXSTYLE));
                                bool onScreen = GetWindowRect(h, out wr) && (wr.Left < offX - 2000 && wr.Top < offY - 2000);
                                if (onScreen || (curEx & WS_EX_TOOLWINDOW) == 0 || (curEx & WS_EX_APPWINDOW) != 0 || (curEx & WS_EX_LAYERED) == 0)
                                    MoveOffscreenAndCloak(h);
                                if (_hiddenSinceTicks > 0 && !_loadWorkerBusy
                                    && (DateTime.UtcNow.Ticks - _hiddenSinceTicks) > TimeSpan.FromSeconds(3).Ticks)
                                    needIdleClose = true;
                            }
                        }
                    }

                    if (needIdleClose)
                        ClosePreviewWindowSync(true);
                }
            }

            private void TriggerLoaderLocked()
            {
                if (_loadWorkerBusy) return;
                _loadWorkerBusy = true;
                ThreadPool.QueueUserWorkItem(_ => RunLoaderLoop());
            }

            private void RunLoaderLoop()
            {
                while (_running)
                {
                    long seq;
                    string projPath, snapPath, anchorTitle;
                    int x, y, w, h, radius;
                    POINT[] poly;
                    double[] excl;
                    bool aboveAnchor;
                    byte alpha;

                    lock (_lock)
                    {
                        if (!_wantVisible || string.IsNullOrEmpty(_projectPath))
                        {
                            _loadWorkerBusy = false;
                            return;
                        }
                        seq = _loadSeq;
                        projPath = _projectPath;
                        snapPath = _snapPath;
                        anchorTitle = _anchorTitle;
                        aboveAnchor = _aboveAnchor;
                        x = _x; y = _y; w = _w; h = _h; radius = _radius;
                        poly = _poly;
                        excl = _excludeCircle;
                        alpha = _alpha;
                    }

                    bool loadedOk = LoadProjectOnce(seq, projPath, snapPath, x, y, w, h, radius, poly, excl, anchorTitle, aboveAnchor, alpha);

                    lock (_lock)
                    {
                        if (_loadSeq == seq)
                        {
                            if (!loadedOk && _wantVisible)
                                _ready = false;
                            _loadWorkerBusy = false;
                            return;
                        }
                    }
                }
            }

            private bool IsSeqActive(long seq)
            {
                lock (_lock) { return _running && _wantVisible && _loadSeq == seq; }
            }

            private bool LoadProjectOnce(
                long seq, string projPath, string snapPath,
                int initX, int initY, int initW, int initH, int initRadius,
                POINT[] initPoly, double[] initExcl, string anchorTitle, bool aboveAnchor, byte alpha)
            {
                if (!File.Exists(projPath))
                {
                    lock (_lock) { if (_loadSeq == seq) _lastError = "project.json missing"; }
                    return false;
                }

                string weExe = ResolveRunningWeExe(_weExeHint);
                if (string.IsNullOrEmpty(weExe) || !IsWeUiResponsive(400))
                {
                    lock (_lock) { if (_loadSeq == seq) _lastError = "Wallpaper Engine not responsive"; }
                    return false;
                }

                string metaType = "";
                string metaFile = "";
                string metaDep = "";
                try
                {
                    string pj = File.ReadAllText(projPath, Encoding.UTF8);
                    metaType = ReadJsonStringMember(pj, 0, pj.Length, "type").Trim().ToLowerInvariant();
                    metaFile = ReadJsonStringMember(pj, 0, pj.Length, "file").Trim();
                    metaDep = ReadJsonStringMember(pj, 0, pj.Length, "dependency").Trim();
                }
                catch { }

                // Fast-fail preset items whose Workshop parent dependency is not installed on disk
                if (string.IsNullOrEmpty(metaFile) && !string.IsNullOrEmpty(metaDep))
                {
                    try
                    {
                        string projDir = Path.GetDirectoryName(projPath);
                        string parentDir = string.IsNullOrEmpty(projDir) ? "" : Path.GetDirectoryName(projDir);
                        string depPj = string.IsNullOrEmpty(parentDir) ? "" : Path.Combine(parentDir, metaDep, "project.json");
                        if (string.IsNullOrEmpty(depPj) || !File.Exists(depPj))
                        {
                            lock (_lock)
                            {
                                if (_loadSeq == seq)
                                {
                                    _lastError = "Missing workshop dependency " + metaDep;
                                    HideWindowImmediateLocked();
                                }
                            }
                            return false;
                        }
                    }
                    catch { }
                }

                // Serialize all -playInWindow commands against ClosePreviewWindowSync AND cross-process apply-we
                IntPtr hwnd = IntPtr.Zero;
                bool reusingHwnd = false;
                double prevMean = -1.0, prevStd = -1.0, prevEdge = -1.0;
                var sw = Stopwatch.StartNew();

                lock (_weOpLock)
                {
                    if (!IsSeqActive(seq)) return false;
                    EnforceWeControlSpacingLocked(340);
                    if (!IsSeqActive(seq) || !IsWeUiResponsive(350)) return false;

                    // Cloak any existing preview HWND offscreen before switching so old wallpaper never flashes in new slot
                    int offX, offY;
                    GetPositiveOffscreenPoint(out offX, out offY);
                    IntPtr existing = FindWindowW(null, PreviewWinName);
                    reusingHwnd = existing != IntPtr.Zero && IsWindow(existing);
                    if (reusingHwnd)
                    {
                        int pw, ph;
                        CaptureHwndToJpeg(existing, null, 0, out pw, out ph, out prevMean, out prevStd, out prevEdge, true);
                        MoveOffscreenAndCloak(existing);
                    }

                    string quotedProj = "\"" + projPath.Replace("\"", "\\\"") + "\"";
                    int reqW = Math.Max(160, initW);
                    int reqH = Math.Max(90, initH);
                    string rawArgs = string.Format(
                        CultureInfo.InvariantCulture,
                        "-control openWallpaper -file {0} -playInWindow \"{1}\" -x {2} -y {3} -width {4} -height {5} -borderless -activate 0",
                        quotedProj, PreviewWinName, offX, offY, reqW, reqH);

                    bool muxOk;
                    Mutex mux = AcquireWeControlMutex(2500, out muxOk);
                    try
                    {
                        if (!IsSeqActive(seq) || !IsWeUiResponsive(350)) return false;
                        Process proc = StartWeExeAsync(weExe, rawArgs);
                        if (proc != null) { try { proc.Dispose(); } catch { } }
                        long nowT = DateTime.UtcNow.Ticks;
                        _lastWeControlTicks = nowT;
                        lock (_lock) { _lastLaunchTicks = nowT; }
                    }
                    finally
                    {
                        ReleaseWeControlMutex(mux, muxOk);
                    }

                    sw.Restart();
                    while (sw.ElapsedMilliseconds < 4000)
                    {
                        hwnd = FindWindowW(null, PreviewWinName);
                        if (hwnd != IntPtr.Zero && IsWindow(hwnd))
                        {
                            MoveOffscreenAndCloak(hwnd);
                            if (!string.IsNullOrEmpty(anchorTitle))
                            {
                                IntPtr ah = FindWindowW(null, anchorTitle);
                                if (ah != IntPtr.Zero && GetForegroundWindow() == hwnd)
                                    SetForegroundWindow(ah);
                            }
                            if (!IsSeqActive(seq))
                            {
                                lock (_lock) { _weHwnd = hwnd; }
                                return false;
                            }
                            break;
                        }
                        if (!IsSeqActive(seq))
                        {
                            // Even after a fast-scroll /hide, wait briefly for a cold-launched window to appear
                            // so we immediately strip taskbar style & cloak it offscreen.
                            if (sw.ElapsedMilliseconds >= 350) return false;
                        }
                        Thread.Sleep(5);
                    }
                }
                if (hwnd == IntPtr.Zero || !IsWindow(hwnd))
                {
                    lock (_lock) { if (_loadSeq == seq) _lastError = "Preview window did not open"; }
                    return false;
                }

                lock (_lock)
                {
                    _weHwnd = hwnd;
                    _loadedProjectPath = projPath;
                }

                // Wait for WE renderer (DX11/CEF/Video) to switch & present a real non-blank, non-loading frame while cloaked at alpha=0
                bool isWeb = metaType == "web" || metaType == "application";
                bool isVid = metaType == "video";
                int minWaitMs = reusingHwnd
                    ? (isWeb ? 1100 : (isVid ? 280 : 180))
                    : (isWeb ? 900 : (isVid ? 220 : 140));
                int maxReadyMs = isWeb ? 7000 : (isVid ? 3200 : 2400);
                double minStd = isWeb ? 28.0 : 6.0;
                double minMean = isWeb ? 18.0 : 4.0;
                double minEdge = isWeb ? 7.0 : 2.0;
                bool sawBlankOrSwap = !reusingHwnd;
                bool sawRealFrame = false;
                double lastMean = 0.0, lastStd = 0.0, lastEdge = 0.0;
                while (sw.ElapsedMilliseconds < maxReadyMs)
                {
                    if (!IsSeqActive(seq)) return false;
                    uint curEx = unchecked((uint)GetWindowLongW(hwnd, GWL_EXSTYLE));
                    if ((curEx & WS_EX_TOOLWINDOW) == 0 || (curEx & WS_EX_APPWINDOW) != 0 || (curEx & WS_EX_LAYERED) == 0)
                        EnforcePreviewStyles(hwnd, true, false);

                    if (sw.ElapsedMilliseconds >= minWaitMs)
                    {
                        if (!IsWindowResponsive(hwnd, 300))
                        {
                            lock (_lock) { if (_loadSeq == seq) _lastError = "Preview window unresponsive"; }
                            return false;
                        }
                        int cw, ch;
                        double meanL, stdL, edgeL;
                        if (CaptureHwndToJpeg(hwnd, null, 0, out cw, out ch, out meanL, out stdL, out edgeL, true))
                        {
                            lastMean = meanL; lastStd = stdL; lastEdge = edgeL;
                            if (!sawBlankOrSwap)
                            {
                                bool looksBlank = stdL < 2.5 && meanL < 5.0;
                                bool looksChanged = prevMean >= 0.0
                                    && (Math.Abs(meanL - prevMean) > 3.5 || Math.Abs(stdL - prevStd) > 3.5 || Math.Abs(edgeL - prevEdge) > 2.5);
                                if (looksBlank || looksChanged || sw.ElapsedMilliseconds >= 850)
                                    sawBlankOrSwap = true;
                            }
                            if (sawBlankOrSwap && stdL >= minStd && meanL >= minMean && edgeL >= minEdge)
                            {
                                sawRealFrame = true;
                                break;
                            }
                        }
                    }
                    Thread.Sleep(110);
                }

                if (!IsSeqActive(seq)) return false;

                // If renderer timed out on a genuinely dark/minimal wallpaper, reveal only if non-blank; never reveal pure black!
                if (!sawRealFrame && !(lastStd >= 6.0 || lastMean >= 8.0))
                {
                    lock (_lock)
                    {
                        if (_loadSeq == seq)
                        {
                            _lastError = "Renderer produced blank frame";
                            HideWindowImmediateLocked();
                        }
                    }
                    return false;
                }

                // Brief settle for CEF/Live2D fade-in before snapping still JPEG
                if (sawRealFrame && isWeb)
                    Thread.Sleep(240);

                if (!IsSeqActive(seq)) return false;

                // Grab crisp live still JPEG only when missing AND frame is genuinely rich (never save blank/loading gradient!)
                bool snapSaved = false;
                if (sawRealFrame && !string.IsNullOrEmpty(snapPath))
                {
                    bool needSnap = !File.Exists(snapPath);
                    if (!needSnap)
                    {
                        try { if (new FileInfo(snapPath).Length < 5000) needSnap = true; } catch { needSnap = true; }
                    }
                    if (needSnap)
                    {
                        int cw, ch;
                        double meanL, stdL, edgeL;
                        if (CaptureHwndToJpeg(hwnd, null, 0, out cw, out ch, out meanL, out stdL, out edgeL, true)
                            && stdL >= 20.0 && meanL >= 10.0 && edgeL >= 4.5)
                        {
                            if (CaptureHwndToJpeg(hwnd, snapPath, 1920, out cw, out ch, out meanL, out stdL, out edgeL, true))
                            {
                                try { snapSaved = File.Exists(snapPath) && new FileInfo(snapPath).Length >= 5000; } catch { snapSaved = false; }
                            }
                        }
                    }
                    else
                    {
                        snapSaved = true;
                    }
                }

                // Reveal atomically at the LATEST geometry/clip/z-order
                lock (_lock)
                {
                    if (!_running || !_wantVisible || _loadSeq != seq)
                        return false;
                    bool shown = PositionAndShow(hwnd, _x, _y, _w, _h, _radius, _poly, _excludeCircle, _anchorTitle, _aboveAnchor, _alpha);
                    if (!shown)
                    {
                        HideWindowImmediateLocked();
                        return false;
                    }
                    _ready = true;
                    _snapReady = snapSaved;
                    _lastError = "";
                    return true;
                }
            }

            private void HandleClient(object state)
            {
                var client = (TcpClient)state;
                try
                {
                    client.ReceiveTimeout = 5000;
                    client.SendTimeout = 5000;
                    using (client)
                    using (NetworkStream ns = client.GetStream())
                    {
                        string method, path, query, body;
                        Dictionary<string, string> headers;
                        if (!ReadHttpRequest(ns, out method, out path, out query, out headers, out body))
                            return;

                        if (method == "OPTIONS")
                        {
                            WriteHttpResponse(ns, 204, "No Content", "");
                            return;
                        }

                        string reqToken = ExtractQueryParam(query, "t");
                        if (string.IsNullOrEmpty(reqToken))
                            headers.TryGetValue("x-token", out reqToken);
                        if (!string.Equals(reqToken, _token, StringComparison.Ordinal))
                        {
                            WriteHttpResponse(ns, 403, "Forbidden", "{\"ok\":false,\"error\":\"forbidden\"}");
                            return;
                        }

                        lock (_lock) { _lastClientTicks = DateTime.UtcNow.Ticks; }

                        if (path == "/health" || path == "/status")
                        {
                            string resp = BuildStatusJson();
                            WriteHttpResponse(ns, 200, "OK", resp);
                            return;
                        }
                        if (path == "/show" && method == "POST")
                        {
                            string resp = HandleShow(body);
                            WriteHttpResponse(ns, 200, "OK", resp);
                            return;
                        }
                        if (path == "/rect" && method == "POST")
                        {
                            string resp = HandleRect(body);
                            WriteHttpResponse(ns, 200, "OK", resp);
                            return;
                        }
                        if (path == "/hide" && method == "POST")
                        {
                            lock (_lock)
                            {
                                _loadSeq++;
                                HideWindowImmediateLocked();
                            }
                            WriteHttpResponse(ns, 200, "OK", "{\"ok\":true}");
                            return;
                        }
                        if (path == "/close" && method == "POST")
                        {
                            ClosePreviewWindowSync(false);
                            WriteHttpResponse(ns, 200, "OK", "{\"ok\":true}");
                            return;
                        }
                        if (path == "/close-if-hidden" && method == "POST")
                        {
                            bool closed = ClosePreviewWindowSync(true);
                            WriteHttpResponse(ns, 200, "OK", closed ? "{\"ok\":true}" : "{\"ok\":true,\"skipped\":true}");
                            return;
                        }
                        if (path == "/capture-desktop" && method == "POST")
                        {
                            string resp = HandleCaptureDesktop(body);
                            WriteHttpResponse(ns, 200, "OK", resp);
                            return;
                        }
                        if (path == "/shutdown" && method == "POST")
                        {
                            WriteHttpResponse(ns, 200, "OK", "{\"ok\":true}");
                            _running = false;
                            try { _listener.Stop(); } catch { }
                            return;
                        }

                        WriteHttpResponse(ns, 404, "Not Found", "{\"ok\":false,\"error\":\"not_found\"}");
                    }
                }
                catch { }
            }

            private string BuildStatusJson()
            {
                lock (_lock)
                {
                    var sb = new StringBuilder(320);
                    sb.Append("{\"ok\":true,\"pid\":").Append(Process.GetCurrentProcess().Id)
                      .Append(",\"seq\":").Append(_loadSeq)
                      .Append(",\"visible\":").Append(_wantVisible ? "true" : "false")
                      .Append(",\"ready\":").Append(_ready ? "true" : "false")
                      .Append(",\"snapReady\":").Append(_snapReady ? "true" : "false")
                      .Append(",\"hwnd\":").Append(_weHwnd.ToInt64())
                      .Append(",\"projectPath\":"); AppendJsonString(sb, _projectPath);
                    sb.Append(",\"snapPath\":"); AppendJsonString(sb, _snapPath);
                    sb.Append(",\"error\":"); AppendJsonString(sb, _lastError);
                    sb.Append('}');
                    return sb.ToString();
                }
            }

            private string HandleShow(string body)
            {
                if (string.IsNullOrEmpty(body)) return "{\"ok\":false,\"error\":\"empty body\"}";
                string proj = ReadJsonStringMember(body, 0, body.Length, "projectPath").Trim();
                if (string.IsNullOrEmpty(proj)) return "{\"ok\":false,\"error\":\"missing projectPath\"}";
                try { proj = Path.GetFullPath(proj); } catch { }

                int x = ReadJsonIntMember(body, 0, body.Length, "x", 0);
                int y = ReadJsonIntMember(body, 0, body.Length, "y", 0);
                int w = Math.Max(16, ReadJsonIntMember(body, 0, body.Length, "w", 640));
                int h = Math.Max(16, ReadJsonIntMember(body, 0, body.Length, "h", 360));
                int radius = Math.Max(0, ReadJsonIntMember(body, 0, body.Length, "radius", 0));
                int alphaInt = Math.Max(0, Math.Min(255, ReadJsonIntMember(body, 0, body.Length, "alpha", 255)));
                POINT[] poly = ReadJsonPolyMember(body, 0, body.Length, "poly");
                double[] excl = ReadJsonDoubleArrayMember(body, 0, body.Length, "excludeCircle");
                string anchorTitle = ReadJsonStringMember(body, 0, body.Length, "anchorTitle");
                bool aboveAnchor = ReadJsonBoolMember(body, 0, body.Length, "aboveAnchor", true);
                string snapPath = ReadJsonStringMember(body, 0, body.Length, "snapPath");

                long seq;
                bool readyNow = false;
                bool sameProject = false;
                bool snapReadyNow = false;

                lock (_lock)
                {
                    _x = x; _y = y; _w = w; _h = h; _radius = radius;
                    _poly = poly; _excludeCircle = excl;
                    _anchorTitle = anchorTitle; _aboveAnchor = aboveAnchor;
                    _snapPath = snapPath; _alpha = (byte)alphaInt;
                    _wantVisible = true;
                    _hiddenSinceTicks = 0;

                    IntPtr liveH = ResolvePreviewHwndLocked();
                    bool canReuse = liveH != IntPtr.Zero
                        && IsWindow(liveH)
                        && string.Equals(_loadedProjectPath, proj, StringComparison.OrdinalIgnoreCase)
                        && !string.IsNullOrEmpty(_loadedProjectPath);

                    if (canReuse && _ready)
                    {
                        sameProject = true;
                        _projectPath = proj;
                        seq = _loadSeq;
                        snapReadyNow = _snapReady;
                    }
                    else
                    {
                        // New project or cold window: cloak old frame and kick async loader
                        if (!string.Equals(_projectPath, proj, StringComparison.OrdinalIgnoreCase) || !_loadWorkerBusy)
                        {
                            _loadSeq++;
                            _projectPath = proj;
                            _ready = false;
                            _snapReady = false;
                            _lastError = "";
                            if (liveH != IntPtr.Zero && IsWindow(liveH))
                                MoveOffscreenAndCloak(liveH);
                            TriggerLoaderLocked();
                        }
                        seq = _loadSeq;
                    }
                }

                if (sameProject)
                {
                    IntPtr liveHwndToShow;
                    int rx, ry, rw, rh, rrad;
                    POINT[] rpoly;
                    double[] rexcl;
                    string ranch;
                    bool rabove;
                    byte ralpha;
                    lock (_lock)
                    {
                        liveHwndToShow = (_wantVisible && _ready && _loadSeq == seq) ? _weHwnd : IntPtr.Zero;
                        rx = _x; ry = _y; rw = _w; rh = _h; rrad = _radius;
                        rpoly = _poly; rexcl = _excludeCircle;
                        ranch = _anchorTitle; rabove = _aboveAnchor; ralpha = _alpha;
                        snapReadyNow = _snapReady;
                    }
                    if (liveHwndToShow != IntPtr.Zero)
                    {
                        if (PositionAndShow(liveHwndToShow, rx, ry, rw, rh, rrad, rpoly, rexcl, ranch, rabove, ralpha))
                        {
                            readyNow = true;
                        }
                        else
                        {
                            lock (_lock)
                            {
                                if (_loadSeq == seq) HideWindowImmediateLocked();
                            }
                            snapReadyNow = false;
                        }
                    }
                }

                var sb = new StringBuilder(256);
                sb.Append("{\"ok\":true,\"seq\":").Append(seq)
                  .Append(",\"ready\":").Append(readyNow ? "true" : "false")
                  .Append(",\"sameProject\":").Append(sameProject ? "true" : "false")
                  .Append(",\"snapReady\":").Append(snapReadyNow ? "true" : "false")
                  .Append(",\"snapPath\":"); AppendJsonString(sb, snapPath);
                sb.Append('}');
                return sb.ToString();
            }

            private string HandleRect(string body)
            {
                if (string.IsNullOrEmpty(body)) return "{\"ok\":false}";
                int x = ReadJsonIntMember(body, 0, body.Length, "x", int.MinValue);
                int y = ReadJsonIntMember(body, 0, body.Length, "y", int.MinValue);
                int w = ReadJsonIntMember(body, 0, body.Length, "w", int.MinValue);
                int h = ReadJsonIntMember(body, 0, body.Length, "h", int.MinValue);
                int radius = ReadJsonIntMember(body, 0, body.Length, "radius", -1);
                int alphaInt = ReadJsonIntMember(body, 0, body.Length, "alpha", -1);
                POINT[] poly = ReadJsonPolyMember(body, 0, body.Length, "poly");
                double[] excl = ReadJsonDoubleArrayMember(body, 0, body.Length, "excludeCircle");
                bool hasPolyKey = body.IndexOf("\"poly\"", StringComparison.Ordinal) >= 0;
                bool hasExclKey = body.IndexOf("\"excludeCircle\"", StringComparison.Ordinal) >= 0;
                string anchorTitle = ReadJsonStringMember(body, 0, body.Length, "anchorTitle");
                bool hasAboveKey = body.IndexOf("\"aboveAnchor\"", StringComparison.Ordinal) >= 0;
                bool aboveAnchor = ReadJsonBoolMember(body, 0, body.Length, "aboveAnchor", _aboveAnchor);

                IntPtr posHwnd = IntPtr.Zero;
                long posSeq = 0;
                int px = 0, py = 0, pw = 0, ph = 0, prad = 0;
                POINT[] ppoly = null;
                double[] pexcl = null;
                string panch = "";
                bool pabove = true;
                byte palpha = 255;

                lock (_lock)
                {
                    if (x != int.MinValue) _x = x;
                    if (y != int.MinValue) _y = y;
                    if (w != int.MinValue) _w = Math.Max(16, w);
                    if (h != int.MinValue) _h = Math.Max(16, h);
                    if (radius >= 0) _radius = radius;
                    if (alphaInt >= 0) _alpha = (byte)Math.Max(0, Math.Min(255, alphaInt));
                    if (hasPolyKey) _poly = poly;
                    if (hasExclKey) _excludeCircle = excl;
                    if (!string.IsNullOrEmpty(anchorTitle)) _anchorTitle = anchorTitle;
                    if (hasAboveKey) _aboveAnchor = aboveAnchor;

                    if (_wantVisible && _ready && _weHwnd != IntPtr.Zero && IsWindow(_weHwnd))
                    {
                        posHwnd = _weHwnd;
                        posSeq = _loadSeq;
                        px = _x; py = _y; pw = _w; ph = _h; prad = _radius;
                        ppoly = _poly; pexcl = _excludeCircle;
                        panch = _anchorTitle; pabove = _aboveAnchor; palpha = _alpha;
                    }
                }

                if (posHwnd != IntPtr.Zero)
                {
                    if (!PositionAndShow(posHwnd, px, py, pw, ph, prad, ppoly, pexcl, panch, pabove, palpha))
                    {
                        lock (_lock)
                        {
                            if (_loadSeq == posSeq) HideWindowImmediateLocked();
                        }
                    }
                }
                return "{\"ok\":true}";
            }

            private string HandleCaptureDesktop(string body)
            {
                string outPath = ReadJsonStringMember(body ?? "", 0, (body ?? "").Length, "outPath");
                int maxDim = ReadJsonIntMember(body ?? "", 0, (body ?? "").Length, "maxDim", 2560);
                if (string.IsNullOrEmpty(outPath)) return "{\"ok\":false,\"error\":\"missing outPath\"}";
                IntPtr hwnd = GetActiveWpeHwnd();
                if (hwnd == IntPtr.Zero)
                    return "{\"ok\":false,\"active\":false}";
                int cw, ch;
                double meanL, stdL, edgeL;
                bool ok = CaptureDesktopWpeToJpeg(hwnd, outPath, maxDim, out cw, out ch, out meanL, out stdL, out edgeL, true);
                var sb = new StringBuilder(256);
                sb.Append("{\"ok\":").Append(ok ? "true" : "false")
                  .Append(",\"active\":true,\"width\":").Append(cw)
                  .Append(",\"height\":").Append(ch)
                  .Append(",\"path\":"); AppendJsonString(sb, ok ? outPath : "");
                sb.Append('}');
                return sb.ToString();
            }

            private static bool ReadHttpRequest(NetworkStream ns, out string method, out string path, out string query, out Dictionary<string, string> headers, out string body)
            {
                method = ""; path = ""; query = ""; body = "";
                headers = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);

                var ms = new MemoryStream();
                byte[] buf = new byte[4096];
                int headerEnd = -1;
                while (headerEnd < 0)
                {
                    int n = ns.Read(buf, 0, buf.Length);
                    if (n <= 0) return false;
                    ms.Write(buf, 0, n);
                    byte[] arr = ms.ToArray();
                    headerEnd = IndexOfCrLfCrLf(arr);
                    if (arr.Length > 65536 && headerEnd < 0) return false;
                }

                byte[] all = ms.ToArray();
                string headText = Encoding.ASCII.GetString(all, 0, headerEnd);
                string[] lines = headText.Split(new[] { "\r\n" }, StringSplitOptions.None);
                if (lines.Length == 0) return false;
                string[] reqParts = lines[0].Split(' ');
                if (reqParts.Length < 2) return false;
                method = reqParts[0].ToUpperInvariant();
                string rawTarget = reqParts[1];
                int qIdx = rawTarget.IndexOf('?');
                if (qIdx >= 0)
                {
                    path = rawTarget.Substring(0, qIdx);
                    query = rawTarget.Substring(qIdx + 1);
                }
                else
                {
                    path = rawTarget;
                }

                int contentLength = 0;
                for (int i = 1; i < lines.Length; i++)
                {
                    int col = lines[i].IndexOf(':');
                    if (col <= 0) continue;
                    string k = lines[i].Substring(0, col).Trim();
                    string v = lines[i].Substring(col + 1).Trim();
                    headers[k] = v;
                    if (string.Equals(k, "Content-Length", StringComparison.OrdinalIgnoreCase))
                        int.TryParse(v, out contentLength);
                }

                int bodyStart = headerEnd + 4;
                int already = all.Length - bodyStart;
                if (contentLength > 0 && contentLength <= 262144)
                {
                    byte[] bodyBytes = new byte[contentLength];
                    int copied = Math.Min(already, contentLength);
                    if (copied > 0) Buffer.BlockCopy(all, bodyStart, bodyBytes, 0, copied);
                    int off = copied;
                    while (off < contentLength)
                    {
                        int n = ns.Read(bodyBytes, off, contentLength - off);
                        if (n <= 0) break;
                        off += n;
                    }
                    body = Encoding.UTF8.GetString(bodyBytes, 0, off);
                }
                return true;
            }

            private static int IndexOfCrLfCrLf(byte[] a)
            {
                for (int i = 0; i <= a.Length - 4; i++)
                    if (a[i] == 13 && a[i + 1] == 10 && a[i + 2] == 13 && a[i + 3] == 10)
                        return i;
                return -1;
            }

            private static string ExtractQueryParam(string query, string key)
            {
                if (string.IsNullOrEmpty(query)) return "";
                string[] parts = query.Split('&');
                for (int i = 0; i < parts.Length; i++)
                {
                    int eq = parts[i].IndexOf('=');
                    if (eq <= 0) continue;
                    string k = parts[i].Substring(0, eq);
                    if (string.Equals(k, key, StringComparison.Ordinal))
                        return Uri.UnescapeDataString(parts[i].Substring(eq + 1));
                }
                return "";
            }

            private static void WriteHttpResponse(NetworkStream ns, int code, string reason, string jsonBody)
            {
                byte[] bodyBytes = Encoding.UTF8.GetBytes(jsonBody ?? "");
                string hdr = string.Format(
                    CultureInfo.InvariantCulture,
                    "HTTP/1.1 {0} {1}\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: {2}\r\nAccess-Control-Allow-Origin: *\r\nAccess-Control-Allow-Headers: Content-Type, X-Token\r\nAccess-Control-Allow-Methods: GET, POST, OPTIONS\r\nConnection: close\r\n\r\n",
                    code, reason, bodyBytes.Length);
                byte[] hdrBytes = Encoding.ASCII.GetBytes(hdr);
                ns.Write(hdrBytes, 0, hdrBytes.Length);
                if (bodyBytes.Length > 0)
                    ns.Write(bodyBytes, 0, bodyBytes.Length);
                ns.Flush();
            }
        }

        private static void RunLiveHostStart(string weExeHint, string stateFile, int parentPidArg)
        {
            if (string.IsNullOrEmpty(stateFile))
            {
                string local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
                stateFile = Path.Combine(local, @"YASB\data\Wallpapers\live_host.json");
            }

            // 1) Reuse existing healthy daemon if already running
            try
            {
                if (File.Exists(stateFile))
                {
                    string raw = File.ReadAllText(stateFile, Encoding.UTF8);
                    int oldPort = ReadJsonIntMember(raw, 0, raw.Length, "port", 0);
                    int oldPid = ReadJsonIntMember(raw, 0, raw.Length, "pid", 0);
                    string oldTok = ReadJsonStringMember(raw, 0, raw.Length, "token");
                    if (oldPort > 0 && !string.IsNullOrEmpty(oldTok) && TryProbeLiveHostHealth(oldPort, oldTok, 250))
                    {
                        var sbReuse = new StringBuilder(160);
                        sbReuse.Append("{\"ok\":true,\"reused\":true,\"pid\":").Append(oldPid)
                               .Append(",\"port\":").Append(oldPort)
                               .Append(",\"token\":"); AppendJsonString(sbReuse, oldTok);
                        sbReuse.Append('}');
                        Console.WriteLine(sbReuse.ToString());
                        return;
                    }
                }
            }
            catch { }

            // 2) Spawn detached background `live-host` daemon
            int watchPid = parentPidArg >= 0 ? parentPidArg : FindAncestorHostPid();
            string selfExe = Process.GetCurrentProcess().MainModule.FileName;
            var argSb = new StringBuilder(256);
            if (!string.IsNullOrEmpty(weExeHint))
                argSb.Append("--we-exe \"").Append(weExeHint.Replace("\"", "\\\"")).Append("\" ");
            argSb.Append("--state-file \"").Append(stateFile.Replace("\"", "\\\"")).Append("\" ");
            argSb.Append("--parent-pid ").Append(watchPid.ToString(CultureInfo.InvariantCulture)).Append(" live-host");

            // Only remove stale stateFile if its recorded PID is already dead (avoid clobbering a racing startup)
            try
            {
                if (File.Exists(stateFile))
                {
                    string staleRaw = File.ReadAllText(stateFile, Encoding.UTF8);
                    int stalePid = ReadJsonIntMember(staleRaw, 0, staleRaw.Length, "pid", 0);
                    if (!IsPidAlive(stalePid))
                        File.Delete(stateFile);
                }
            }
            catch { }

            Process p = StartWeExeAsync(selfExe, argSb.ToString());
            if (p != null) { try { p.Dispose(); } catch { } }

            var sw = Stopwatch.StartNew();
            while (sw.ElapsedMilliseconds < 3500)
            {
                try
                {
                    if (File.Exists(stateFile))
                    {
                        string raw = File.ReadAllText(stateFile, Encoding.UTF8);
                        int port = ReadJsonIntMember(raw, 0, raw.Length, "port", 0);
                        int pid = ReadJsonIntMember(raw, 0, raw.Length, "pid", 0);
                        string tok = ReadJsonStringMember(raw, 0, raw.Length, "token");
                        if (port > 0 && !string.IsNullOrEmpty(tok) && TryProbeLiveHostHealth(port, tok, 250))
                        {
                            var sbOk = new StringBuilder(160);
                            sbOk.Append("{\"ok\":true,\"reused\":false,\"pid\":").Append(pid)
                                .Append(",\"port\":").Append(port)
                                .Append(",\"token\":"); AppendJsonString(sbOk, tok);
                            sbOk.Append('}');
                            Console.WriteLine(sbOk.ToString());
                            return;
                        }
                    }
                }
                catch { }
                Thread.Sleep(35);
            }

            WriteError("LiveHost daemon failed to start within 3.5s");
        }

        // Invisible offscreen native WE still capture (`snap-we`) for Web/Live2D or complex Scene wallpapers
        // that have no static composite on disk. Never shows on screen, never steals focus, never saves blank/loading frames.
        private static void RunSnapWe(string weExeHint, string snapDir, string dirsPipe)
        {
            try { SetProcessDpiAwarenessContext(new IntPtr(-4)); } catch { }
            const string SnapWinName = "MatterSnapPreview";
            const int GWL_EXSTYLE = -20;
            const uint WS_EX_APPWINDOW = 0x00040000U;
            const uint WS_EX_TOOLWINDOW = 0x00000080U;
            const uint WS_EX_NOACTIVATE = 0x08000000U;
            const uint WS_EX_TRANSPARENT = 0x00000020U;
            const uint WS_EX_LAYERED = 0x00080000U;
            const uint LWA_ALPHA = 0x0002U;

            string weExe = ResolveRunningWeExe(weExeHint);
            bool hasTray = !string.IsNullOrEmpty(weExe) && FindWindowW("WPETrayWindow", null) != IntPtr.Zero;
            if (string.IsNullOrEmpty(weExe) || !hasTray)
            {
                Console.WriteLine("{\"ok\":false,\"error\":\"Wallpaper Engine not running\",\"results\":{}}");
                return;
            }
            if (string.IsNullOrEmpty(snapDir))
            {
                string local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
                snapDir = Path.Combine(local, @"YASB\data\Wallpapers\we_hd_previews");
            }
            try { if (!Directory.Exists(snapDir)) Directory.CreateDirectory(snapDir); } catch { }

            string[] rawDirs = (dirsPipe ?? "").Split(new[] { '|' }, StringSplitOptions.RemoveEmptyEntries);
            var outSb = new StringBuilder(1024);
            outSb.Append("{\"ok\":true,\"results\":{");
            bool firstRes = true;
            bool openedAny = false;
            double prevMean = -1.0, prevStd = -1.0, prevEdge = -1.0;

            bool snapMuxLocked = false;
            Mutex snapMux = null;
            try
            {
                snapMux = new Mutex(false, @"Local\MatterWeSnapMutex");
                try { snapMuxLocked = snapMux.WaitOne(30000); }
                catch (AbandonedMutexException) { snapMuxLocked = true; }
            }
            catch { snapMuxLocked = true; }
            if (!snapMuxLocked)
            {
                if (snapMux != null) { try { snapMux.Dispose(); } catch { } }
                Console.WriteLine("{\"ok\":false,\"error\":\"snap-we busy\",\"results\":{}}");
                return;
            }

            try
            {
                foreach (string rd in rawDirs)
                {
                    string dir = (rd ?? "").Trim();
                    if (string.IsNullOrEmpty(dir)) continue;
                    try { dir = Path.GetFullPath(dir).TrimEnd('\\', '/'); } catch { }
                    string projPath = Path.Combine(dir, "project.json");
                    if (!File.Exists(projPath)) continue;

                    string metaType = "";
                    try
                    {
                        string pj = File.ReadAllText(projPath, Encoding.UTF8);
                        metaType = ReadJsonStringMember(pj, 0, pj.Length, "type").Trim().ToLowerInvariant();
                    }
                    catch { }
                    bool isWeb = metaType == "web" || metaType == "application";

                    string key = ComputeMd5Key16(dir.ToLowerInvariant());
                    string dstPath = Path.Combine(snapDir, key + "_ext.jpg");

                    IntPtr existing = FindWindowW(null, SnapWinName);
                    bool reusing = existing != IntPtr.Zero && IsWindow(existing);
                    if (reusing)
                    {
                        int pw, ph;
                        CaptureHwndToJpeg(existing, null, 0, out pw, out ph, out prevMean, out prevStd, out prevEdge, true);
                    }

                    int snapOffX, snapOffY;
                    GetPositiveOffscreenPoint(out snapOffX, out snapOffY);
                    string quotedProj = "\"" + projPath.Replace("\"", "\\\"") + "\"";
                    string rawArgs = string.Format(
                        CultureInfo.InvariantCulture,
                        "-control openWallpaper -file {0} -playInWindow \"{1}\" -x {2} -y {3} -width 1280 -height 720 -borderless -activate 0",
                        quotedProj, SnapWinName, snapOffX, snapOffY);
                    bool muxOk;
                    Mutex mux = AcquireWeControlMutex(2500, out muxOk);
                    try
                    {
                        Process p = StartWeExeAsync(weExe, rawArgs);
                        if (p != null) { try { p.Dispose(); } catch { } }
                    }
                    finally
                    {
                        ReleaseWeControlMutex(mux, muxOk);
                    }
                    openedAny = true;

                    IntPtr hwnd = IntPtr.Zero;
                    var sw = Stopwatch.StartNew();
                    while (sw.ElapsedMilliseconds < 4000)
                    {
                        hwnd = FindWindowW(null, SnapWinName);
                        if (hwnd != IntPtr.Zero && IsWindow(hwnd))
                        {
                            uint ex = unchecked((uint)GetWindowLongW(hwnd, GWL_EXSTYLE));
                            uint newEx = (ex & ~WS_EX_APPWINDOW) | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_TRANSPARENT | WS_EX_LAYERED;
                            if (newEx != ex)
                            {
                                SetWindowLongW(hwnd, GWL_EXSTYLE, unchecked((int)newEx));
                                SetWindowPos(hwnd, IntPtr.Zero, 0, 0, 0, 0, 0x0002U | 0x0001U | 0x0004U | 0x0010U | 0x0020U | 0x4000U);
                            }
                            TryRemoveFromTaskbar(hwnd);
                            TryExcludeFromPeek(hwnd);
                            SetLayeredWindowAttributes(hwnd, 0, 0, LWA_ALPHA);
                            break;
                        }
                        Thread.Sleep(5);
                    }
                    if (hwnd == IntPtr.Zero || !IsWindow(hwnd)) continue;

                    int minWaitMs = isWeb ? 800 : 280;
                    int maxWaitMs = isWeb ? 9000 : 3800;
                    double reqStd = isWeb ? 24.0 : 12.0;
                    double reqMean = isWeb ? 10.0 : 6.0;
                    double reqEdge = isWeb ? 5.0 : 3.0;
                    bool sawSwap = !reusing;
                    bool ready = false;
                    while (sw.ElapsedMilliseconds < maxWaitMs)
                    {
                        uint ex = unchecked((uint)GetWindowLongW(hwnd, GWL_EXSTYLE));
                        if ((ex & WS_EX_LAYERED) == 0 || (ex & WS_EX_TOOLWINDOW) == 0 || (ex & WS_EX_APPWINDOW) != 0)
                        {
                            SetWindowLongW(hwnd, GWL_EXSTYLE, unchecked((int)((ex & ~WS_EX_APPWINDOW) | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_TRANSPARENT | WS_EX_LAYERED)));
                            SetWindowPos(hwnd, IntPtr.Zero, 0, 0, 0, 0, 0x0002U | 0x0001U | 0x0004U | 0x0010U | 0x0020U | 0x4000U);
                            TryRemoveFromTaskbar(hwnd);
                            TryExcludeFromPeek(hwnd);
                        }
                        SetLayeredWindowAttributes(hwnd, 0, 0, LWA_ALPHA);

                        if (sw.ElapsedMilliseconds >= minWaitMs)
                        {
                            int cw, ch;
                            double mL, sL, eL;
                            if (CaptureHwndToJpeg(hwnd, null, 0, out cw, out ch, out mL, out sL, out eL, true))
                            {
                                if (!sawSwap)
                                {
                                    bool looksBlank = sL < 2.5 && mL < 5.0;
                                    bool looksChanged = prevMean >= 0.0
                                        && (Math.Abs(mL - prevMean) > 3.5 || Math.Abs(sL - prevStd) > 3.5 || Math.Abs(eL - prevEdge) > 2.5);
                                    if (looksBlank || looksChanged || sw.ElapsedMilliseconds >= 950)
                                        sawSwap = true;
                                }
                                if (sawSwap && sL >= reqStd && mL >= reqMean && eL >= reqEdge)
                                {
                                    ready = true;
                                    break;
                                }
                            }
                        }
                        Thread.Sleep(80);
                    }

                    if (ready) Thread.Sleep(isWeb ? 450 : 140);

                    int fw = 0, fh = 0;
                    double fm = 0.0, fs = 0.0, fe = 0.0;
                    bool saved = false;
                    if (ready && CaptureHwndToJpeg(hwnd, null, 0, out fw, out fh, out fm, out fs, out fe, true)
                        && fs >= 18.0 && fm >= 8.0 && fe >= 4.0)
                    {
                        saved = CaptureHwndToJpeg(hwnd, dstPath, 1920, out fw, out fh, out fm, out fs, out fe, true);
                    }

                    if (saved && File.Exists(dstPath))
                    {
                        if (!firstRes) outSb.Append(',');
                        firstRes = false;
                        AppendJsonString(outSb, dir.ToLowerInvariant());
                        outSb.Append(":{\"ok\":true,\"path\":"); AppendJsonString(outSb, dstPath);
                        outSb.Append(",\"width\":").Append(fw)
                             .Append(",\"height\":").Append(fh)
                             .Append(",\"mean\":").Append(fm.ToString("F1", CultureInfo.InvariantCulture))
                             .Append(",\"std\":").Append(fs.ToString("F1", CultureInfo.InvariantCulture))
                             .Append(",\"edge\":").Append(fe.ToString("F1", CultureInfo.InvariantCulture))
                             .Append('}');
                    }
                }
            }
            finally
            {
                if (openedAny || FindWindowW(null, SnapWinName) != IntPtr.Zero)
                    CloseNamedWeWindow(weExe, SnapWinName);
                if (snapMux != null)
                {
                    try { if (snapMuxLocked) snapMux.ReleaseMutex(); } catch { }
                    try { snapMux.Dispose(); } catch { }
                }
            }

            outSb.Append("}}");
            Console.WriteLine(outSb.ToString());
        }

        private static void RunWeControl(string weExe, string ctlCmd, int monitor)
        {
            if (string.IsNullOrEmpty(weExe) || !File.Exists(weExe))
            {
                WriteError("Wallpaper Engine executable not found");
                return;
            }
            string c = (ctlCmd ?? "").Trim().ToLowerInvariant();
            if (c == "openui")
            {
                bool started = false;
                try { started = Process.Start(weExe) != null; } catch { }
                Console.WriteLine("{\"ok\":" + (started ? "true" : "false") + ",\"control\":\"openUI\"}");
                return;
            }
            var allowed = new Dictionary<string, string>
            {
                { "pause", "pause" }, { "play", "play" }, { "stop", "stop" },
                { "mute", "mute" }, { "unmute", "unmute" },
                { "nextwallpaper", "nextWallpaper" },
                { "hideicons", "hideIcons" }, { "showicons", "showIcons" }
            };
            string real;
            if (!allowed.TryGetValue(c, out real))
            {
                WriteError("Unknown control command: " + ctlCmd);
                return;
            }
            string rawArgs = "-control " + real;
            if (monitor >= 0 && real == "nextWallpaper")
                rawArgs += " -monitor " + monitor.ToString(CultureInfo.InvariantCulture);
            bool ok = InvokeWeExe(weExe, rawArgs);
            Console.WriteLine("{\"ok\":" + (ok ? "true" : "false") + ",\"control\":\"" + real + "\"}");
        }

        private static bool IsCmykJpeg(string path)
        {
            try
            {
                using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
                {
                    int b0 = fs.ReadByte();
                    int b1 = fs.ReadByte();
                    if (b0 != 0xFF || b1 != 0xD8) return false;
                    long maxPos = Math.Min(fs.Length, 1024L * 1024L);
                    while (fs.Position < maxPos)
                    {
                        int b = fs.ReadByte();
                        if (b < 0) break;
                        if (b != 0xFF) continue;
                        int m = fs.ReadByte();
                        while (m == 0xFF) m = fs.ReadByte();
                        if (m < 0 || m == 0xD9 || m == 0xDA) break;
                        if (m == 0x01 || (m >= 0xD0 && m <= 0xD8)) continue;
                        int hi = fs.ReadByte();
                        int lo = fs.ReadByte();
                        if (hi < 0 || lo < 0) break;
                        int segLen = (hi << 8) | lo;
                        if (segLen < 2) break;
                        bool isSof = (m >= 0xC0 && m <= 0xC3) || (m >= 0xC5 && m <= 0xC7)
                            || (m >= 0xC9 && m <= 0xCB) || (m >= 0xCD && m <= 0xCF);
                        if (isSof && segLen >= 8)
                        {
                            byte[] hdr = new byte[6];
                            if (fs.Read(hdr, 0, 6) == 6)
                                return hdr[5] == 4;
                            break;
                        }
                        fs.Seek(segLen - 2, SeekOrigin.Current);
                    }
                }
            }
            catch { }
            return false;
        }

        private static ImageCodecInfo GetJpegEncoder()
        {
            foreach (var c in ImageCodecInfo.GetImageEncoders())
            {
                if (c.FormatID == ImageFormat.Jpeg.Guid) return c;
            }
            return null;
        }

        private static bool ConvertToSrgbJpeg(string srcPath, out string outPath)
        {
            outPath = "";
            try
            {
                string local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
                string cacheDir = Path.Combine(local, "YASB", "data", "Wallpapers", "static_srgb_cache");
                Directory.CreateDirectory(cacheDir);
                string slot0 = Path.Combine(cacheDir, "current_srgb_0.jpg");
                string slot1 = Path.Combine(cacheDir, "current_srgb_1.jpg");
                // Alternate between 2 slots so we never overwrite a file currently bound by Explorer/Qt
                string target = slot0;
                if (File.Exists(slot0))
                {
                    if (!File.Exists(slot1))
                        target = slot1;
                    else
                        target = File.GetLastWriteTimeUtc(slot0) <= File.GetLastWriteTimeUtc(slot1) ? slot0 : slot1;
                }
                string altTarget = string.Equals(target, slot0, StringComparison.OrdinalIgnoreCase) ? slot1 : slot0;
                string tmp = UniqueTmpPath(target);
                try
                {
                    using (var img = Image.FromFile(srcPath))
                    {
                        try
                        {
                            if (Array.IndexOf(img.PropertyIdList, 0x0112) >= 0)
                            {
                                var prop = img.GetPropertyItem(0x0112);
                                if (prop != null && prop.Value != null && prop.Value.Length >= 2)
                                {
                                    int orient = BitConverter.ToUInt16(prop.Value, 0);
                                    if (orient == 2) img.RotateFlip(RotateFlipType.RotateNoneFlipX);
                                    else if (orient == 3) img.RotateFlip(RotateFlipType.Rotate180FlipNone);
                                    else if (orient == 4) img.RotateFlip(RotateFlipType.Rotate180FlipX);
                                    else if (orient == 5) img.RotateFlip(RotateFlipType.Rotate90FlipX);
                                    else if (orient == 6) img.RotateFlip(RotateFlipType.Rotate90FlipNone);
                                    else if (orient == 7) img.RotateFlip(RotateFlipType.Rotate270FlipX);
                                    else if (orient == 8) img.RotateFlip(RotateFlipType.Rotate270FlipNone);
                                }
                                try { img.RemovePropertyItem(0x0112); } catch { }
                            }
                        }
                        catch { }
                        using (var bmp = new Bitmap(img.Width, img.Height, PixelFormat.Format24bppRgb))
                        {
                            bmp.SetResolution(img.HorizontalResolution > 0 ? img.HorizontalResolution : 96f,
                                              img.VerticalResolution > 0 ? img.VerticalResolution : 96f);
                            using (var g = Graphics.FromImage(bmp))
                            {
                                g.CompositingQuality = CompositingQuality.HighQuality;
                                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                                g.SmoothingMode = SmoothingMode.HighQuality;
                                g.DrawImage(img, 0, 0, img.Width, img.Height);
                            }
                            var enc = GetJpegEncoder();
                            if (enc != null)
                            {
                                using (var ep = new EncoderParameters(1))
                                {
                                    ep.Param[0] = new EncoderParameter(System.Drawing.Imaging.Encoder.Quality, 96L);
                                    bmp.Save(tmp, enc, ep);
                                }
                            }
                            else
                            {
                                bmp.Save(tmp, ImageFormat.Jpeg);
                            }
                        }
                    }
                    try
                    {
                        AtomicReplaceFile(tmp, target);
                        outPath = target;
                    }
                    catch
                    {
                        AtomicReplaceFile(tmp, altTarget);
                        outPath = altTarget;
                    }
                    return true;
                }
                finally
                {
                    if (File.Exists(tmp)) try { File.Delete(tmp); } catch { }
                }
            }
            catch
            {
                return false;
            }
        }

        private static bool IsGenSuperseded(string genFile, long expectedGen)
        {
            if (expectedGen <= 0 || string.IsNullOrEmpty(genFile)) return false;
            try
            {
                if (!File.Exists(genFile)) return false;
                string raw = File.ReadAllText(genFile, Encoding.UTF8).Trim();
                long cur;
                if (long.TryParse(raw, NumberStyles.Integer, CultureInfo.InvariantCulture, out cur))
                    return cur != expectedGen;
            }
            catch { }
            return false;
        }

        private static bool SleepInterruptible(int totalMs, string genFile, long expectedGen)
        {
            if (totalMs <= 0) return IsGenSuperseded(genFile, expectedGen);
            var sw = Stopwatch.StartNew();
            while (sw.ElapsedMilliseconds < totalMs)
            {
                if (IsGenSuperseded(genFile, expectedGen)) return true;
                int rem = totalMs - (int)sw.ElapsedMilliseconds;
                if (rem <= 0) break;
                Thread.Sleep(rem < 20 ? rem : 20);
            }
            return IsGenSuperseded(genFile, expectedGen);
        }

        private static void RunSetStatic(string rawPath, int settleOverrideMs, string weExeHint, string genFile, long expectedGen)
        {
            if (string.IsNullOrEmpty(rawPath))
            {
                WriteError("Missing wallpaper path");
                return;
            }
            if (IsGenSuperseded(genFile, expectedGen))
            {
                Console.WriteLine("{\"ok\":false,\"superseded\":true}");
                return;
            }
            string fullPath;
            try { fullPath = Path.GetFullPath(rawPath.Trim()); }
            catch { fullPath = rawPath.Trim(); }

            if (!File.Exists(fullPath))
            {
                WriteError("Wallpaper file not found");
                return;
            }
            long srcFileLen = 0;
            try
            {
                srcFileLen = new FileInfo(fullPath).Length;
                if (srcFileLen <= 0)
                {
                    WriteError("Wallpaper file is empty");
                    return;
                }
            }
            catch { }

            // Safety guard (<1ms): if Wallpaper Engine still has an active live window on the
            // desktop (e.g. opened externally or out of sync), stop it FIRST so the static
            // wallpaper is never hidden underneath WPELiveWallpaper!
            bool weStopped = false;
            if (IsWpeDesktopActive())
            {
                string exe = ResolveRunningWeExe(weExeHint);
                if (!string.IsNullOrEmpty(exe))
                {
                    for (int attempt = 1; attempt <= 8; attempt++)
                    {
                        bool muxOk;
                        Mutex mux = AcquireWeControlMutex(2500, out muxOk);
                        try
                        {
                            InvokeWeExe(exe, attempt == 4 ? "-control closeWallpaper" : "-control stop", 4000);
                        }
                        finally
                        {
                            ReleaseWeControlMutex(mux, muxOk);
                        }
                        Thread.Sleep(260);
                        if (!IsWpeDesktopActive())
                        {
                            weStopped = true;
                            break;
                        }
                    }
                }
            }

            string ext = Path.GetExtension(fullPath).ToLowerInvariant();
            string applyPath = fullPath;
            bool converted = false;
            bool needsConvert = false;

            if (ext == ".jpg" || ext == ".jpeg" || ext == ".jfif")
            {
                if (IsCmykJpeg(fullPath)) needsConvert = true;
            }
            else if (ext != ".png" && ext != ".bmp" && ext != ".dib")
            {
                needsConvert = true;
            }

            if (needsConvert)
            {
                string srgbPath;
                if (ConvertToSrgbJpeg(fullPath, out srgbPath))
                {
                    applyPath = srgbPath;
                    converted = true;
                }
                else if (ext != ".jpg" && ext != ".jpeg" && ext != ".jfif" && ext != ".png" && ext != ".bmp")
                {
                    Console.WriteLine("{\"ok\":false,\"fallback\":true,\"error\":\"Format requires shell decoder\"}");
                    return;
                }
            }

            string prevWallpaperReg = "";
            try
            {
                using (var rk = Registry.CurrentUser.OpenSubKey(@"Control Panel\Desktop"))
                {
                    if (rk != null) prevWallpaperReg = Convert.ToString(rk.GetValue("Wallpaper") ?? "");
                }
            }
            catch { }

            string tcPath = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData),
                "Microsoft", "Windows", "Themes", "TranscodedWallpaper");
            long tcPrevTicks = 0;
            long tcPrevLen = -1;
            try
            {
                if (File.Exists(tcPath))
                {
                    var fi = new FileInfo(tcPath);
                    tcPrevTicks = fi.LastWriteTimeUtc.Ticks;
                    tcPrevLen = fi.Length;
                }
            }
            catch { }

            if (IsGenSuperseded(genFile, expectedGen))
            {
                Console.WriteLine("{\"ok\":false,\"superseded\":true,\"weStopped\":" + (weStopped ? "true" : "false") + "}");
                return;
            }

            var sw = Stopwatch.StartNew();
            bool ok = SystemParametersInfoW(20, 0, applyPath, 0x01 | 0x02);
            sw.Stop();

            int animEnabled = 1;
            try { SystemParametersInfoW(0x1042, 0, out animEnabled, 0); } catch { }
            int transcodeWaitMs = 0;
            bool tcChanged = false;
            bool superseded = false;
            int settleMs = 0;
            if (ok)
            {
                // Explorer asynchronously decodes/transcodes huge wallpapers (e.g. 20MB 7K PNGs) into
                // TranscodedWallpaper AFTER SPI_SETDESKWALLPAPER returns; poll briefly (interruptible
                // immediately if a newer click supersedes this one!) so we neither flash nor stall.
                bool pathChanged = !string.Equals(prevWallpaperReg.Trim(), applyPath.Trim(), StringComparison.OrdinalIgnoreCase);
                if (settleOverrideMs < 0 && pathChanged)
                {
                    int tcCapMs = srcFileLen >= 8000000L ? 1800 : 900;
                    var tcSw = Stopwatch.StartNew();
                    while (tcSw.ElapsedMilliseconds < tcCapMs)
                    {
                        if (IsGenSuperseded(genFile, expectedGen))
                        {
                            superseded = true;
                            break;
                        }
                        try
                        {
                            if (File.Exists(tcPath))
                            {
                                var fi = new FileInfo(tcPath);
                                if (fi.LastWriteTimeUtc.Ticks != tcPrevTicks || fi.Length != tcPrevLen)
                                {
                                    tcChanged = true;
                                    break;
                                }
                            }
                        }
                        catch { }
                        Thread.Sleep(15);
                    }
                    tcSw.Stop();
                    transcodeWaitMs = (int)tcSw.ElapsedMilliseconds;
                }
                if (!superseded)
                {
                    // When TranscodedWallpaper changed, wait for Explorer's ~550-650ms desktop crossfade.
                    // If pathChanged && !tcChanged after polling, Explorer skipped rewriting it (never stack +720ms).
                    if (settleOverrideMs >= 0)
                        settleMs = settleOverrideMs;
                    else if (pathChanged && !tcChanged)
                        settleMs = 0;
                    else
                        settleMs = animEnabled != 0 ? 640 : 120;
                    superseded = SleepInterruptible(settleMs, genFile, expectedGen);
                }
                if (!superseded)
                {
                    try { DwmFlush(); DwmFlush(); } catch { }
                }
            }

            var sb = new StringBuilder(512);
            sb.Append("{\"ok\":").Append(ok ? "true" : "false");
            sb.Append(",\"superseded\":").Append(superseded ? "true" : "false");
            sb.Append(",\"tcChanged\":").Append(tcChanged ? "true" : "false");
            sb.Append(",\"path\":"); AppendJsonString(sb, fullPath);
            sb.Append(",\"appliedPath\":"); AppendJsonString(sb, applyPath);
            sb.Append(",\"converted\":").Append(converted ? "true" : "false");
            sb.Append(",\"weStopped\":").Append(weStopped ? "true" : "false");
            sb.Append(",\"animEnabled\":").Append(animEnabled != 0 ? "true" : "false");
            sb.Append(",\"spiMs\":").Append(sw.ElapsedMilliseconds);
            sb.Append(",\"transcodeWaitMs\":").Append(transcodeWaitMs);
            sb.Append(",\"settleMs\":").Append(settleMs);
            sb.Append(",\"desktopLayout\":"); AppendDesktopLayoutJson(sb);
            sb.Append("}");
            Console.WriteLine(sb.ToString());
        }

        private static void RunWatchOutside(string windowTitle)
        {
            try { SetProcessDpiAwarenessContext(new IntPtr(-4)); } catch { } // PER_MONITOR_AWARE_V2

            IntPtr hwnd = IntPtr.Zero;
            for (int w = 0; w < 40; w++)
            {
                hwnd = FindWindowW(null, windowTitle);
                if (hwnd != IntPtr.Zero && IsWindowVisible(hwnd)) break;
                Thread.Sleep(25);
            }
            if (hwnd == IntPtr.Zero)
            {
                Console.WriteLine("{\"ok\":true,\"outside\":false,\"reason\":\"not_found\"}");
                return;
            }

            // Wait for any initial mouse click that opened the window to settle
            Thread.Sleep(180);
            bool prevDown = IsAnyMouseDown();

            while (IsWindow(hwnd) && IsWindowVisible(hwnd))
            {
                bool nowDown = IsAnyMouseDown();
                if (nowDown && !prevDown)
                {
                    POINT pt;
                    RECT r;
                    if (GetCursorPos(out pt) && GetWindowRect(hwnd, out r))
                    {
                        bool inside = pt.X >= r.Left && pt.X <= r.Right && pt.Y >= r.Top && pt.Y <= r.Bottom;
                        if (!inside)
                        {
                            Console.WriteLine("{\"ok\":true,\"outside\":true}");
                            return;
                        }
                    }
                }
                prevDown = nowDown;
                Thread.Sleep(30);
            }

            Console.WriteLine("{\"ok\":true,\"outside\":false,\"reason\":\"closed\"}");
        }

        private static bool IsAnyMouseDown()
        {
            return (GetAsyncKeyState(0x01) & 0x8000) != 0
                || (GetAsyncKeyState(0x02) & 0x8000) != 0
                || (GetAsyncKeyState(0x04) & 0x8000) != 0;
        }

        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        private delegate int SteamAPI_InitFlat_Del(IntPtr pOutErrMsg);

        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        [return: MarshalAs(UnmanagedType.I1)]
        private delegate bool SteamAPI_Init_Del();

        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        private delegate void SteamAPI_Shutdown_Del();

        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        private delegate void SteamAPI_RunCallbacks_Del();

        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        private delegate IntPtr GetInterface_Del();

        // ISteamUtils
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        [return: MarshalAs(UnmanagedType.I1)]
        private delegate bool IsAPICallCompleted_Del(IntPtr self, ulong hCall, [MarshalAs(UnmanagedType.I1)] out bool pbFailed);

        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        [return: MarshalAs(UnmanagedType.I1)]
        private delegate bool GetAPICallResult_Del(IntPtr self, ulong hCall, IntPtr pCallback, int cubCallback, int iCallbackExpected, [MarshalAs(UnmanagedType.I1)] out bool pbFailed);

        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        private delegate int GetAPICallFailureReason_Del(IntPtr self, ulong hCall);

        // ISteamUGC
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        private delegate ulong CreateQueryAllUGCRequestPage_Del(IntPtr self, int eQueryType, int eMatchType, uint creatorAppId, uint consumerAppId, uint unPage);

        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        private delegate ulong CreateQueryUserUGCRequest_Del(IntPtr self, uint unAccountID, int eListType, int eMatchingUGCType, int eSortOrder, uint nCreatorAppID, uint nConsumerAppID, uint unPage);

        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        private delegate ulong CreateQueryUGCDetailsRequest_Del(IntPtr self, [In] ulong[] ids, uint count);

        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        [return: MarshalAs(UnmanagedType.I1)]
        private delegate bool SetReturnTotalOnly_Del(IntPtr self, ulong handle, [MarshalAs(UnmanagedType.I1)] bool bReturnTotalOnly);

        // ISteamFriends
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        private delegate IntPtr GetFriendPersonaName_Del(IntPtr self, ulong steamIDFriend);

        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        [return: MarshalAs(UnmanagedType.I1)]
        private delegate bool RequestUserInformation_Del(IntPtr self, ulong steamIDUser, [MarshalAs(UnmanagedType.I1)] bool bRequireNameOnly);

        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        private delegate ulong SendQueryUGCRequest_Del(IntPtr self, ulong handle);

        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        [return: MarshalAs(UnmanagedType.I1)]
        private delegate bool ReleaseQueryUGCRequest_Del(IntPtr self, ulong handle);

        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        [return: MarshalAs(UnmanagedType.I1)]
        private delegate bool GetQueryUGCResult_Del(IntPtr self, ulong handle, uint index, out SteamUGCDetails_t pDetails);

        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        [return: MarshalAs(UnmanagedType.I1)]
        private delegate bool GetQueryUGCPreviewURL_Del(IntPtr self, ulong handle, uint index, IntPtr pchURL, uint cchURLSize);

        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        [return: MarshalAs(UnmanagedType.I1)]
        private delegate bool GetQueryUGCStatistic_Del(IntPtr self, ulong handle, uint index, int eStatType, out ulong pStatValue);

        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        [return: MarshalAs(UnmanagedType.I1)]
        private delegate bool AddRequiredTag_Del(IntPtr self, ulong handle, IntPtr pTagName);

        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        [return: MarshalAs(UnmanagedType.I1)]
        private delegate bool AddRequiredTagGroup_Del(IntPtr self, ulong handle, IntPtr pTagGroups);

        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        [return: MarshalAs(UnmanagedType.I1)]
        private delegate bool AddExcludedTag_Del(IntPtr self, ulong handle, IntPtr pTagName);

        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        [return: MarshalAs(UnmanagedType.I1)]
        private delegate bool SetMatchAnyTag_Del(IntPtr self, ulong handle, [MarshalAs(UnmanagedType.I1)] bool bMatchAny);

        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        [return: MarshalAs(UnmanagedType.I1)]
        private delegate bool SetSearchText_Del(IntPtr self, ulong handle, IntPtr pSearchText);

        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        [return: MarshalAs(UnmanagedType.I1)]
        private delegate bool SetRankedByTrendDays_Del(IntPtr self, ulong handle, uint unDays);

        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        [return: MarshalAs(UnmanagedType.I1)]
        private delegate bool SetReturnLongDescription_Del(IntPtr self, ulong handle, [MarshalAs(UnmanagedType.I1)] bool bLong);

        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        [return: MarshalAs(UnmanagedType.I1)]
        private delegate bool SetAllowCachedResponse_Del(IntPtr self, ulong handle, uint unMaxAgeSeconds);

        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        private delegate ulong SubscribeItem_Del(IntPtr self, ulong publishedFileId);

        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        private delegate ulong UnsubscribeItem_Del(IntPtr self, ulong publishedFileId);

        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        [return: MarshalAs(UnmanagedType.I1)]
        private delegate bool DownloadItem_Del(IntPtr self, ulong publishedFileId, [MarshalAs(UnmanagedType.I1)] bool bHighPriority);

        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        private delegate uint GetItemState_Del(IntPtr self, ulong publishedFileId);

        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        [return: MarshalAs(UnmanagedType.I1)]
        private delegate bool GetItemInstallInfo_Del(IntPtr self, ulong publishedFileId, out ulong punSizeOnDisk, IntPtr pchFolder, uint cchFolderSize, out uint punTimeStamp);

        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        [return: MarshalAs(UnmanagedType.I1)]
        private delegate bool GetItemDownloadInfo_Del(IntPtr self, ulong publishedFileId, out ulong punBytesDownloaded, out ulong punBytesTotal);

        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        private delegate uint GetNumSubscribedItems_v20_Del(IntPtr self, [MarshalAs(UnmanagedType.I1)] bool bIncludeLocallyDisabled);

        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        private delegate uint GetNumSubscribedItems_v18_Del(IntPtr self);

        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        private delegate uint GetSubscribedItems_v20_Del(IntPtr self, [In, Out] ulong[] pvecPublishedFileID, uint cMaxEntries, [MarshalAs(UnmanagedType.I1)] bool bIncludeLocallyDisabled);

        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        private delegate uint GetSubscribedItems_v18_Del(IntPtr self, [In, Out] ulong[] pvecPublishedFileID, uint cMaxEntries);

        [StructLayout(LayoutKind.Sequential, Pack = 8)]
        private struct SteamParamStringArray_t
        {
            public IntPtr m_ppStrings;
            public int m_nNumStrings;
        }

        [StructLayout(LayoutKind.Sequential, Pack = 8)]
        private struct SteamUGCQueryCompleted_t
        {
            public ulong m_handle;
            public int m_eResult;
            public uint m_unNumResultsReturned;
            public uint m_unTotalMatchingResults;
            [MarshalAs(UnmanagedType.I1)]
            public bool m_bCachedData;
            [MarshalAs(UnmanagedType.ByValArray, SizeConst = 256)]
            public byte[] m_rgchNextCursor;
        }

        [StructLayout(LayoutKind.Sequential, Pack = 8)]
        private struct RemoteStorageSubscribeResult_t
        {
            public int m_eResult;
            public ulong m_nPublishedFileId;
        }

        [StructLayout(LayoutKind.Sequential, Pack = 8)]
        private struct SteamUGCDetails_t
        {
            public ulong m_nPublishedFileId;
            public int m_eResult;
            public int m_eFileType;
            public uint m_nCreatorAppID;
            public uint m_nConsumerAppID;
            [MarshalAs(UnmanagedType.ByValArray, SizeConst = 129)]
            public byte[] m_rgchTitle;
            [MarshalAs(UnmanagedType.ByValArray, SizeConst = 8000)]
            public byte[] m_rgchDescription;
            public ulong m_ulSteamIDOwner;
            public uint m_rtimeCreated;
            public uint m_rtimeUpdated;
            public uint m_rtimeAddedToUserList;
            public int m_eVisibility;
            [MarshalAs(UnmanagedType.I1)]
            public bool m_bBanned;
            [MarshalAs(UnmanagedType.I1)]
            public bool m_bAcceptedForUse;
            [MarshalAs(UnmanagedType.I1)]
            public bool m_bTagsTruncated;
            [MarshalAs(UnmanagedType.ByValArray, SizeConst = 1025)]
            public byte[] m_rgchTags;
            public ulong m_hFile;
            public ulong m_hPreviewFile;
            [MarshalAs(UnmanagedType.ByValArray, SizeConst = 260)]
            public byte[] m_pchFileName;
            public int m_nFileSize;
            public int m_nPreviewFileSize;
            [MarshalAs(UnmanagedType.ByValArray, SizeConst = 256)]
            public byte[] m_rgchURL;
            public uint m_unVotesUp;
            public uint m_unVotesDown;
            public float m_flScore;
            public uint m_unNumChildren;
            public ulong m_ulTotalFilesSize;
        }

        // Loaded function pointers
        private static IntPtr hDll = IntPtr.Zero;
        private static IntPtr pUGC = IntPtr.Zero;
        private static IntPtr pUtils = IntPtr.Zero;
        private static IntPtr pFriends = IntPtr.Zero;
        private static int ugcApiVersion = 20;

        private static SteamAPI_Shutdown_Del fnShutdown;
        private static SteamAPI_RunCallbacks_Del fnRunCallbacks;
        private static IsAPICallCompleted_Del fnIsAPICallCompleted;
        private static GetAPICallResult_Del fnGetAPICallResult;
        private static GetAPICallFailureReason_Del fnGetAPICallFailureReason;
        private static CreateQueryAllUGCRequestPage_Del fnCreateQueryAll;
        private static CreateQueryUserUGCRequest_Del fnCreateQueryUser;
        private static CreateQueryUGCDetailsRequest_Del fnCreateQueryDetails;
        private static SetReturnTotalOnly_Del fnSetReturnTotalOnly;
        private static GetFriendPersonaName_Del fnGetPersonaName;
        private static RequestUserInformation_Del fnRequestUserInfo;
        private static SendQueryUGCRequest_Del fnSendQuery;
        private static ReleaseQueryUGCRequest_Del fnReleaseQuery;
        private static GetQueryUGCResult_Del fnGetQueryResult;
        private static GetQueryUGCPreviewURL_Del fnGetPreviewUrl;
        private static GetQueryUGCStatistic_Del fnGetStat;
        private static AddRequiredTag_Del fnAddRequiredTag;
        private static AddRequiredTagGroup_Del fnAddRequiredTagGroup;
        private static AddExcludedTag_Del fnAddExcludedTag;
        private static SetMatchAnyTag_Del fnSetMatchAnyTag;
        private static SetSearchText_Del fnSetSearchText;
        private static SetRankedByTrendDays_Del fnSetTrendDays;
        private static SetReturnLongDescription_Del fnSetLongDesc;
        private static SetAllowCachedResponse_Del fnSetAllowCached;
        private static SubscribeItem_Del fnSubscribe;
        private static UnsubscribeItem_Del fnUnsubscribe;
        private static DownloadItem_Del fnDownloadItem;
        private static GetItemState_Del fnGetItemState;
        private static GetItemInstallInfo_Del fnGetInstallInfo;
        private static GetItemDownloadInfo_Del fnGetDownloadInfo;
        private static GetNumSubscribedItems_v20_Del fnGetNumSubV20;
        private static GetNumSubscribedItems_v18_Del fnGetNumSubV18;
        private static GetSubscribedItems_v20_Del fnGetSubItemsV20;
        private static GetSubscribedItems_v18_Del fnGetSubItemsV18;

        private static T LoadProc<T>(string name, bool required = true) where T : class
        {
            IntPtr p = GetProcAddress(hDll, name);
            if (p == IntPtr.Zero)
            {
                if (required) throw new Exception("Missing Steamworks export: " + name);
                return null;
            }
            return Marshal.GetDelegateForFunctionPointer(p, typeof(T)) as T;
        }

        private static IntPtr AllocUtf8(string s)
        {
            byte[] bytes = Encoding.UTF8.GetBytes(s ?? "");
            IntPtr ptr = Marshal.AllocHGlobal(bytes.Length + 1);
            Marshal.Copy(bytes, 0, ptr, bytes.Length);
            Marshal.WriteByte(ptr, bytes.Length, 0);
            return ptr;
        }

        private static string ReadUtf8(byte[] buf)
        {
            if (buf == null || buf.Length == 0) return "";
            int len = Array.IndexOf(buf, (byte)0);
            if (len < 0) len = buf.Length;
            return Encoding.UTF8.GetString(buf, 0, len);
        }

        private static string ReadUtf8Ptr(IntPtr ptr, int maxLen)
        {
            if (ptr == IntPtr.Zero || maxLen <= 0) return "";
            int len = 0;
            while (len < maxLen && Marshal.ReadByte(ptr, len) != 0)
                len++;
            if (len == 0) return "";
            byte[] buf = new byte[len];
            Marshal.Copy(ptr, buf, 0, len);
            return Encoding.UTF8.GetString(buf, 0, len);
        }

        private static bool InitSteam(string weDir, out string errMsg)
        {
            errMsg = "";
            string binDir = Path.Combine(weDir, "bin");
            string dllPath = Path.Combine(binDir, "steam_api64.dll");
            if (!File.Exists(dllPath))
            {
                dllPath = Path.Combine(weDir, "steam_api64.dll");
                binDir = weDir;
            }
            if (!File.Exists(dllPath))
            {
                errMsg = "steam_api64.dll not found in Wallpaper Engine directory.";
                return false;
            }

            Environment.SetEnvironmentVariable("SteamAppId", WE_APP_ID.ToString(CultureInfo.InvariantCulture));
            Environment.SetEnvironmentVariable("SteamGameId", WE_APP_ID.ToString(CultureInfo.InvariantCulture));
            SetDllDirectoryW(binDir);

            hDll = LoadLibraryW(dllPath);
            if (hDll == IntPtr.Zero)
            {
                errMsg = "Failed to load steam_api64.dll (Win32 error " + Marshal.GetLastWin32Error() + ").";
                return false;
            }

            var fnInitFlat = LoadProc<SteamAPI_InitFlat_Del>("SteamAPI_InitFlat", false);
            if (fnInitFlat != null)
            {
                IntPtr msgBuf = Marshal.AllocHGlobal(1024);
                try
                {
                    Marshal.WriteByte(msgBuf, 0, 0);
                    int res = fnInitFlat(msgBuf);
                    if (res != 0)
                    {
                        string detail = ReadUtf8Ptr(msgBuf, 1024).Trim();
                        errMsg = string.IsNullOrEmpty(detail)
                            ? "Steam client is not running or Wallpaper Engine (431960) is unavailable."
                            : detail;
                        return false;
                    }
                }
                finally
                {
                    Marshal.FreeHGlobal(msgBuf);
                }
            }
            else
            {
                var fnInit = LoadProc<SteamAPI_Init_Del>("SteamAPI_Init", true);
                if (!fnInit())
                {
                    errMsg = "Steam client is not running. Start Steam to browse Wallpaper Engine Workshop.";
                    return false;
                }
            }

            fnShutdown = LoadProc<SteamAPI_Shutdown_Del>("SteamAPI_Shutdown");
            fnRunCallbacks = LoadProc<SteamAPI_RunCallbacks_Del>("SteamAPI_RunCallbacks");

            // Resolve versioned SteamUGC getter (newest first)
            GetInterface_Del fnGetUgc = null;
            int[] ugcVersions = new[] { 20, 18, 17, 16, 15 };
            foreach (int v in ugcVersions)
            {
                fnGetUgc = LoadProc<GetInterface_Del>(string.Format("SteamAPI_SteamUGC_v{0:D3}", v), false);
                if (fnGetUgc != null)
                {
                    ugcApiVersion = v;
                    break;
                }
            }
            if (fnGetUgc == null)
            {
                errMsg = "Unsupported steam_api64.dll version (no SteamUGC getter found).";
                return false;
            }

            GetInterface_Del fnGetUtils = null;
            int[] utilsVersions = new[] { 10, 9, 8 };
            foreach (int v in utilsVersions)
            {
                fnGetUtils = LoadProc<GetInterface_Del>(string.Format("SteamAPI_SteamUtils_v{0:D3}", v), false);
                if (fnGetUtils != null) break;
            }
            if (fnGetUtils == null)
            {
                errMsg = "Unsupported steam_api64.dll version (no SteamUtils getter found).";
                return false;
            }

            pUGC = fnGetUgc();
            pUtils = fnGetUtils();
            if (pUGC == IntPtr.Zero || pUtils == IntPtr.Zero)
            {
                errMsg = "Steamworks interfaces failed to initialize.";
                return false;
            }

            GetInterface_Del fnGetFriends = null;
            int[] friendsVersions = new[] { 17, 16, 15 };
            foreach (int v in friendsVersions)
            {
                fnGetFriends = LoadProc<GetInterface_Del>(string.Format("SteamAPI_SteamFriends_v{0:D3}", v), false);
                if (fnGetFriends != null) break;
            }
            if (fnGetFriends != null)
            {
                pFriends = fnGetFriends();
                fnGetPersonaName = LoadProc<GetFriendPersonaName_Del>("SteamAPI_ISteamFriends_GetFriendPersonaName", false);
                fnRequestUserInfo = LoadProc<RequestUserInformation_Del>("SteamAPI_ISteamFriends_RequestUserInformation", false);
            }

            fnIsAPICallCompleted = LoadProc<IsAPICallCompleted_Del>("SteamAPI_ISteamUtils_IsAPICallCompleted");
            fnGetAPICallResult = LoadProc<GetAPICallResult_Del>("SteamAPI_ISteamUtils_GetAPICallResult");
            fnGetAPICallFailureReason = LoadProc<GetAPICallFailureReason_Del>("SteamAPI_ISteamUtils_GetAPICallFailureReason", false);

            fnCreateQueryAll = LoadProc<CreateQueryAllUGCRequestPage_Del>("SteamAPI_ISteamUGC_CreateQueryAllUGCRequestPage");
            fnCreateQueryUser = LoadProc<CreateQueryUserUGCRequest_Del>("SteamAPI_ISteamUGC_CreateQueryUserUGCRequest", false);
            fnCreateQueryDetails = LoadProc<CreateQueryUGCDetailsRequest_Del>("SteamAPI_ISteamUGC_CreateQueryUGCDetailsRequest");
            fnSetReturnTotalOnly = LoadProc<SetReturnTotalOnly_Del>("SteamAPI_ISteamUGC_SetReturnTotalOnly", false);
            fnSendQuery = LoadProc<SendQueryUGCRequest_Del>("SteamAPI_ISteamUGC_SendQueryUGCRequest");
            fnReleaseQuery = LoadProc<ReleaseQueryUGCRequest_Del>("SteamAPI_ISteamUGC_ReleaseQueryUGCRequest");
            fnGetQueryResult = LoadProc<GetQueryUGCResult_Del>("SteamAPI_ISteamUGC_GetQueryUGCResult");
            fnGetPreviewUrl = LoadProc<GetQueryUGCPreviewURL_Del>("SteamAPI_ISteamUGC_GetQueryUGCPreviewURL");
            fnGetStat = LoadProc<GetQueryUGCStatistic_Del>("SteamAPI_ISteamUGC_GetQueryUGCStatistic");
            fnAddRequiredTag = LoadProc<AddRequiredTag_Del>("SteamAPI_ISteamUGC_AddRequiredTag");
            fnAddRequiredTagGroup = LoadProc<AddRequiredTagGroup_Del>("SteamAPI_ISteamUGC_AddRequiredTagGroup", false);
            fnAddExcludedTag = LoadProc<AddExcludedTag_Del>("SteamAPI_ISteamUGC_AddExcludedTag");
            fnSetMatchAnyTag = LoadProc<SetMatchAnyTag_Del>("SteamAPI_ISteamUGC_SetMatchAnyTag");
            fnSetSearchText = LoadProc<SetSearchText_Del>("SteamAPI_ISteamUGC_SetSearchText");
            fnSetTrendDays = LoadProc<SetRankedByTrendDays_Del>("SteamAPI_ISteamUGC_SetRankedByTrendDays");
            fnSetLongDesc = LoadProc<SetReturnLongDescription_Del>("SteamAPI_ISteamUGC_SetReturnLongDescription", false);
            fnSetAllowCached = LoadProc<SetAllowCachedResponse_Del>("SteamAPI_ISteamUGC_SetAllowCachedResponse", false);
            fnSubscribe = LoadProc<SubscribeItem_Del>("SteamAPI_ISteamUGC_SubscribeItem");
            fnUnsubscribe = LoadProc<UnsubscribeItem_Del>("SteamAPI_ISteamUGC_UnsubscribeItem");
            fnDownloadItem = LoadProc<DownloadItem_Del>("SteamAPI_ISteamUGC_DownloadItem");
            fnGetItemState = LoadProc<GetItemState_Del>("SteamAPI_ISteamUGC_GetItemState");
            fnGetInstallInfo = LoadProc<GetItemInstallInfo_Del>("SteamAPI_ISteamUGC_GetItemInstallInfo");
            fnGetDownloadInfo = LoadProc<GetItemDownloadInfo_Del>("SteamAPI_ISteamUGC_GetItemDownloadInfo");

            if (ugcApiVersion >= 20)
            {
                fnGetNumSubV20 = LoadProc<GetNumSubscribedItems_v20_Del>("SteamAPI_ISteamUGC_GetNumSubscribedItems");
                fnGetSubItemsV20 = LoadProc<GetSubscribedItems_v20_Del>("SteamAPI_ISteamUGC_GetSubscribedItems");
            }
            else
            {
                fnGetNumSubV18 = LoadProc<GetNumSubscribedItems_v18_Del>("SteamAPI_ISteamUGC_GetNumSubscribedItems");
                fnGetSubItemsV18 = LoadProc<GetSubscribedItems_v18_Del>("SteamAPI_ISteamUGC_GetSubscribedItems");
            }

            return true;
        }

        private static bool WaitForApiCall<T>(ulong hCall, int expectedCallback, int timeoutMs, out T result, out string errMsg) where T : struct
        {
            result = default(T);
            errMsg = "";
            if (hCall == 0)
            {
                errMsg = "Steam API call returned invalid handle.";
                return false;
            }

            int elapsed = 0;
            bool failed = false;
            while (elapsed < timeoutMs)
            {
                fnRunCallbacks();
                if (fnIsAPICallCompleted(pUtils, hCall, out failed))
                    break;
                Thread.Sleep(25);
                elapsed += 25;
            }

            if (elapsed >= timeoutMs)
            {
                errMsg = "Steam Workshop request timed out.";
                return false;
            }
            if (failed)
            {
                int reason = fnGetAPICallFailureReason != null ? fnGetAPICallFailureReason(pUtils, hCall) : -1;
                errMsg = "Steam API call failed (reason " + reason + ").";
                return false;
            }

            int size = Marshal.SizeOf(typeof(T));
            IntPtr buf = Marshal.AllocHGlobal(size);
            try
            {
                bool resFailed = false;
                if (!fnGetAPICallResult(pUtils, hCall, buf, size, expectedCallback, out resFailed) || resFailed)
                {
                    errMsg = "Failed to read Steam API call result.";
                    return false;
                }
                result = (T)Marshal.PtrToStructure(buf, typeof(T));
                return true;
            }
            finally
            {
                Marshal.FreeHGlobal(buf);
            }
        }

        private static void AppendJsonString(StringBuilder sb, string s)
        {
            sb.Append('"');
            if (s != null)
            {
                foreach (char c in s)
                {
                    switch (c)
                    {
                        case '"': sb.Append("\\\""); break;
                        case '\\': sb.Append("\\\\"); break;
                        case '\b': sb.Append("\\b"); break;
                        case '\f': sb.Append("\\f"); break;
                        case '\n': sb.Append("\\n"); break;
                        case '\r': sb.Append("\\r"); break;
                        case '\t': sb.Append("\\t"); break;
                        default:
                            if (c < 0x20 || c > 0x7E)
                                sb.AppendFormat("\\u{0:x4}", (int)c);
                            else
                                sb.Append(c);
                            break;
                    }
                }
            }
            sb.Append('"');
        }

        private static string GetInstallFolder(ulong id, out ulong sizeOnDisk, out uint timestamp)
        {
            sizeOnDisk = 0;
            timestamp = 0;
            IntPtr buf = Marshal.AllocHGlobal(1024);
            try
            {
                if (fnGetInstallInfo(pUGC, id, out sizeOnDisk, buf, 1024, out timestamp))
                    return ReadUtf8Ptr(buf, 1024);
            }
            finally
            {
                Marshal.FreeHGlobal(buf);
            }
            return "";
        }

        private static void AppendItemStateFields(StringBuilder sb, ulong id)
        {
            uint st = fnGetItemState(pUGC, id);
            bool subscribed = (st & ITEM_SUBSCRIBED) != 0 && (st & ITEM_DISABLED_LOCALLY) == 0;
            bool installed = (st & ITEM_INSTALLED) != 0;
            bool needsUpdate = (st & ITEM_NEEDS_UPDATE) != 0;
            bool downloading = (st & ITEM_DOWNLOADING) != 0;
            bool pending = (st & ITEM_DOWNLOAD_PENDING) != 0;

            ulong dlBytes = 0, dlTotal = 0;
            fnGetDownloadInfo(pUGC, id, out dlBytes, out dlTotal);

            ulong sizeOnDisk = 0;
            uint ts = 0;
            string folder = installed ? GetInstallFolder(id, out sizeOnDisk, out ts) : "";

            double progress = 0.0;
            if (dlTotal > 0)
                progress = Math.Min(1.0, (double)dlBytes / (double)dlTotal);
            else if (installed && !needsUpdate && !downloading && !pending)
                progress = 1.0;

            sb.Append(",\"state\":").Append(st);
            sb.Append(",\"subscribed\":").Append(subscribed ? "true" : "false");
            sb.Append(",\"installed\":").Append(installed ? "true" : "false");
            sb.Append(",\"needsUpdate\":").Append(needsUpdate ? "true" : "false");
            sb.Append(",\"downloading\":").Append(downloading ? "true" : "false");
            sb.Append(",\"downloadPending\":").Append(pending ? "true" : "false");
            sb.Append(",\"bytesDownloaded\":").Append(dlBytes);
            sb.Append(",\"bytesTotal\":").Append(dlTotal);
            sb.Append(",\"progress\":").Append(progress.ToString("0.####", CultureInfo.InvariantCulture));
            sb.Append(",\"sizeOnDisk\":").Append(sizeOnDisk);
            sb.Append(",\"installFolder\":");
            AppendJsonString(sb, folder);
        }

        private static void ParseTagMeta(string[] tags, out string wpType, out string rating, out string resolution)
        {
            wpType = "scene";
            rating = "Everyone";
            resolution = "";
            foreach (string raw in tags)
            {
                string t = raw.Trim();
                string low = t.ToLowerInvariant();
                if (low == "scene" || low == "video" || low == "web" || low == "application")
                    wpType = low;
                else if (low == "everyone" || low == "questionable" || low == "mature")
                    rating = t;
                else if (low.Contains(" x ") || low.Contains("resolution") || low.StartsWith("dual ") || low.StartsWith("triple ") || low.StartsWith("portrait "))
                    resolution = t;
            }
        }

        private static string ReadPersonaName(ulong steamId)
        {
            if (steamId == 0 || pFriends == IntPtr.Zero || fnGetPersonaName == null)
                return "";
            try
            {
                IntPtr ptr = fnGetPersonaName(pFriends, steamId);
                if (ptr == IntPtr.Zero) return "";
                string name = ReadUtf8Ptr(ptr, 256).Trim();
                if (string.IsNullOrEmpty(name) || string.Equals(name, "[unknown]", StringComparison.OrdinalIgnoreCase))
                    return "";
                return name;
            }
            catch { return ""; }
        }

        private static Dictionary<ulong, string> ResolveAuthorNames(IEnumerable<ulong> steamIds, int maxWaitMs)
        {
            var result = new Dictionary<ulong, string>();
            if (pFriends == IntPtr.Zero || fnGetPersonaName == null)
                return result;

            var pending = new List<ulong>();
            var seen = new HashSet<ulong>();
            foreach (ulong sid in steamIds)
            {
                if (sid == 0 || !seen.Add(sid)) continue;
                string name = ReadPersonaName(sid);
                if (!string.IsNullOrEmpty(name))
                {
                    result[sid] = name;
                }
                else
                {
                    if (fnRequestUserInfo != null)
                        fnRequestUserInfo(pFriends, sid, true);
                    pending.Add(sid);
                }
            }

            if (pending.Count > 0 && maxWaitMs > 0)
            {
                int waited = 0;
                while (pending.Count > 0 && waited < maxWaitMs)
                {
                    fnRunCallbacks();
                    for (int i = pending.Count - 1; i >= 0; i--)
                    {
                        ulong sid = pending[i];
                        string name = ReadPersonaName(sid);
                        if (!string.IsNullOrEmpty(name))
                        {
                            result[sid] = name;
                            pending.RemoveAt(i);
                        }
                    }
                    if (pending.Count == 0) break;
                    Thread.Sleep(25);
                    waited += 25;
                }
            }
            return result;
        }

        private struct AuthorSortEntry
        {
            public ulong Id;
            public ulong Subs;
            public uint VotesUp;
            public uint Created;
            public string JsonPrefix;
        }

        private static string ComputeSimpleHash(string input)
        {
            ulong h = 14695981039346656037UL;
            byte[] bytes = Encoding.UTF8.GetBytes(input ?? "");
            for (int i = 0; i < bytes.Length; i++)
            {
                h ^= bytes[i];
                h *= 1099511628211UL;
            }
            return h.ToString("x16", CultureInfo.InvariantCulture);
        }

        private static string BuildItemJsonPrefix(ulong handle, uint i, SteamUGCDetails_t d, IntPtr urlBuf, string authorName, out ulong subs)
        {
            string title = ReadUtf8(d.m_rgchTitle).Trim();
            string desc = ReadUtf8(d.m_rgchDescription).Trim();
            if (desc.Length > 800) desc = desc.Substring(0, 800) + "...";

            string previewUrl = "";
            Marshal.WriteByte(urlBuf, 0, 0);
            if (fnGetPreviewUrl(pUGC, handle, i, urlBuf, 1024))
                previewUrl = ReadUtf8Ptr(urlBuf, 1024).Trim();

            string rawTags = ReadUtf8(d.m_rgchTags);
            string[] tags = string.IsNullOrEmpty(rawTags)
                ? new string[0]
                : rawTags.Split(new[] { ',' }, StringSplitOptions.RemoveEmptyEntries);
            string wpType, rating, resolution;
            ParseTagMeta(tags, out wpType, out rating, out resolution);

            subs = 0;
            ulong favs = 0;
            fnGetStat(pUGC, handle, i, STAT_NUM_SUBSCRIPTIONS, out subs);
            fnGetStat(pUGC, handle, i, STAT_NUM_FAVORITES, out favs);

            ulong fileSize = d.m_ulTotalFilesSize > 0
                ? d.m_ulTotalFilesSize
                : (d.m_nFileSize > 0 ? (ulong)d.m_nFileSize : 0UL);

            var sb = new StringBuilder(512);
            sb.Append("{\"id\":");
            AppendJsonString(sb, d.m_nPublishedFileId.ToString(CultureInfo.InvariantCulture));
            sb.Append(",\"title\":");
            AppendJsonString(sb, title);
            sb.Append(",\"description\":");
            AppendJsonString(sb, desc);
            sb.Append(",\"previewUrl\":");
            AppendJsonString(sb, previewUrl);
            sb.Append(",\"type\":");
            AppendJsonString(sb, wpType);
            sb.Append(",\"rating\":");
            AppendJsonString(sb, rating);
            sb.Append(",\"resolution\":");
            AppendJsonString(sb, resolution);
            sb.Append(",\"tags\":[");
            for (int t = 0; t < tags.Length; t++)
            {
                if (t > 0) sb.Append(",");
                AppendJsonString(sb, tags[t].Trim());
            }
            sb.Append("]");
            sb.Append(",\"fileSize\":").Append(fileSize);
            sb.Append(",\"votesUp\":").Append(d.m_unVotesUp);
            sb.Append(",\"votesDown\":").Append(d.m_unVotesDown);
            sb.Append(",\"score\":").Append(d.m_flScore.ToString("0.####", CultureInfo.InvariantCulture));
            sb.Append(",\"subscriptions\":").Append(subs);
            sb.Append(",\"favorites\":").Append(favs);
            sb.Append(",\"created\":").Append(d.m_rtimeCreated);
            sb.Append(",\"updated\":").Append(d.m_rtimeUpdated);
            sb.Append(",\"authorSteamId\":");
            AppendJsonString(sb, d.m_ulSteamIDOwner.ToString(CultureInfo.InvariantCulture));
            sb.Append(",\"authorName\":");
            AppendJsonString(sb, authorName ?? "");
            return sb.ToString();
        }

        private static void ApplyQueryTagFilters(ulong hQuery, bool matchAny, List<string> reqTags, List<string> reqGroups, List<string> exclTags)
        {
            if (matchAny)
                fnSetMatchAnyTag(pUGC, hQuery, true);

            foreach (string tag in reqTags)
            {
                if (string.IsNullOrWhiteSpace(tag)) continue;
                IntPtr pTag = AllocUtf8(tag.Trim());
                try { fnAddRequiredTag(pUGC, hQuery, pTag); }
                finally { Marshal.FreeHGlobal(pTag); }
            }

            foreach (string grp in reqGroups)
                AddTagGroup(hQuery, grp);

            foreach (string tag in exclTags)
            {
                if (string.IsNullOrWhiteSpace(tag)) continue;
                IntPtr pTag = AllocUtf8(tag.Trim());
                try { fnAddExcludedTag(pUGC, hQuery, pTag); }
                finally { Marshal.FreeHGlobal(pTag); }
            }
        }

        private static void RunAuthorMostSubscribedQuery(ulong authorSteamId, uint page, bool matchAny, List<string> reqTags, List<string> reqGroups, List<string> exclTags)
        {
            string keySrc = authorSteamId.ToString(CultureInfo.InvariantCulture)
                + "|" + (matchAny ? "1" : "0")
                + "|" + string.Join(",", reqTags)
                + "|" + string.Join(";", reqGroups)
                + "|" + string.Join(",", exclTags);
            string cachePath = Path.Combine(Path.GetTempPath(), "we-author-subs-" + ComputeSimpleHash(keySrc) + ".cache");

            string resolvedAuthorName = "";
            uint totalMatching = 0;
            var entries = new List<AuthorSortEntry>();
            bool loadedFromCache = false;

            try
            {
                if (File.Exists(cachePath) && (DateTime.UtcNow - File.GetLastWriteTimeUtc(cachePath)).TotalSeconds < 120)
                {
                    string[] lines = File.ReadAllLines(cachePath, Encoding.UTF8);
                    if (lines.Length >= 2 && uint.TryParse(lines[1], out totalMatching))
                    {
                        resolvedAuthorName = lines[0];
                        for (int idx = 2; idx < lines.Length; idx++)
                        {
                            int tab = lines[idx].IndexOf('\t');
                            if (tab <= 0) continue;
                            ulong id;
                            if (!ulong.TryParse(lines[idx].Substring(0, tab), out id)) continue;
                            entries.Add(new AuthorSortEntry { Id = id, JsonPrefix = lines[idx].Substring(tab + 1) });
                        }
                        loadedFromCache = true;
                    }
                }
            }
            catch { loadedFromCache = false; entries.Clear(); }

            if (!loadedFromCache)
            {
                uint accountId = (uint)(authorSteamId & 0xFFFFFFFFUL);
                if (pFriends != IntPtr.Zero && fnRequestUserInfo != null)
                    fnRequestUserInfo(pFriends, authorSteamId, true);

                var seenIds = new HashSet<ulong>();
                var sw = Stopwatch.StartNew();
                IntPtr urlBuf = Marshal.AllocHGlobal(1024);
                try
                {
                    const uint maxPages = 16;
                    for (uint scanPage = 1; scanPage <= maxPages; scanPage++)
                    {
                        if (scanPage > 1 && sw.ElapsedMilliseconds > 10000)
                            break;

                        ulong hQuery = fnCreateQueryUser(pUGC, accountId, 0, MATCH_ITEMS_READY, 5, WE_APP_ID, WE_APP_ID, scanPage);
                        if (hQuery == 0 || hQuery == ulong.MaxValue)
                        {
                            if (scanPage == 1)
                            {
                                WriteError("Failed to create Steam Workshop query.");
                                return;
                            }
                            break;
                        }

                        try
                        {
                            if (fnSetLongDesc != null) fnSetLongDesc(pUGC, hQuery, true);
                            if (fnSetAllowCached != null) fnSetAllowCached(pUGC, hQuery, 60);
                            ApplyQueryTagFilters(hQuery, matchAny, reqTags, reqGroups, exclTags);

                            ulong hCall = fnSendQuery(pUGC, hQuery);
                            SteamUGCQueryCompleted_t cb;
                            string callErr;
                            if (!WaitForApiCall(hCall, CB_UGC_QUERY_COMPLETED, 12000, out cb, out callErr))
                            {
                                if (scanPage == 1) { WriteError(callErr); return; }
                                break;
                            }
                            if (cb.m_eResult != 1)
                            {
                                if (scanPage == 1) { WriteError("Steam Workshop query returned error code " + cb.m_eResult + "."); return; }
                                break;
                            }

                            if (scanPage == 1)
                            {
                                totalMatching = cb.m_unTotalMatchingResults;
                                var aNames = ResolveAuthorNames(new[] { authorSteamId }, 250);
                                aNames.TryGetValue(authorSteamId, out resolvedAuthorName);
                            }

                            if (cb.m_unNumResultsReturned == 0)
                                break;

                            for (uint i = 0; i < cb.m_unNumResultsReturned; i++)
                            {
                                SteamUGCDetails_t d;
                                if (!fnGetQueryResult(pUGC, cb.m_handle, i, out d)) continue;
                                if (d.m_eResult != 1 || d.m_bBanned || d.m_nPublishedFileId == 0) continue;
                                if (!seenIds.Add(d.m_nPublishedFileId)) continue;
                                ulong subs;
                                string prefix = BuildItemJsonPrefix(cb.m_handle, i, d, urlBuf, resolvedAuthorName ?? "", out subs);
                                entries.Add(new AuthorSortEntry
                                {
                                    Id = d.m_nPublishedFileId,
                                    Subs = subs,
                                    VotesUp = d.m_unVotesUp,
                                    Created = d.m_rtimeCreated,
                                    JsonPrefix = prefix
                                });
                            }

                            if (scanPage * 50 >= cb.m_unTotalMatchingResults || cb.m_unNumResultsReturned < 50)
                                break;
                        }
                        finally
                        {
                            fnReleaseQuery(pUGC, hQuery);
                        }
                    }
                }
                finally
                {
                    Marshal.FreeHGlobal(urlBuf);
                }

                entries.Sort((a, b) =>
                {
                    int c = b.Subs.CompareTo(a.Subs);
                    if (c != 0) return c;
                    c = b.VotesUp.CompareTo(a.VotesUp);
                    if (c != 0) return c;
                    return b.Created.CompareTo(a.Created);
                });

                if (totalMatching < (uint)entries.Count)
                    totalMatching = (uint)entries.Count;

                // Persist short-lived cache atomically for instant page 2+ pagination
                try
                {
                    string safeName = (resolvedAuthorName ?? "").Replace("\r", " ").Replace("\n", " ");
                    var cacheLines = new List<string>(entries.Count + 2);
                    cacheLines.Add(safeName);
                    cacheLines.Add(totalMatching.ToString(CultureInfo.InvariantCulture));
                    for (int idx = 0; idx < entries.Count; idx++)
                        cacheLines.Add(entries[idx].Id.ToString(CultureInfo.InvariantCulture) + "\t" + entries[idx].JsonPrefix);
                    string tmpCache = UniqueTmpPath(cachePath);
                    try
                    {
                        File.WriteAllLines(tmpCache, cacheLines.ToArray(), new UTF8Encoding(false));
                        AtomicReplaceFile(tmpCache, cachePath);
                    }
                    finally
                    {
                        if (File.Exists(tmpCache)) try { File.Delete(tmpCache); } catch { }
                    }

                    // Prune stale cache files (>10 min old)
                    foreach (string f in Directory.EnumerateFiles(Path.GetTempPath(), "we-author-subs-*.cache"))
                    {
                        if (!string.Equals(f, cachePath, StringComparison.OrdinalIgnoreCase)
                            && (DateTime.UtcNow - File.GetLastWriteTimeUtc(f)).TotalMinutes > 10)
                        {
                            try { File.Delete(f); } catch { }
                        }
                    }
                }
                catch { }
            }

            int startIdx = (int)((page - 1) * 50);
            int endIdx = Math.Min(entries.Count, startIdx + 50);
            int sliceCount = startIdx < entries.Count ? (endIdx - startIdx) : 0;
            bool hasMore = endIdx < entries.Count;

            var sb = new StringBuilder(32768);
            sb.Append("{\"ok\":true,\"page\":").Append(page);
            sb.Append(",\"numReturned\":").Append(sliceCount);
            sb.Append(",\"totalMatching\":").Append(totalMatching);
            sb.Append(",\"hasMore\":").Append(hasMore ? "true" : "false");
            sb.Append(",\"authorSteamId\":");
            AppendJsonString(sb, authorSteamId.ToString(CultureInfo.InvariantCulture));
            sb.Append(",\"authorName\":");
            AppendJsonString(sb, resolvedAuthorName ?? "");
            sb.Append(",\"items\":[");
            for (int idx = startIdx; idx < endIdx; idx++)
            {
                if (idx > startIdx) sb.Append(",");
                sb.Append(entries[idx].JsonPrefix);
                AppendItemStateFields(sb, entries[idx].Id);
                sb.Append("}");
            }
            sb.Append("]}");
            Console.WriteLine(sb.ToString());
        }

        private static void AppendQueryResults(StringBuilder sb, ulong handle, uint count)
        {
            var validIndices = new List<uint>((int)count);
            var validDetails = new List<SteamUGCDetails_t>((int)count);
            var ownerIds = new List<ulong>((int)count);
            for (uint i = 0; i < count; i++)
            {
                SteamUGCDetails_t d;
                if (!fnGetQueryResult(pUGC, handle, i, out d)) continue;
                if (d.m_eResult != 1 || d.m_bBanned || d.m_nPublishedFileId == 0) continue;
                validIndices.Add(i);
                validDetails.Add(d);
                if (d.m_ulSteamIDOwner != 0) ownerIds.Add(d.m_ulSteamIDOwner);
            }

            var authorNames = ResolveAuthorNames(ownerIds, 250);

            IntPtr urlBuf = Marshal.AllocHGlobal(1024);
            try
            {
                sb.Append("[");
                for (int idx = 0; idx < validDetails.Count; idx++)
                {
                    uint i = validIndices[idx];
                    SteamUGCDetails_t d = validDetails[idx];

                    if (idx > 0) sb.Append(",");

                    string authorName;
                    if (!authorNames.TryGetValue(d.m_ulSteamIDOwner, out authorName))
                        authorName = "";

                    ulong subs;
                    sb.Append(BuildItemJsonPrefix(handle, i, d, urlBuf, authorName, out subs));
                    AppendItemStateFields(sb, d.m_nPublishedFileId);
                    sb.Append("}");
                }
                sb.Append("]");
            }
            finally
            {
                Marshal.FreeHGlobal(urlBuf);
            }
        }

        private static void AddTagGroup(ulong handle, string pipeSeparated)
        {
            if (fnAddRequiredTagGroup == null || string.IsNullOrEmpty(pipeSeparated)) return;
            string[] parts = pipeSeparated.Split(new[] { '|' }, StringSplitOptions.RemoveEmptyEntries);
            if (parts.Length == 0) return;
            if (parts.Length == 1)
            {
                IntPtr pOne = AllocUtf8(parts[0].Trim());
                try { fnAddRequiredTag(pUGC, handle, pOne); }
                finally { Marshal.FreeHGlobal(pOne); }
                return;
            }

            List<IntPtr> strPtrs = new List<IntPtr>();
            IntPtr arrPtr = IntPtr.Zero;
            IntPtr structPtr = IntPtr.Zero;
            try
            {
                foreach (string p in parts)
                {
                    string t = p.Trim();
                    if (!string.IsNullOrEmpty(t))
                        strPtrs.Add(AllocUtf8(t));
                }
                if (strPtrs.Count == 0) return;

                arrPtr = Marshal.AllocHGlobal(IntPtr.Size * strPtrs.Count);
                for (int i = 0; i < strPtrs.Count; i++)
                    Marshal.WriteIntPtr(arrPtr, i * IntPtr.Size, strPtrs[i]);

                SteamParamStringArray_t sa = new SteamParamStringArray_t
                {
                    m_ppStrings = arrPtr,
                    m_nNumStrings = strPtrs.Count
                };
                structPtr = Marshal.AllocHGlobal(Marshal.SizeOf(typeof(SteamParamStringArray_t)));
                Marshal.StructureToPtr(sa, structPtr, false);
                fnAddRequiredTagGroup(pUGC, handle, structPtr);
            }
            finally
            {
                if (structPtr != IntPtr.Zero) Marshal.FreeHGlobal(structPtr);
                if (arrPtr != IntPtr.Zero) Marshal.FreeHGlobal(arrPtr);
                foreach (IntPtr p in strPtrs) Marshal.FreeHGlobal(p);
            }
        }

        private static void WriteError(string msg, bool steamRunning = true)
        {
            var sb = new StringBuilder();
            sb.Append("{\"ok\":false,\"steamRunning\":");
            sb.Append(steamRunning ? "true" : "false");
            sb.Append(",\"error\":");
            AppendJsonString(sb, msg);
            sb.Append("}");
            Console.WriteLine(sb.ToString());
        }

        private static int Main(string[] args)
        {
            Console.OutputEncoding = new UTF8Encoding(false);

            string weDir = "";
            string weExe = "";
            int monitor = -1;
            string cmd = "";
            string sort = "trend";
            uint page = 1;
            uint trendDays = 7;
            string searchText = "";
            ulong authorSteamId = 0;
            ulong wsIdArg = 0;
            bool matchAny = false;
            bool kickDownload = false;
            int settleMsArg = -1;
            int screenCountArg = 1;
            bool mutedArg = false;
            bool pausedArg = false;
            bool rejectStaticArg = false;
            string previewArg = "";
            string oldFrameArg = "";
            string typeArg = "";
            int sameTargetArg = 0;
            string genFileArg = "";
            long genArg = 0;
            string snapDirArg = "";
            string snapOutArg = "";
            string stateFileArg = "";
            int parentPidArg = -1;
            int maxDimArg = 2560;
            string projectArg = "";
            int timeoutMsArg = 3500;
            List<string> reqTags = new List<string>();
            List<string> reqGroups = new List<string>();
            List<string> exclTags = new List<string>();
            List<string> positional = new List<string>();

            for (int i = 0; i < args.Length; i++)
            {
                string a = args[i];
                if (a == "--we-dir" && i + 1 < args.Length) weDir = args[++i];
                else if (a == "--we-exe" && i + 1 < args.Length) weExe = args[++i];
                else if (a == "--monitor" && i + 1 < args.Length) int.TryParse(args[++i], out monitor);
                else if (a == "--settle" && i + 1 < args.Length) int.TryParse(args[++i], out settleMsArg);
                else if (a == "--screen-count" && i + 1 < args.Length) int.TryParse(args[++i], out screenCountArg);
                else if (a == "--muted") mutedArg = true;
                else if (a == "--paused") pausedArg = true;
                else if (a == "--reject-static") rejectStaticArg = true;
                else if (a == "--preview" && i + 1 < args.Length) previewArg = args[++i];
                else if (a == "--old-frame" && i + 1 < args.Length) oldFrameArg = args[++i];
                else if (a == "--type" && i + 1 < args.Length) typeArg = args[++i];
                else if (a == "--same-target" && i + 1 < args.Length) int.TryParse(args[++i], out sameTargetArg);
                else if (a == "--gen-file" && i + 1 < args.Length) genFileArg = args[++i];
                else if (a == "--gen" && i + 1 < args.Length) long.TryParse(args[++i], NumberStyles.Integer, CultureInfo.InvariantCulture, out genArg);
                else if (a == "--snap-dir" && i + 1 < args.Length) snapDirArg = args[++i];
                else if (a == "--snap-out" && i + 1 < args.Length) snapOutArg = args[++i];
                else if (a == "--state-file" && i + 1 < args.Length) stateFileArg = args[++i];
                else if (a == "--parent-pid" && i + 1 < args.Length) int.TryParse(args[++i], NumberStyles.Integer, CultureInfo.InvariantCulture, out parentPidArg);
                else if (a == "--max-dim" && i + 1 < args.Length) int.TryParse(args[++i], NumberStyles.Integer, CultureInfo.InvariantCulture, out maxDimArg);
                else if (a == "--project" && i + 1 < args.Length) projectArg = args[++i];
                else if (a == "--timeout" && i + 1 < args.Length) int.TryParse(args[++i], NumberStyles.Integer, CultureInfo.InvariantCulture, out timeoutMsArg);
                else if (a == "--sort" && i + 1 < args.Length) sort = args[++i].ToLowerInvariant();
                else if (a == "--page" && i + 1 < args.Length) uint.TryParse(args[++i], out page);
                else if (a == "--trend-days" && i + 1 < args.Length) uint.TryParse(args[++i], out trendDays);
                else if (a == "--q" && i + 1 < args.Length) searchText = args[++i];
                else if (a == "--author" && i + 1 < args.Length) ulong.TryParse(args[++i].Trim(), out authorSteamId);
                else if (a == "--ws-id" && i + 1 < args.Length) ulong.TryParse(args[++i].Trim(), out wsIdArg);
                else if (a == "--req-tag" && i + 1 < args.Length) reqTags.Add(args[++i]);
                else if (a == "--req-group" && i + 1 < args.Length) reqGroups.Add(args[++i]);
                else if (a == "--excl-tag" && i + 1 < args.Length) exclTags.Add(args[++i]);
                else if (a == "--match-any") matchAny = true;
                else if (a == "--kick") kickDownload = true;
                else if (string.IsNullOrEmpty(cmd)) cmd = a.ToLowerInvariant();
                else positional.Add(a);
            }

            if (string.IsNullOrEmpty(weDir))
                weDir = @"C:\Program Files (x86)\Steam\steamapps\common\wallpaper_engine";
            if (string.IsNullOrEmpty(weExe))
            {
                string x64 = Path.Combine(weDir, "wallpaper64.exe");
                weExe = File.Exists(x64) ? x64 : Path.Combine(weDir, "wallpaper32.exe");
            }
            if (string.IsNullOrEmpty(cmd))
                cmd = "query";
            if (page < 1) page = 1;

            // Fast non-Steam utility commands (zero SteamAPI overhead, ~30ms startup)
            if (cmd == "watch-outside")
            {
                string title = positional.Count > 0 ? positional[0] : "MatterWallpapersManager";
                RunWatchOutside(title);
                return 0;
            }
            if (cmd == "probe-active")
            {
                RunProbeActive();
                return 0;
            }
            if (cmd == "exit-we")
            {
                RunExitWe(timeoutMsArg);
                return 0;
            }
            if (cmd == "desktop-layout")
            {
                RunDesktopLayout();
                return 0;
            }
            if (cmd == "is-fullscreen")
            {
                int rx = 0, ry = 0, rw = 0, rh = 0;
                for (int i = 1; i < args.Length - 1; i++)
                {
                    if (args[i] == "--x") int.TryParse(args[i + 1], out rx);
                    else if (args[i] == "--y") int.TryParse(args[i + 1], out ry);
                    else if (args[i] == "--w") int.TryParse(args[i + 1], out rw);
                    else if (args[i] == "--h") int.TryParse(args[i + 1], out rh);
                }
                RunIsFullscreen(rx, ry, rw, rh);
                return 0;
            }
            if (cmd == "wait-we-settle")
            {
                int fadeMs = 0, wasAct = 0, extraMs = 0;
                long beforeH = 0;
                for (int i = 1; i < args.Length - 1; i++)
                {
                    if (args[i] == "--fade-ms") int.TryParse(args[i + 1], out fadeMs);
                    else if (args[i] == "--was-active") int.TryParse(args[i + 1], out wasAct);
                    else if (args[i] == "--before-hwnd") long.TryParse(args[i + 1], out beforeH);
                    else if (args[i] == "--extra-ms") int.TryParse(args[i + 1], out extraMs);
                }
                RunWaitWeSettle(fadeMs, wasAct != 0, beforeH, extraMs, oldFrameArg, typeArg, sameTargetArg != 0, genFileArg, genArg);
                return 0;
            }
            if (cmd == "scan-mtimes")
            {
                RunScanMtimes(positional.Count > 0 ? positional[0] : "");
                return 0;
            }
            if (cmd == "apply-props")
            {
                RunApplyProps(weExe, weDir, positional.Count > 0 ? positional[0] : "", monitor, projectArg);
                return 0;
            }
            if (cmd == "control")
            {
                RunWeControl(weExe, positional.Count > 0 ? positional[0] : "", monitor);
                return 0;
            }
            if (cmd == "live-host-start")
            {
                RunLiveHostStart(weExe, stateFileArg, parentPidArg);
                return 0;
            }
            if (cmd == "live-host")
            {
                var srv = new LiveHostServer(weExe, stateFileArg, parentPidArg >= 0 ? parentPidArg : 0);
                srv.Run();
                return 0;
            }
            if (cmd == "capture-desktop-we")
            {
                RunCaptureDesktopWe(positional.Count > 0 ? positional[0] : "", maxDimArg, rejectStaticArg, oldFrameArg);
                return 0;
            }
            if (cmd == "snap-we")
            {
                RunSnapWe(weExe, snapDirArg, positional.Count > 0 ? positional[0] : "");
                return 0;
            }
            if (cmd == "apply-we")
            {
                RunApplyWe(weExe, weDir, positional.Count > 0 ? positional[0] : "", monitor, Math.Max(1, screenCountArg), mutedArg, pausedArg, previewArg, genFileArg, genArg, snapDirArg, snapOutArg, oldFrameArg);
                return 0;
            }
            if (cmd == "set-static")
            {
                RunSetStatic(positional.Count > 0 ? positional[0] : "", settleMsArg, weExe, genFileArg, genArg);
                return 0;
            }

            string initErr;
            if (!InitSteam(weDir, out initErr))
            {
                WriteError(initErr, false);
                return 0;
            }

            try
            {
                if (cmd == "query")
                {
                    bool byAuthor = authorSteamId > 0 && fnCreateQueryUser != null;
                    int qType = Q_RANKED_BY_TREND;
                    ulong hQuery = 0;

                    if (byAuthor && (sort == "subscribed" || sort == "subs"))
                    {
                        RunAuthorMostSubscribedQuery(authorSteamId, page, matchAny, reqTags, reqGroups, exclTags);
                        return 0;
                    }

                    if (byAuthor)
                    {
                        // EUserUGCList_Published = 0; EUserUGCListSortOrder: 0=CreationDesc, 2=TitleAsc, 3=LastUpdatedDesc, 5=VoteScoreDesc
                        int uSort = 5;
                        if (sort == "recent" || sort == "latest" || sort == "newest") uSort = 0;
                        else if (sort == "updated") uSort = 3;
                        else if (sort == "title") uSort = 2;
                        uint accountId = (uint)(authorSteamId & 0xFFFFFFFFUL);
                        if (pFriends != IntPtr.Zero && fnRequestUserInfo != null)
                            fnRequestUserInfo(pFriends, authorSteamId, true);
                        hQuery = fnCreateQueryUser(pUGC, accountId, 0, MATCH_ITEMS_READY, uSort, WE_APP_ID, WE_APP_ID, page);
                    }
                    else
                    {
                        if (sort == "popular" || sort == "vote" || sort == "toprated") qType = Q_RANKED_BY_VOTE;
                        else if (sort == "subscribed" || sort == "subs") qType = Q_RANKED_BY_SUBSCRIPTIONS;
                        else if (sort == "recent" || sort == "latest" || sort == "newest") qType = Q_RANKED_BY_PUB_DATE;
                        else if (sort == "updated") qType = Q_RANKED_BY_UPDATED_DATE;
                        else if (sort == "votes" || sort == "votesup") qType = Q_RANKED_BY_VOTES_UP;
                        else if (sort == "search" || sort == "relevance") qType = Q_RANKED_BY_TEXT_SEARCH;
                        else qType = Q_RANKED_BY_TREND;

                        // If user typed search text on default "trend" or "relevance", use text search ranking
                        if (!string.IsNullOrWhiteSpace(searchText) && (sort == "trend" || sort == "relevance" || sort == "search"))
                            qType = Q_RANKED_BY_TEXT_SEARCH;

                        hQuery = fnCreateQueryAll(pUGC, qType, MATCH_ITEMS_READY, WE_APP_ID, WE_APP_ID, page);
                    }

                    if (hQuery == 0 || hQuery == ulong.MaxValue)
                    {
                        WriteError("Failed to create Steam Workshop query.");
                        return 0;
                    }

                    try
                    {
                        if (!byAuthor && qType == Q_RANKED_BY_TREND && trendDays > 0)
                            fnSetTrendDays(pUGC, hQuery, trendDays);

                        if (fnSetLongDesc != null)
                            fnSetLongDesc(pUGC, hQuery, true);

                        if (fnSetAllowCached != null)
                            fnSetAllowCached(pUGC, hQuery, 30);

                        if (!byAuthor && !string.IsNullOrWhiteSpace(searchText))
                        {
                            IntPtr pSearch = AllocUtf8(searchText.Trim());
                            try { fnSetSearchText(pUGC, hQuery, pSearch); }
                            finally { Marshal.FreeHGlobal(pSearch); }
                        }

                        ApplyQueryTagFilters(hQuery, matchAny, reqTags, reqGroups, exclTags);

                        ulong hCall = fnSendQuery(pUGC, hQuery);
                        SteamUGCQueryCompleted_t cb;
                        string callErr;
                        if (!WaitForApiCall(hCall, CB_UGC_QUERY_COMPLETED, 15000, out cb, out callErr))
                        {
                            WriteError(callErr);
                            return 0;
                        }
                        if (cb.m_eResult != 1)
                        {
                            WriteError("Steam Workshop query returned error code " + cb.m_eResult + ".");
                            return 0;
                        }

                        string resolvedAuthorName = "";
                        if (byAuthor)
                        {
                            var aNames = ResolveAuthorNames(new[] { authorSteamId }, 300);
                            aNames.TryGetValue(authorSteamId, out resolvedAuthorName);
                        }

                        var sb = new StringBuilder(32768);
                        sb.Append("{\"ok\":true,\"page\":").Append(page);
                        sb.Append(",\"numReturned\":").Append(cb.m_unNumResultsReturned);
                        sb.Append(",\"totalMatching\":").Append(cb.m_unTotalMatchingResults);
                        bool hasMore = cb.m_unNumResultsReturned > 0 && (page * 50 < cb.m_unTotalMatchingResults);
                        sb.Append(",\"hasMore\":").Append(hasMore ? "true" : "false");
                        if (byAuthor)
                        {
                            sb.Append(",\"authorSteamId\":");
                            AppendJsonString(sb, authorSteamId.ToString(CultureInfo.InvariantCulture));
                            sb.Append(",\"authorName\":");
                            AppendJsonString(sb, resolvedAuthorName ?? "");
                        }
                        sb.Append(",\"items\":");
                        AppendQueryResults(sb, cb.m_handle, cb.m_unNumResultsReturned);
                        sb.Append("}");
                        Console.WriteLine(sb.ToString());
                    }
                    finally
                    {
                        fnReleaseQuery(pUGC, hQuery);
                    }
                }
                else if (cmd == "author-info")
                {
                    if (wsIdArg == 0 && positional.Count > 0)
                    {
                        List<ulong> pids = ParseIds(positional);
                        if (pids.Count > 0) wsIdArg = pids[0];
                    }

                    // Step 1: If only Workshop item ID was given (e.g. Installed WE wallpaper), resolve its authorSteamId first
                    if (authorSteamId == 0 && wsIdArg > 0)
                    {
                        ulong hDet = fnCreateQueryDetails(pUGC, new[] { wsIdArg }, 1);
                        if (hDet != 0 && hDet != ulong.MaxValue)
                        {
                            try
                            {
                                if (fnSetAllowCached != null) fnSetAllowCached(pUGC, hDet, 120);
                                ulong hCall = fnSendQuery(pUGC, hDet);
                                SteamUGCQueryCompleted_t cb;
                                string callErr;
                                if (WaitForApiCall(hCall, CB_UGC_QUERY_COMPLETED, 10000, out cb, out callErr) && cb.m_eResult == 1 && cb.m_unNumResultsReturned > 0)
                                {
                                    SteamUGCDetails_t det;
                                    if (fnGetQueryResult(pUGC, cb.m_handle, 0, out det) && det.m_eResult == 1)
                                        authorSteamId = det.m_ulSteamIDOwner;
                                }
                            }
                            finally
                            {
                                fnReleaseQuery(pUGC, hDet);
                            }
                        }
                    }

                    if (authorSteamId == 0)
                    {
                        WriteError("Could not resolve author Steam ID.");
                        return 0;
                    }

                    // Kick off persona name fetch in parallel with the total-only UserUGC count query
                    if (pFriends != IntPtr.Zero && fnRequestUserInfo != null)
                        fnRequestUserInfo(pFriends, authorSteamId, true);

                    uint authorCount = 0;
                    if (fnCreateQueryUser != null)
                    {
                        uint accountId = (uint)(authorSteamId & 0xFFFFFFFFUL);
                        ulong hCnt = fnCreateQueryUser(pUGC, accountId, 0, MATCH_ITEMS_READY, 5, WE_APP_ID, WE_APP_ID, 1);
                        if (hCnt != 0 && hCnt != ulong.MaxValue)
                        {
                            try
                            {
                                if (fnSetReturnTotalOnly != null) fnSetReturnTotalOnly(pUGC, hCnt, true);
                                if (fnSetAllowCached != null) fnSetAllowCached(pUGC, hCnt, 120);
                                ulong hCall = fnSendQuery(pUGC, hCnt);
                                SteamUGCQueryCompleted_t cb;
                                string callErr;
                                if (WaitForApiCall(hCall, CB_UGC_QUERY_COMPLETED, 10000, out cb, out callErr) && cb.m_eResult == 1)
                                    authorCount = cb.m_unTotalMatchingResults;
                            }
                            finally
                            {
                                fnReleaseQuery(pUGC, hCnt);
                            }
                        }
                    }

                    var names = ResolveAuthorNames(new[] { authorSteamId }, 400);
                    string authorName = "";
                    names.TryGetValue(authorSteamId, out authorName);

                    var sb = new StringBuilder(256);
                    sb.Append("{\"ok\":true,\"wsId\":");
                    AppendJsonString(sb, wsIdArg > 0 ? wsIdArg.ToString(CultureInfo.InvariantCulture) : "");
                    sb.Append(",\"authorSteamId\":");
                    AppendJsonString(sb, authorSteamId.ToString(CultureInfo.InvariantCulture));
                    sb.Append(",\"authorName\":");
                    AppendJsonString(sb, authorName ?? "");
                    sb.Append(",\"authorCount\":").Append(authorCount);
                    sb.Append("}");
                    Console.WriteLine(sb.ToString());
                }
                else if (cmd == "details")
                {
                    List<ulong> ids = ParseIds(positional);
                    if (ids.Count == 0)
                    {
                        WriteError("No Workshop item IDs provided.");
                        return 0;
                    }
                    ulong hQuery = fnCreateQueryDetails(pUGC, ids.ToArray(), (uint)ids.Count);
                    if (hQuery == 0 || hQuery == ulong.MaxValue)
                    {
                        WriteError("Failed to create Workshop details query.");
                        return 0;
                    }
                    try
                    {
                        if (fnSetLongDesc != null) fnSetLongDesc(pUGC, hQuery, true);
                        ulong hCall = fnSendQuery(pUGC, hQuery);
                        SteamUGCQueryCompleted_t cb;
                        string callErr;
                        if (!WaitForApiCall(hCall, CB_UGC_QUERY_COMPLETED, 12000, out cb, out callErr))
                        {
                            WriteError(callErr);
                            return 0;
                        }
                        if (cb.m_eResult != 1)
                        {
                            WriteError("Steam Workshop details query returned error code " + cb.m_eResult + ".");
                            return 0;
                        }
                        var sb = new StringBuilder(8192);
                        sb.Append("{\"ok\":true,\"items\":");
                        AppendQueryResults(sb, cb.m_handle, cb.m_unNumResultsReturned);
                        sb.Append("}");
                        Console.WriteLine(sb.ToString());
                    }
                    finally
                    {
                        fnReleaseQuery(pUGC, hQuery);
                    }
                }
                else if (cmd == "subscribe")
                {
                    List<ulong> ids = ParseIds(positional);
                    if (ids.Count == 0) { WriteError("No Workshop ID provided."); return 0; }
                    ulong id = ids[0];

                    fnRunCallbacks();
                    uint curSt = fnGetItemState(pUGC, id);
                    bool alreadySub = (curSt & ITEM_SUBSCRIBED) != 0 && (curSt & ITEM_DISABLED_LOCALLY) == 0;
                    if (!alreadySub)
                    {
                        ulong hCall = fnSubscribe(pUGC, id);
                        RemoteStorageSubscribeResult_t cb;
                        string callErr;
                        if (!WaitForApiCall(hCall, CB_SUBSCRIBE_RESULT, 15000, out cb, out callErr))
                        {
                            WriteError(callErr);
                            return 0;
                        }
                        if (cb.m_eResult != 1 && cb.m_eResult != 29) // 29 = k_EResultDuplicateRequest
                        {
                            WriteError("Subscribe failed (Steam EResult " + cb.m_eResult + ").");
                            return 0;
                        }
                    }

                    // Trigger high-priority download immediately and pump callbacks so Steam latches it before shutdown
                    fnDownloadItem(pUGC, id, true);
                    for (int i = 0; i < 12; i++)
                    {
                        fnRunCallbacks();
                        Thread.Sleep(50);
                    }

                    var sb = new StringBuilder();
                    sb.Append("{\"ok\":true,\"action\":\"subscribe\",\"id\":");
                    AppendJsonString(sb, id.ToString(CultureInfo.InvariantCulture));
                    AppendItemStateFields(sb, id);
                    sb.Append("}");
                    Console.WriteLine(sb.ToString());
                }
                else if (cmd == "unsubscribe")
                {
                    List<ulong> ids = ParseIds(positional);
                    if (ids.Count == 0) { WriteError("No Workshop ID provided."); return 0; }
                    ulong id = ids[0];

                    ulong hCall = fnUnsubscribe(pUGC, id);
                    RemoteStorageSubscribeResult_t cb;
                    string callErr;
                    if (!WaitForApiCall(hCall, CB_UNSUBSCRIBE_RESULT, 15000, out cb, out callErr))
                    {
                        WriteError(callErr);
                        return 0;
                    }
                    if (cb.m_eResult != 1)
                    {
                        WriteError("Unsubscribe failed (Steam EResult " + cb.m_eResult + ").");
                        return 0;
                    }

                    for (int i = 0; i < 4; i++)
                    {
                        fnRunCallbacks();
                        Thread.Sleep(40);
                    }

                    var sb = new StringBuilder();
                    sb.Append("{\"ok\":true,\"action\":\"unsubscribe\",\"id\":");
                    AppendJsonString(sb, id.ToString(CultureInfo.InvariantCulture));
                    AppendItemStateFields(sb, id);
                    sb.Append("}");
                    Console.WriteLine(sb.ToString());
                }
                else if (cmd == "status")
                {
                    List<ulong> ids = ParseIds(positional);
                    fnRunCallbacks();
                    var sb = new StringBuilder();
                    sb.Append("{\"ok\":true,\"items\":[");
                    for (int i = 0; i < ids.Count; i++)
                    {
                        if (i > 0) sb.Append(",");
                        ulong id = ids[i];
                        if (kickDownload)
                        {
                            uint st = fnGetItemState(pUGC, id);
                            if ((st & ITEM_SUBSCRIBED) != 0 && ((st & ITEM_INSTALLED) == 0 || (st & ITEM_NEEDS_UPDATE) != 0) && (st & ITEM_DOWNLOADING) == 0 && (st & ITEM_DOWNLOAD_PENDING) == 0)
                            {
                                fnDownloadItem(pUGC, id, true);
                                for (int k = 0; k < 4; k++)
                                {
                                    fnRunCallbacks();
                                    Thread.Sleep(35);
                                }
                            }
                        }
                        sb.Append("{\"id\":");
                        AppendJsonString(sb, id.ToString(CultureInfo.InvariantCulture));
                        AppendItemStateFields(sb, id);
                        sb.Append("}");
                    }
                    sb.Append("]}");
                    Console.WriteLine(sb.ToString());
                }
                else if (cmd == "subscribed")
                {
                    uint count = (ugcApiVersion >= 20) ? fnGetNumSubV20(pUGC, false) : fnGetNumSubV18(pUGC);
                    ulong[] ids = new ulong[count];
                    uint got = 0;
                    if (count > 0)
                        got = (ugcApiVersion >= 20) ? fnGetSubItemsV20(pUGC, ids, count, false) : fnGetSubItemsV18(pUGC, ids, count);

                    var sb = new StringBuilder();
                    sb.Append("{\"ok\":true,\"count\":").Append(got).Append(",\"items\":[");
                    for (uint i = 0; i < got; i++)
                    {
                        if (i > 0) sb.Append(",");
                        sb.Append("{\"id\":");
                        AppendJsonString(sb, ids[i].ToString(CultureInfo.InvariantCulture));
                        AppendItemStateFields(sb, ids[i]);
                        sb.Append("}");
                    }
                    sb.Append("]}");
                    Console.WriteLine(sb.ToString());
                }
                else
                {
                    WriteError("Unknown command: " + cmd);
                }
            }
            catch (Exception ex)
            {
                WriteError(ex.Message);
            }
            finally
            {
                try { if (fnShutdown != null) fnShutdown(); } catch { }
            }
            return 0;
        }

        private static List<ulong> ParseIds(List<string> rawArgs)
        {
            List<ulong> ids = new List<ulong>();
            foreach (string arg in rawArgs)
            {
                if (string.IsNullOrEmpty(arg)) continue;
                foreach (string part in arg.Split(new[] { ',', ';', ' ' }, StringSplitOptions.RemoveEmptyEntries))
                {
                    ulong val;
                    if (ulong.TryParse(part.Trim(), out val) && val > 0)
                        ids.Add(val);
                }
            }
            return ids;
        }
    }
}
