// Native x64 C# bridge for Pawchive (pawchive.pw) and Danbooru (danbooru.donmai.us).
// Compiled on demand via built-in .NET Framework 4.x csc.exe (zero external deps).
// Stores sessions, credentials, and caches strictly under %LOCALAPPDATA%\YASB\data\MediaBrowser\.

using System;
using System.Collections;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Globalization;
using System.IO;
using System.IO.Compression;
using System.Net;
using System.Net.Security;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Security.Authentication;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Web.Script.Serialization;
using System.Windows.Forms;

namespace MediaBridge
{
    internal static class Program
    {
        private const string PAW_BASE = "https://pawchive.pw";
        private const string PAW_IMG = "https://img.pawchive.pw";
        private const string DEFAULT_DB_BASE = "https://danbooru.donmai.us";
        private const string UA = "MatterMediaBrowser/1.0";

        private static readonly JavaScriptSerializer Json = CreateSerializer();

        private static JavaScriptSerializer CreateSerializer()
        {
            var s = new JavaScriptSerializer();
            s.MaxJsonLength = int.MaxValue;
            s.RecursionLimit = 64;
            return s;
        }

        private static string DataDir
        {
            get
            {
                string dir = Path.Combine(
                    Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                    "YASB", "data", "MediaBrowser");
                if (!Directory.Exists(dir))
                    Directory.CreateDirectory(dir);
                return dir;
            }
        }

        private static string PawSessionFile { get { return Path.Combine(DataDir, "pawchive_session.json"); } }
        private static string PawCreatorsCacheFile { get { return Path.Combine(DataDir, "pawchive_creators.json"); } }
        private static string PawCreatorsTsvFile { get { return Path.Combine(DataDir, "pawchive_creators.tsv"); } }
        private static string PawTagsCacheFile { get { return Path.Combine(DataDir, "pawchive_tags.json"); } }
        private static string DbAuthFile { get { return Path.Combine(DataDir, "danbooru_auth.json"); } }
        private static string DohCacheFile { get { return Path.Combine(DataDir, "doh_cache.json"); } }
        private static string RelayStateFile { get { return Path.Combine(DataDir, "relay.json"); } }

        private static string UniqueTmpPath(string targetPath)
        {
            return targetPath + "." + Process.GetCurrentProcess().Id + "." + Thread.CurrentThread.ManagedThreadId + ".tmp";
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

        private static void AtomicWriteAllText(string targetPath, string content, Encoding enc)
        {
            string tmp = UniqueTmpPath(targetPath);
            try
            {
                File.WriteAllText(tmp, content, enc);
                AtomicReplaceFile(tmp, targetPath);
            }
            finally
            {
                if (File.Exists(tmp)) try { File.Delete(tmp); } catch { }
            }
        }

        private static void AtomicWriteAllLines(string targetPath, string[] lines, Encoding enc)
        {
            string tmp = UniqueTmpPath(targetPath);
            try
            {
                File.WriteAllLines(tmp, lines, enc);
                AtomicReplaceFile(tmp, targetPath);
            }
            finally
            {
                if (File.Exists(tmp)) try { File.Delete(tmp); } catch { }
            }
        }

        private static void AtomicWriteAllBytes(string targetPath, byte[] bytes)
        {
            string tmp = UniqueTmpPath(targetPath);
            try
            {
                File.WriteAllBytes(tmp, bytes);
                AtomicReplaceFile(tmp, targetPath);
            }
            finally
            {
                if (File.Exists(tmp)) try { File.Delete(tmp); } catch { }
            }
        }

        private static string _selfFingerprint;
        private static string GetSelfFingerprint()
        {
            if (!string.IsNullOrEmpty(_selfFingerprint)) return _selfFingerprint;
            try
            {
                string fn = Process.GetCurrentProcess().MainModule.FileName;
                var fi = new FileInfo(fn);
                _selfFingerprint = fi.Length.ToString(CultureInfo.InvariantCulture) + ":" + fi.LastWriteTimeUtc.Ticks.ToString(CultureInfo.InvariantCulture);
            }
            catch
            {
                _selfFingerprint = typeof(Program).Module.ModuleVersionId.ToString("N");
            }
            return _selfFingerprint;
        }
        private static string VidCacheDir
        {
            get
            {
                string d = Path.Combine(DataDir, "vid_cache");
                if (!Directory.Exists(d)) Directory.CreateDirectory(d);
                return d;
            }
        }

        // ── Win32 interop for outside-click watcher & SPI desktop wallpaper ──

        [StructLayout(LayoutKind.Sequential)]
        private struct POINT { public int X; public int Y; }

        [StructLayout(LayoutKind.Sequential)]
        private struct RECT { public int Left; public int Top; public int Right; public int Bottom; }

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern IntPtr FindWindowW(string lpClassName, string lpWindowName);

        [DllImport("user32.dll")]
        private static extern bool IsWindow(IntPtr hWnd);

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

        [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool SystemParametersInfoW(uint uiAction, uint uiParam, string pvParam, uint fWinIni);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);

        [DllImport("user32.dll")]
        private static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

        [DllImport("user32.dll", EntryPoint = "SetWindowLongPtrW", SetLastError = true)]
        private static extern IntPtr SetWindowLongPtr(IntPtr hWnd, int nIndex, IntPtr dwNewLong);

        [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool PostMessageW(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);

        [DllImport("mfplat.dll")]
        private static extern int MFStartup(int version, int flags);

        [DllImport("mfplat.dll")]
        private static extern int MFShutdown();

        [DllImport("mfplay.dll", CharSet = CharSet.Unicode)]
        private static extern int MFPCreateMediaPlayer(
            string pwszURL,
            [MarshalAs(UnmanagedType.Bool)] bool fStartPlayback,
            uint creationOptions,
            IntPtr pCallback,
            IntPtr hWnd,
            out IMFPMediaPlayer ppMediaPlayer);

        [StructLayout(LayoutKind.Explicit, Size = 24)]
        private struct PropVariant
        {
            [FieldOffset(0)] public ushort vt;
            [FieldOffset(8)] public long hVal;
        }

        [ComImport, Guid("A714590A-58AF-430a-85BF-44F5EC838D85"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        private interface IMFPMediaPlayer
        {
            [PreserveSig] int Play();
            [PreserveSig] int Pause();
            [PreserveSig] int Stop();
            [PreserveSig] int FrameStep();
            [PreserveSig] int SetPosition(ref Guid guidPositionType, ref PropVariant pvPositionValue);
            [PreserveSig] int GetPosition(ref Guid guidPositionType, out PropVariant pvPositionValue);
            [PreserveSig] int GetDuration(ref Guid guidPositionType, out PropVariant pvDurationValue);
            [PreserveSig] int SetRate(float flRate);
            [PreserveSig] int GetRate(out float pflRate);
            [PreserveSig] int GetSupportedRates([MarshalAs(UnmanagedType.Bool)] bool fForwardDirection, out float pflSlowestRate, out float pflFastestRate);
            [PreserveSig] int GetState(out int peState);
            [PreserveSig] int CreateMediaItemFromURL([MarshalAs(UnmanagedType.LPWStr)] string pwszURL, [MarshalAs(UnmanagedType.Bool)] bool fSync, IntPtr dwUserData, out IntPtr ppMediaItem);
            [PreserveSig] int CreateMediaItemFromObject([MarshalAs(UnmanagedType.IUnknown)] object pIUnknownObj, [MarshalAs(UnmanagedType.Bool)] bool fSync, IntPtr dwUserData, out IntPtr ppMediaItem);
            [PreserveSig] int SetMediaItem(IntPtr pMediaItem);
            [PreserveSig] int ClearMediaItem();
            [PreserveSig] int GetMediaItem(out IntPtr ppMediaItem);
            [PreserveSig] int GetVolume(out float pflVolume);
            [PreserveSig] int SetVolume(float flVolume);
            [PreserveSig] int GetBalance(out float pflBalance);
            [PreserveSig] int SetBalance(float flBalance);
            [PreserveSig] int GetMute([MarshalAs(UnmanagedType.Bool)] out bool pfMute);
            [PreserveSig] int SetMute([MarshalAs(UnmanagedType.Bool)] bool fMute);
            [PreserveSig] int GetNativeVideoSize(out long pszVideo, out long pszARVideo);
            [PreserveSig] int GetIdealVideoSize(out long pszMin, out long pszMax);
            [PreserveSig] int SetVideoSourceRect(IntPtr pnrcSource);
            [PreserveSig] int GetVideoSourceRect(IntPtr pnrcSource);
            [PreserveSig] int SetAspectRatioMode(uint dwAspectRatioMode);
            [PreserveSig] int GetAspectRatioMode(out uint pdwAspectRatioMode);
            [PreserveSig] int GetVideoWindow(out IntPtr phwndVideo);
            [PreserveSig] int UpdateVideo();
            [PreserveSig] int SetBorderColor(uint Clr);
            [PreserveSig] int GetBorderColor(out uint pClr);
            [PreserveSig] int InsertEffect([MarshalAs(UnmanagedType.IUnknown)] object pEffect, [MarshalAs(UnmanagedType.Bool)] bool fOptional);
            [PreserveSig] int RemoveEffect([MarshalAs(UnmanagedType.IUnknown)] object pEffect);
            [PreserveSig] int RemoveAllEffects();
            [PreserveSig] int Shutdown();
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct STARTUPINFO
        {
            public int cb;
            public string lpReserved;
            public string lpDesktop;
            public string lpTitle;
            public int dwX, dwY, dwXSize, dwYSize, dwXCountChars, dwYCountChars, dwFillAttribute, dwFlags;
            public short wShowWindow, cbReserved2;
            public IntPtr lpReserved2, hStdInput, hStdOutput, hStdError;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct PROCESS_INFORMATION
        {
            public IntPtr hProcess, hThread;
            public int dwProcessId, dwThreadId;
        }

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool CreateProcessW(
            string lpApplicationName,
            string lpCommandLine,
            IntPtr lpProcessAttributes,
            IntPtr lpThreadAttributes,
            bool bInheritHandles,
            uint dwCreationFlags,
            IntPtr lpEnvironment,
            string lpCurrentDirectory,
            ref STARTUPINFO lpStartupInfo,
            out PROCESS_INFORMATION lpProcessInformation);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool CloseHandle(IntPtr hObject);

        private static int SpawnDetachedNoInherit(string exePath, string arguments)
        {
            var si = new STARTUPINFO();
            si.cb = Marshal.SizeOf(typeof(STARTUPINFO));
            PROCESS_INFORMATION pi;
            string cmdLine = "\"" + exePath + "\" " + arguments;
            // CREATE_NO_WINDOW (0x08000000) + bInheritHandles=false ensures zero console flash and stdout/stderr pipes are NOT inherited!
            const uint CREATE_NO_WINDOW = 0x08000000;
            bool ok = CreateProcessW(exePath, cmdLine, IntPtr.Zero, IntPtr.Zero, false, CREATE_NO_WINDOW, IntPtr.Zero, null, ref si, out pi);
            if (!ok) return 0;
            int pid = pi.dwProcessId;
            if (pi.hThread != IntPtr.Zero) CloseHandle(pi.hThread);
            if (pi.hProcess != IntPtr.Zero) CloseHandle(pi.hProcess);
            return pid;
        }

        private static bool IsAnyMouseDown()
        {
            return (GetAsyncKeyState(0x01) & 0x8000) != 0
                || (GetAsyncKeyState(0x02) & 0x8000) != 0
                || (GetAsyncKeyState(0x04) & 0x8000) != 0;
        }

        private static void RunWatchOutside(string windowTitle)
        {
            try { SetProcessDpiAwarenessContext(new IntPtr(-4)); } catch { }

            IntPtr hwnd = IntPtr.Zero;
            for (int w = 0; w < 40; w++)
            {
                hwnd = FindWindowW(null, windowTitle);
                if (hwnd != IntPtr.Zero && IsWindowVisible(hwnd)) break;
                Thread.Sleep(25);
            }
            if (hwnd == IntPtr.Zero)
            {
                Emit(new Dictionary<string, object> { { "ok", true }, { "outside", false }, { "reason", "not_found" } });
                return;
            }

            Thread.Sleep(180);
            bool prevDown = IsAnyMouseDown();

            while (true)
            {
                if (!IsWindow(hwnd) || !IsWindowVisible(hwnd))
                {
                    Emit(new Dictionary<string, object> { { "ok", true }, { "outside", false }, { "reason", "closed" } });
                    return;
                }
                bool down = IsAnyMouseDown();
                if (down && !prevDown)
                {
                    POINT pt;
                    RECT rc;
                    if (GetCursorPos(out pt) && GetWindowRect(hwnd, out rc))
                    {
                        bool inside = pt.X >= rc.Left && pt.X <= rc.Right && pt.Y >= rc.Top && pt.Y <= rc.Bottom;
                        if (!inside)
                        {
                            Emit(new Dictionary<string, object> { { "ok", true }, { "outside", true } });
                            return;
                        }
                    }
                }
                prevDown = down;
                Thread.Sleep(25);
            }
        }

        // ── JSON & String Helpers ──

        private static void Emit(object obj)
        {
            string raw = Json.Serialize(obj);
            var sb = new StringBuilder(raw.Length + 32);
            foreach (char ch in raw)
            {
                if (ch > 127)
                    sb.AppendFormat("\\u{0:x4}", (int)ch);
                else
                    sb.Append(ch);
            }
            Console.WriteLine(sb.ToString());
        }

        private static void EmitError(string msg, bool authRequired = false)
        {
            var d = new Dictionary<string, object>
            {
                { "ok", false },
                { "error", msg ?? "Request failed" }
            };
            if (authRequired) d["authRequired"] = true;
            Emit(d);
        }

        private static string Str(IDictionary<string, object> d, string key, string defVal = "")
        {
            if (d == null || !d.ContainsKey(key) || d[key] == null) return defVal;
            return Convert.ToString(d[key], CultureInfo.InvariantCulture) ?? defVal;
        }

        private static long Lng(IDictionary<string, object> d, string key, long defVal = 0)
        {
            if (d == null || !d.ContainsKey(key) || d[key] == null) return defVal;
            try { return Convert.ToInt64(d[key], CultureInfo.InvariantCulture); }
            catch { return defVal; }
        }

        private static bool BoolVal(IDictionary<string, object> d, string key, bool defVal = false)
        {
            if (d == null || !d.ContainsKey(key) || d[key] == null) return defVal;
            try { return Convert.ToBoolean(d[key], CultureInfo.InvariantCulture); }
            catch { return defVal; }
        }

        private static IDictionary<string, object> AsDict(object o)
        {
            return o as IDictionary<string, object>;
        }

        private static IList AsList(object o)
        {
            return o as IList;
        }

        private static string DecodeB64OrRaw(string raw)
        {
            if (string.IsNullOrEmpty(raw)) return "";
            if (raw.StartsWith("b64:", StringComparison.OrdinalIgnoreCase))
            {
                try { return Encoding.UTF8.GetString(Convert.FromBase64String(raw.Substring(4))); }
                catch { return ""; }
            }
            return raw;
        }

        private static string HtmlDecode(string s)
        {
            if (string.IsNullOrEmpty(s)) return "";
            string r = s.Replace("&amp;", "&").Replace("&lt;", "<").Replace("&gt;", ">")
                        .Replace("&quot;", "\"").Replace("&#39;", "'").Replace("&#x27;", "'")
                        .Replace("&nbsp;", " ");
            r = Regex.Replace(r, @"&#(\d+);", m =>
            {
                int code;
                if (int.TryParse(m.Groups[1].Value, out code) && code > 0 && code < 0x10000)
                    return ((char)code).ToString();
                return m.Value;
            });
            r = Regex.Replace(r, @"&#x([0-9a-fA-F]+);", m =>
            {
                int code;
                if (int.TryParse(m.Groups[1].Value, NumberStyles.HexNumber, CultureInfo.InvariantCulture, out code) && code > 0 && code < 0x10000)
                    return ((char)code).ToString();
                return m.Value;
            });
            return r;
        }

        private static string StripHtml(string html)
        {
            if (string.IsNullOrEmpty(html)) return "";
            string s = Regex.Replace(html, @"<\s*br\s*/?>", "\n", RegexOptions.IgnoreCase);
            s = Regex.Replace(s, @"</\s*(p|div|li|h[1-6]|tr)\s*>", "\n", RegexOptions.IgnoreCase);
            s = Regex.Replace(s, @"<[^>]+>", "");
            s = HtmlDecode(s);
            s = Regex.Replace(s, @"\n{3,}", "\n\n");
            return s.Trim();
        }

        private static List<string> ExtractHtmlLinks(string html)
        {
            var links = new List<string>();
            if (string.IsNullOrEmpty(html)) return links;
            var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (Match m in Regex.Matches(html, @"href\s*=\s*[""'](https?://[^""']+)[""']", RegexOptions.IgnoreCase))
            {
                string u = HtmlDecode(m.Groups[1].Value).Trim();
                if (!string.IsNullOrEmpty(u) && seen.Add(u))
                    links.Add(u);
            }
            return links;
        }

        private static string MediaKindFromName(string nameOrPath)
        {
            string ext = Path.GetExtension(nameOrPath ?? "").ToLowerInvariant();
            if (ext == ".gif") return "gif";
            if (ext == ".jpg" || ext == ".jpeg" || ext == ".png" || ext == ".webp" || ext == ".bmp" || ext == ".avif" || ext == ".jfif")
                return "image";
            if (ext == ".mp4" || ext == ".webm" || ext == ".mov" || ext == ".mkv" || ext == ".m4v" || ext == ".avi" || ext == ".ogv" || ext == ".ts")
                return "video";
            if (ext == ".mp3" || ext == ".wav" || ext == ".ogg" || ext == ".flac" || ext == ".m4a" || ext == ".aac" || ext == ".opus" || ext == ".wma")
                return "audio";
            return "file";
        }

        private static HashSet<string> ParseCsvSet(string csv)
        {
            var set = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            if (string.IsNullOrEmpty(csv)) return set;
            foreach (string p in csv.Split(new[] { ',', ';', '|' }, StringSplitOptions.RemoveEmptyEntries))
            {
                string t = p.Trim();
                if (!string.IsNullOrEmpty(t)) set.Add(t);
            }
            return set;
        }

        // ── Auto Secure DNS (DoH) & HTTP Helper ──

        private sealed class DohEntry
        {
            public string Ip;
            public long ExpiresUtc;
        }

        private static readonly object DohLock = new object();
        private static Dictionary<string, DohEntry> DohCache = null;

        private static long UnixNow()
        {
            return (long)(DateTime.UtcNow - new DateTime(1970, 1, 1, 0, 0, 0, DateTimeKind.Utc)).TotalSeconds;
        }

        private static void EnsureDohCacheLoaded()
        {
            if (DohCache != null) return;
            DohCache = new Dictionary<string, DohEntry>(StringComparer.OrdinalIgnoreCase);
            try
            {
                if (File.Exists(DohCacheFile))
                {
                    var d = AsDict(Json.DeserializeObject(File.ReadAllText(DohCacheFile, Encoding.UTF8)));
                    if (d != null)
                    {
                        long now = UnixNow();
                        foreach (var kv in d)
                        {
                            var ed = AsDict(kv.Value);
                            if (ed == null) continue;
                            string ip = Str(ed, "ip").Trim();
                            long exp = Lng(ed, "exp", 0);
                            if (!string.IsNullOrEmpty(ip) && exp > now)
                                DohCache[kv.Key] = new DohEntry { Ip = ip, ExpiresUtc = exp };
                        }
                    }
                }
            }
            catch { }
        }

        private static void SaveDohCacheLocked()
        {
            try
            {
                long now = UnixNow();
                var outDict = new Dictionary<string, object>();
                foreach (var kv in DohCache)
                {
                    if (kv.Value != null && !string.IsNullOrEmpty(kv.Value.Ip) && kv.Value.ExpiresUtc > now)
                    {
                        outDict[kv.Key] = new Dictionary<string, object>
                        {
                            { "ip", kv.Value.Ip },
                            { "exp", kv.Value.ExpiresUtc }
                        };
                    }
                }
                AtomicWriteAllText(DohCacheFile, Json.Serialize(outDict), new UTF8Encoding(false));
            }
            catch { }
        }

        private static bool ShouldPreferDohHost(string host)
        {
            if (string.IsNullOrEmpty(host)) return false;
            string h = host.Trim().ToLowerInvariant();
            if (h == "localhost" || h == "127.0.0.1" || h == "::1") return false;
            IPAddress dummy;
            if (IPAddress.TryParse(h, out dummy)) return false;
            if (h == "donmai.us" || h.EndsWith(".donmai.us")
                || h == "aibooru.online" || h.EndsWith(".aibooru.online")
                || h == "gelbooru.com" || h.EndsWith(".gelbooru.com")
                || h == "yande.re" || h.EndsWith(".yande.re")
                || h == "konachan.com" || h.EndsWith(".konachan.com"))
                return true;
            return false;
        }

        private static string QuerySingleDohServer(string serverUrl, string host)
        {
            try
            {
                var req = (HttpWebRequest)WebRequest.Create(serverUrl);
                req.Method = "GET";
                req.UserAgent = UA;
                req.Accept = "application/dns-json";
                req.Timeout = 6000;
                req.ReadWriteTimeout = 6000;
                req.Proxy = null;
                using (var resp = (HttpWebResponse)req.GetResponse())
                using (var sr = new StreamReader(resp.GetResponseStream(), Encoding.UTF8))
                {
                    string body = sr.ReadToEnd();
                    var d = AsDict(Json.DeserializeObject(body));
                    if (d == null) return "";
                    var answers = AsList(d.ContainsKey("Answer") ? d["Answer"] : null);
                    if (answers == null) return "";
                    foreach (object ao in answers)
                    {
                        var ad = AsDict(ao);
                        if (ad == null) continue;
                        if (Lng(ad, "type", 0) != 1) continue; // A record (IPv4)
                        string data = Str(ad, "data").Trim();
                        IPAddress ip;
                        if (IPAddress.TryParse(data, out ip) && ip.AddressFamily == AddressFamily.InterNetwork)
                            return ip.ToString();
                    }
                }
            }
            catch (WebException wex)
            {
                try { if (wex.Response != null) wex.Response.Close(); } catch { }
            }
            catch { }
            return "";
        }

        private static string ResolveHostViaDoh(string host, bool bypassCache = false)
        {
            if (string.IsNullOrEmpty(host)) return "";
            string h = host.Trim().ToLowerInvariant();
            IPAddress parsed;
            if (IPAddress.TryParse(h, out parsed)) return parsed.ToString();

            long now = UnixNow();
            lock (DohLock)
            {
                EnsureDohCacheLoaded();
                DohEntry cached;
                if (!bypassCache && DohCache.TryGetValue(h, out cached) && cached != null && cached.ExpiresUtc > now && !string.IsNullOrEmpty(cached.Ip))
                    return cached.Ip;
            }

            string enc = Uri.EscapeDataString(h);
            string[] servers = new[]
            {
                "https://1.1.1.1/dns-query?name=" + enc + "&type=A",
                "https://1.0.0.1/dns-query?name=" + enc + "&type=A",
                "https://8.8.8.8/resolve?name=" + enc + "&type=A"
            };
            string resolved = "";
            foreach (string srv in servers)
            {
                resolved = QuerySingleDohServer(srv, h);
                if (!string.IsNullOrEmpty(resolved)) break;
            }

            if (!string.IsNullOrEmpty(resolved))
            {
                lock (DohLock)
                {
                    EnsureDohCacheLoaded();
                    DohCache[h] = new DohEntry { Ip = resolved, ExpiresUtc = now + 1800 };
                    SaveDohCacheLocked();
                }
            }
            return resolved;
        }

        private sealed class HttpResp
        {
            public int StatusCode;
            public string Body;
            public byte[] BodyBytes;
            public string ContentType;
            public string Location;
            public List<string> SetCookies;
            public string Error;
        }

        private static string ExtractCookiePair(string setCookieHeader)
        {
            if (string.IsNullOrEmpty(setCookieHeader)) return "";
            int semi = setCookieHeader.IndexOf(';');
            string pair = (semi >= 0 ? setCookieHeader.Substring(0, semi) : setCookieHeader).Trim();
            int eq = pair.IndexOf('=');
            if (eq <= 0) return "";
            string k = pair.Substring(0, eq).Trim();
            if (k.Equals("Path", StringComparison.OrdinalIgnoreCase)
                || k.Equals("Expires", StringComparison.OrdinalIgnoreCase)
                || k.Equals("Max-Age", StringComparison.OrdinalIgnoreCase)
                || k.Equals("SameSite", StringComparison.OrdinalIgnoreCase)
                || k.Equals("Domain", StringComparison.OrdinalIgnoreCase)
                || k.Equals("HttpOnly", StringComparison.OrdinalIgnoreCase)
                || k.Equals("Secure", StringComparison.OrdinalIgnoreCase))
                return "";
            return pair;
        }

        private static string NormalizeCookieHeader(string raw)
        {
            if (string.IsNullOrWhiteSpace(raw)) return "";
            string s = raw.Trim();
            if (s.StartsWith("Cookie:", StringComparison.OrdinalIgnoreCase))
                s = s.Substring(7).Trim();
            if (s.Length >= 2 && ((s[0] == '"' && s[s.Length - 1] == '"') || (s[0] == '\'' && s[s.Length - 1] == '\'')))
                s = s.Substring(1, s.Length - 2).Trim();
            if (string.IsNullOrEmpty(s)) return "";
            if (!s.Contains("="))
                return "session=" + s;
            var outPairs = new List<string>();
            foreach (string seg in s.Split(';'))
            {
                string pair = ExtractCookiePair(seg);
                if (!string.IsNullOrEmpty(pair))
                    outPairs.Add(pair);
            }
            return string.Join("; ", outPairs.ToArray());
        }

        private static string ReadHttpLine(Stream st)
        {
            var ms = new MemoryStream(128);
            int b;
            while ((b = st.ReadByte()) >= 0)
            {
                if (b == '\n') break;
                if (b != '\r') ms.WriteByte((byte)b);
                if (ms.Length > 65536) break;
            }
            if (b < 0 && ms.Length == 0) return null;
            return Encoding.ASCII.GetString(ms.ToArray());
        }

        private static byte[] ReadExactBytes(Stream st, int count)
        {
            var buf = new byte[count];
            int got = 0;
            while (got < count)
            {
                int n = st.Read(buf, got, count - got);
                if (n <= 0) break;
                got += n;
            }
            if (got == count) return buf;
            var trimmed = new byte[got];
            Buffer.BlockCopy(buf, 0, trimmed, 0, got);
            return trimmed;
        }

        private static byte[] ReadChunkedBody(Stream st)
        {
            using (var ms = new MemoryStream())
            {
                while (true)
                {
                    string sizeLine = ReadHttpLine(st);
                    if (sizeLine == null) break;
                    int semi = sizeLine.IndexOf(';');
                    if (semi >= 0) sizeLine = sizeLine.Substring(0, semi);
                    int chunkLen;
                    if (!int.TryParse(sizeLine.Trim(), NumberStyles.HexNumber, CultureInfo.InvariantCulture, out chunkLen))
                        break;
                    if (chunkLen <= 0)
                    {
                        // Drain trailer headers until blank line
                        while (true)
                        {
                            string tr = ReadHttpLine(st);
                            if (string.IsNullOrEmpty(tr)) break;
                        }
                        break;
                    }
                    byte[] chunk = ReadExactBytes(st, chunkLen);
                    ms.Write(chunk, 0, chunk.Length);
                    // Trailing CRLF after chunk
                    ReadHttpLine(st);
                }
                return ms.ToArray();
            }
        }

        private static byte[] DecompressIfNeeded(byte[] raw, string contentEncoding)
        {
            if (raw == null || raw.Length == 0 || string.IsNullOrEmpty(contentEncoding)) return raw;
            string enc = contentEncoding.Trim().ToLowerInvariant();
            try
            {
                if (enc.Contains("gzip"))
                {
                    using (var input = new MemoryStream(raw))
                    using (var gz = new GZipStream(input, CompressionMode.Decompress))
                    using (var output = new MemoryStream())
                    {
                        gz.CopyTo(output);
                        return output.ToArray();
                    }
                }
                if (enc.Contains("deflate"))
                {
                    using (var input = new MemoryStream(raw))
                    using (var df = new DeflateStream(input, CompressionMode.Decompress))
                    using (var output = new MemoryStream())
                    {
                        df.CopyTo(output);
                        return output.ToArray();
                    }
                }
            }
            catch { }
            return raw;
        }

        private static HttpResp SendViaDohDirectIp(
            string method,
            string url,
            string body = null,
            string contentType = null,
            string cookieHeader = null,
            string basicAuthUser = null,
            string basicAuthPass = null,
            string referer = null,
            string accept = null,
            bool allowRedirect = true,
            bool binary = false,
            int timeoutMs = 20000,
            int maxRedirects = 5)
        {
            string curUrl = url;
            string curMethod = method;
            string curBody = body;

            for (int hop = 0; hop <= maxRedirects; hop++)
            {
                var res = new HttpResp { SetCookies = new List<string>() };
                try
                {
                    var uri = new Uri(curUrl);
                    string ip = ResolveHostViaDoh(uri.Host, false);
                    if (string.IsNullOrEmpty(ip))
                    {
                        res.StatusCode = 0;
                        res.Error = "Auto DNS (DoH) could not resolve " + uri.Host;
                        return res;
                    }

                    bool isHttps = uri.Scheme.Equals("https", StringComparison.OrdinalIgnoreCase);
                    int port = uri.IsDefaultPort ? (isHttps ? 443 : 80) : uri.Port;

                    using (var tcp = new TcpClient())
                    {
                        var ar = tcp.BeginConnect(ip, port, null, null);
                        try
                        {
                            if (!ar.AsyncWaitHandle.WaitOne(Math.Min(timeoutMs, 10000)))
                            {
                                try { tcp.Close(); } catch { }
                                res.StatusCode = 0;
                                res.Error = "Connection timed out to " + uri.Host + " (" + ip + ")";
                                return res;
                            }
                            tcp.EndConnect(ar);
                        }
                        finally
                        {
                            try { ar.AsyncWaitHandle.Close(); } catch { }
                        }
                        tcp.ReceiveTimeout = timeoutMs;
                        tcp.SendTimeout = timeoutMs;

                        Stream stream = tcp.GetStream();
                        SslStream ssl = null;
                        if (isHttps)
                        {
                            ssl = new SslStream(stream, false);
                            try
                            {
                                ssl.AuthenticateAsClient(uri.Host, null, SslProtocols.Tls12 | (SslProtocols)12288, false);
                            }
                            catch
                            {
                                ssl.AuthenticateAsClient(uri.Host);
                            }
                            stream = ssl;
                        }

                        try
                        {
                            byte[] bodyBytes = curBody != null ? Encoding.UTF8.GetBytes(curBody) : null;
                            var reqSb = new StringBuilder(512);
                            reqSb.Append(curMethod).Append(' ').Append(uri.PathAndQuery).Append(" HTTP/1.1\r\n");
                            reqSb.Append("Host: ").Append(uri.IsDefaultPort ? uri.Host : (uri.Host + ":" + uri.Port)).Append("\r\n");
                            reqSb.Append("User-Agent: ").Append(UA).Append("\r\n");
                            reqSb.Append("Accept: ").Append(string.IsNullOrEmpty(accept) ? "application/json, text/html;q=0.9, */*;q=0.8" : accept).Append("\r\n");
                            reqSb.Append("Accept-Encoding: gzip, deflate\r\n");
                            reqSb.Append("Connection: close\r\n");

                            if (!string.IsNullOrEmpty(cookieHeader))
                                reqSb.Append("Cookie: ").Append(cookieHeader).Append("\r\n");
                            if (!string.IsNullOrEmpty(referer))
                                reqSb.Append("Referer: ").Append(referer).Append("\r\n");
                            if (!string.IsNullOrEmpty(basicAuthUser) && !string.IsNullOrEmpty(basicAuthPass))
                            {
                                string token = Convert.ToBase64String(Encoding.UTF8.GetBytes(basicAuthUser + ":" + basicAuthPass));
                                reqSb.Append("Authorization: Basic ").Append(token).Append("\r\n");
                            }
                            if (bodyBytes != null)
                            {
                                reqSb.Append("Content-Type: ").Append(contentType ?? "application/x-www-form-urlencoded").Append("\r\n");
                                reqSb.Append("Content-Length: ").Append(bodyBytes.Length).Append("\r\n");
                            }
                            else if (curMethod == "POST" || curMethod == "PUT" || curMethod == "PATCH")
                            {
                                reqSb.Append("Content-Length: 0\r\n");
                            }
                            reqSb.Append("\r\n");

                            byte[] hdrBytes = Encoding.ASCII.GetBytes(reqSb.ToString());
                            stream.Write(hdrBytes, 0, hdrBytes.Length);
                            if (bodyBytes != null && bodyBytes.Length > 0)
                                stream.Write(bodyBytes, 0, bodyBytes.Length);
                            stream.Flush();

                            using (var bufStream = new BufferedStream(stream, 16384))
                            {
                                string statusLine = ReadHttpLine(bufStream);
                                if (string.IsNullOrEmpty(statusLine))
                                {
                                    res.StatusCode = 0;
                                    res.Error = "Empty HTTP response from " + uri.Host;
                                    return res;
                                }
                                string[] sp = statusLine.Split(new[] { ' ' }, 3);
                                int sc = 0;
                                if (sp.Length >= 2) int.TryParse(sp[1], out sc);
                                string reason = sp.Length >= 3 ? sp[2] : "";
                                res.StatusCode = sc;

                                long contentLen = -1;
                                bool isChunked = false;
                                string contentEncoding = "";

                                while (true)
                                {
                                    string hline = ReadHttpLine(bufStream);
                                    if (string.IsNullOrEmpty(hline)) break;
                                    int colon = hline.IndexOf(':');
                                    if (colon <= 0) continue;
                                    string hk = hline.Substring(0, colon).Trim();
                                    string hv = hline.Substring(colon + 1).Trim();
                                    if (hk.Equals("Content-Length", StringComparison.OrdinalIgnoreCase))
                                        long.TryParse(hv, out contentLen);
                                    else if (hk.Equals("Transfer-Encoding", StringComparison.OrdinalIgnoreCase) && hv.IndexOf("chunked", StringComparison.OrdinalIgnoreCase) >= 0)
                                        isChunked = true;
                                    else if (hk.Equals("Content-Encoding", StringComparison.OrdinalIgnoreCase))
                                        contentEncoding = hv;
                                    else if (hk.Equals("Content-Type", StringComparison.OrdinalIgnoreCase))
                                        res.ContentType = hv;
                                    else if (hk.Equals("Location", StringComparison.OrdinalIgnoreCase))
                                        res.Location = hv;
                                    else if (hk.Equals("Set-Cookie", StringComparison.OrdinalIgnoreCase))
                                    {
                                        string pair = ExtractCookiePair(hv);
                                        if (!string.IsNullOrEmpty(pair)) res.SetCookies.Add(pair);
                                    }
                                }

                                byte[] rawBody;
                                if (curMethod == "HEAD" || sc == 204 || sc == 304)
                                {
                                    rawBody = new byte[0];
                                }
                                else if (isChunked)
                                {
                                    rawBody = ReadChunkedBody(bufStream);
                                }
                                else if (contentLen >= 0)
                                {
                                    rawBody = contentLen > 0 ? ReadExactBytes(bufStream, (int)Math.Min(contentLen, 100 * 1024 * 1024)) : new byte[0];
                                }
                                else
                                {
                                    using (var ms = new MemoryStream())
                                    {
                                        bufStream.CopyTo(ms);
                                        rawBody = ms.ToArray();
                                    }
                                }

                                byte[] decoded = DecompressIfNeeded(rawBody, contentEncoding);
                                res.BodyBytes = decoded;
                                if (!binary)
                                    res.Body = decoded != null ? Encoding.UTF8.GetString(decoded) : "";
                                if (res.StatusCode >= 400)
                                    res.Error = "HTTP " + res.StatusCode + (string.IsNullOrEmpty(reason) ? "" : (" " + reason));
                            }
                        }
                        finally
                        {
                            if (ssl != null) try { ssl.Dispose(); } catch { }
                        }
                    }

                    if (allowRedirect && (res.StatusCode == 301 || res.StatusCode == 302 || res.StatusCode == 303 || res.StatusCode == 307 || res.StatusCode == 308)
                        && !string.IsNullOrEmpty(res.Location))
                    {
                        var prevUri = new Uri(curUrl);
                        var nextUri = new Uri(prevUri, res.Location);
                        if (!string.Equals(nextUri.Host, prevUri.Host, StringComparison.OrdinalIgnoreCase))
                        {
                            // Never leak Cookie or Basic Auth credentials across cross-host redirects
                            cookieHeader = "";
                            basicAuthUser = "";
                            basicAuthPass = "";
                        }
                        curUrl = nextUri.AbsoluteUri;
                        if (res.StatusCode == 301 || res.StatusCode == 302 || res.StatusCode == 303)
                        {
                            curMethod = "GET";
                            curBody = null;
                        }
                        continue;
                    }
                    return res;
                }
                catch (Exception ex)
                {
                    res.StatusCode = 0;
                    res.Error = ex.Message;
                    return res;
                }
            }
            return new HttpResp { StatusCode = 0, Error = "Too many redirects", SetCookies = new List<string>() };
        }

        private static HttpResp SendHttp(
            string method,
            string url,
            string body = null,
            string contentType = null,
            string cookieHeader = null,
            string basicAuthUser = null,
            string basicAuthPass = null,
            string proxyUrl = null,
            string referer = null,
            bool allowRedirect = true,
            int timeoutMs = 20000,
            bool useAutoDns = true,
            bool binary = false,
            string accept = null)
        {
            string host = "";
            try { host = new Uri(url).Host; } catch { }

            // When Auto Secure DNS (DoH) is active and no explicit proxy is configured,
            // connect directly via DoH IP for domains known to be ISP-DNS blocked.
            if (useAutoDns && string.IsNullOrEmpty(proxyUrl) && ShouldPreferDohHost(host))
            {
                var dohRes = SendViaDohDirectIp(method, url, body, contentType, cookieHeader, basicAuthUser, basicAuthPass, referer, accept, allowRedirect, binary, timeoutMs);
                if (dohRes.StatusCode > 0)
                    return dohRes;
            }

            var res = new HttpResp { SetCookies = new List<string>() };
            try
            {
                var req = (HttpWebRequest)WebRequest.Create(url);
                req.Method = method;
                req.UserAgent = UA;
                req.Accept = string.IsNullOrEmpty(accept) ? "application/json, text/html;q=0.9, */*;q=0.8" : accept;
                req.Timeout = timeoutMs;
                req.ReadWriteTimeout = timeoutMs;
                req.AutomaticDecompression = DecompressionMethods.GZip | DecompressionMethods.Deflate;
                req.AllowAutoRedirect = allowRedirect;

                // IMPORTANT: Do NOT attach req.CookieContainer when sending a raw Cookie header,
                // because .NET Framework's HttpWebRequest ignores manual Cookie headers whenever CookieContainer != null!
                if (!string.IsNullOrEmpty(cookieHeader))
                    req.Headers.Add(HttpRequestHeader.Cookie, cookieHeader);

                if (!string.IsNullOrEmpty(referer))
                    req.Referer = referer;

                if (!string.IsNullOrEmpty(basicAuthUser) && !string.IsNullOrEmpty(basicAuthPass))
                {
                    string token = Convert.ToBase64String(Encoding.UTF8.GetBytes(basicAuthUser + ":" + basicAuthPass));
                    req.Headers.Add(HttpRequestHeader.Authorization, "Basic " + token);
                }

                if (!string.IsNullOrEmpty(proxyUrl))
                {
                    try { req.Proxy = new WebProxy(proxyUrl.Trim()); }
                    catch { }
                }

                if (body != null)
                {
                    byte[] bytes = Encoding.UTF8.GetBytes(body);
                    req.ContentType = contentType ?? "application/x-www-form-urlencoded";
                    req.ContentLength = bytes.Length;
                    using (var st = req.GetRequestStream())
                        st.Write(bytes, 0, bytes.Length);
                }
                else if (method == "POST" || method == "PUT" || method == "PATCH")
                {
                    req.ContentLength = 0;
                }

                using (var resp = (HttpWebResponse)req.GetResponse())
                {
                    res.StatusCode = (int)resp.StatusCode;
                    res.ContentType = resp.ContentType ?? "";
                    res.Location = resp.Headers["Location"] ?? "";
                    string[] rawCookies = resp.Headers.GetValues("Set-Cookie");
                    if (rawCookies != null)
                    {
                        foreach (string sc in rawCookies)
                        {
                            string pair = ExtractCookiePair(sc);
                            if (!string.IsNullOrEmpty(pair)) res.SetCookies.Add(pair);
                        }
                    }
                    using (var st = resp.GetResponseStream())
                    using (var ms = new MemoryStream())
                    {
                        if (st != null) st.CopyTo(ms);
                        res.BodyBytes = ms.ToArray();
                        if (!binary)
                            res.Body = Encoding.UTF8.GetString(res.BodyBytes);
                    }
                }
            }
            catch (WebException wex)
            {
                var errResp = wex.Response as HttpWebResponse;
                if (errResp != null)
                {
                    using (errResp)
                    {
                        res.StatusCode = (int)errResp.StatusCode;
                        res.ContentType = errResp.ContentType ?? "";
                        res.Location = errResp.Headers["Location"] ?? "";
                        string[] rawCookies = errResp.Headers.GetValues("Set-Cookie");
                        if (rawCookies != null)
                        {
                            foreach (string sc in rawCookies)
                            {
                                string pair = ExtractCookiePair(sc);
                                if (!string.IsNullOrEmpty(pair)) res.SetCookies.Add(pair);
                            }
                        }
                        try
                        {
                            using (var st = errResp.GetResponseStream())
                            using (var ms = new MemoryStream())
                            {
                                if (st != null) st.CopyTo(ms);
                                res.BodyBytes = ms.ToArray();
                                if (!binary)
                                    res.Body = Encoding.UTF8.GetString(res.BodyBytes);
                            }
                        }
                        catch { res.Body = ""; res.BodyBytes = new byte[0]; }
                        res.Error = "HTTP " + res.StatusCode + " " + errResp.StatusDescription;
                    }
                }
                else
                {
                    try { if (wex.Response != null) wex.Response.Close(); } catch { }
                    res.StatusCode = 0;
                    res.Error = wex.Message;
                }
            }
            catch (Exception ex)
            {
                res.StatusCode = 0;
                res.Error = ex.Message;
            }

            // Automatic DoH fallback if system DNS / direct connection failed on an HTTPS/HTTP host
            if (res.StatusCode == 0 && useAutoDns && string.IsNullOrEmpty(proxyUrl) && !ShouldPreferDohHost(host) && !string.IsNullOrEmpty(host))
            {
                var fallback = SendViaDohDirectIp(method, url, body, contentType, cookieHeader, basicAuthUser, basicAuthPass, referer, accept, allowRedirect, binary, timeoutMs);
                if (fallback.StatusCode > 0)
                    return fallback;
            }
            return res;
        }

        // ── Shared Persistence: Pawchive Session & Danbooru Auth ──

        private sealed class PawSession
        {
            public string Username = "";
            public string Cookie = "";
        }

        private static PawSession LoadPawSession()
        {
            var s = new PawSession();
            try
            {
                if (File.Exists(PawSessionFile))
                {
                    var d = AsDict(Json.DeserializeObject(File.ReadAllText(PawSessionFile, Encoding.UTF8)));
                    if (d != null)
                    {
                        s.Username = Str(d, "username");
                        s.Cookie = Str(d, "cookie");
                    }
                }
            }
            catch { }
            return s;
        }

        private static void SavePawSession(string username, string cookie)
        {
            var d = new Dictionary<string, object>
            {
                { "username", username ?? "" },
                { "cookie", cookie ?? "" },
                { "savedAt", DateTime.UtcNow.ToString("o", CultureInfo.InvariantCulture) }
            };
            AtomicWriteAllText(PawSessionFile, Json.Serialize(d), new UTF8Encoding(false));
        }

        private sealed class DbAuth
        {
            public string BaseUrl = DEFAULT_DB_BASE;
            public string Login = "";
            public string ApiKey = "";
            public string Proxy = "";
            public bool AutoDns = true;
            public long UserId = 0;
        }

        private static DbAuth LoadDbAuth()
        {
            var a = new DbAuth();
            try
            {
                if (File.Exists(DbAuthFile))
                {
                    var d = AsDict(Json.DeserializeObject(File.ReadAllText(DbAuthFile, Encoding.UTF8)));
                    if (d != null)
                    {
                        string bu = Str(d, "baseUrl").Trim().TrimEnd('/');
                        if (!string.IsNullOrEmpty(bu)) a.BaseUrl = bu;
                        a.Login = Str(d, "login").Trim();
                        a.ApiKey = Str(d, "apiKey").Trim();
                        a.Proxy = Str(d, "proxy").Trim();
                        a.AutoDns = BoolVal(d, "autoDns", true);
                        a.UserId = Lng(d, "userId", 0);
                    }
                }
            }
            catch { }
            return a;
        }

        private static void SaveDbAuth(DbAuth a)
        {
            var d = new Dictionary<string, object>
            {
                { "baseUrl", string.IsNullOrEmpty(a.BaseUrl) ? DEFAULT_DB_BASE : a.BaseUrl.Trim().TrimEnd('/') },
                { "login", a.Login ?? "" },
                { "apiKey", a.ApiKey ?? "" },
                { "proxy", a.Proxy ?? "" },
                { "autoDns", a.AutoDns },
                { "userId", a.UserId }
            };
            AtomicWriteAllText(DbAuthFile, Json.Serialize(d), new UTF8Encoding(false));
        }

        // ── Pawchive Creators Cache & Lookup ──

        private sealed class PawCreator
        {
            public string Id;
            public string Name;
            public string PublicId;
            public string Service;
            public long Indexed;
            public long Updated;
            public long Favorited;
            public bool EverImported;
        }

        private static string SanitizeTsv(string s)
        {
            if (string.IsNullOrEmpty(s)) return "";
            return s.Replace('\t', ' ').Replace('\r', ' ').Replace('\n', ' ');
        }

        private static List<PawCreator> EnsurePawCreators(bool forceRefresh, out string err)
        {
            err = "";
            bool hasTsv = File.Exists(PawCreatorsTsvFile);
            bool needFetch = forceRefresh || (!hasTsv && !File.Exists(PawCreatorsCacheFile));
            if (!needFetch)
            {
                try
                {
                    string checkFile = hasTsv ? PawCreatorsTsvFile : PawCreatorsCacheFile;
                    var fi = new FileInfo(checkFile);
                    if (fi.Length < 100 || (DateTime.UtcNow - fi.LastWriteTimeUtc).TotalHours > 6)
                        needFetch = true;
                }
                catch { needFetch = true; }
            }

            if (needFetch)
            {
                var r = SendHttp("GET", PAW_BASE + "/api/v1/creators", timeoutMs: 35000);
                if (r.StatusCode == 200 && !string.IsNullOrEmpty(r.Body) && r.Body.TrimStart().StartsWith("["))
                {
                    try
                    {
                        AtomicWriteAllText(PawCreatorsCacheFile, r.Body, new UTF8Encoding(false));
                        hasTsv = false; // rebuild TSV from freshly fetched JSON
                    }
                    catch { }
                }
                else if (!hasTsv && !File.Exists(PawCreatorsCacheFile))
                {
                    err = string.IsNullOrEmpty(r.Error) ? "Failed to fetch Pawchive creators list." : r.Error;
                    return new List<PawCreator>();
                }
            }

            // Fast path: read pre-indexed TSV (~25ms for 100k creators vs ~500ms JSON reflection)
            if (hasTsv && File.Exists(PawCreatorsTsvFile))
            {
                var fastList = new List<PawCreator>(110000);
                try
                {
                    foreach (string line in File.ReadLines(PawCreatorsTsvFile, Encoding.UTF8))
                    {
                        if (string.IsNullOrEmpty(line)) continue;
                        string[] p = line.Split('\t');
                        if (p.Length < 7) continue;
                        long idx = 0, upd = 0, fav = 0;
                        long.TryParse(p[4], out idx);
                        long.TryParse(p[5], out upd);
                        long.TryParse(p[6], out fav);
                        fastList.Add(new PawCreator
                        {
                            Service = p[0],
                            Id = p[1],
                            Name = p[2],
                            PublicId = p[3],
                            Indexed = idx,
                            Updated = upd,
                            Favorited = fav,
                            EverImported = true
                        });
                    }
                    if (fastList.Count > 0) return fastList;
                }
                catch { }
            }

            var list = new List<PawCreator>(110000);
            try
            {
                string raw = File.ReadAllText(PawCreatorsCacheFile, Encoding.UTF8);
                var arr = AsList(Json.DeserializeObject(raw));
                if (arr != null)
                {
                    var tsvLines = new List<string>(arr.Count);
                    foreach (object item in arr)
                    {
                        var d = AsDict(item);
                        if (d == null) continue;
                        var c = new PawCreator
                        {
                            Id = Str(d, "id"),
                            Name = Str(d, "name"),
                            PublicId = Str(d, "public_id"),
                            Service = Str(d, "service").ToLowerInvariant(),
                            Indexed = Lng(d, "indexed"),
                            Updated = Lng(d, "updated"),
                            Favorited = Lng(d, "favorited"),
                            EverImported = BoolVal(d, "ever_imported", true)
                        };
                        list.Add(c);
                        tsvLines.Add(SanitizeTsv(c.Service) + "\t" + SanitizeTsv(c.Id) + "\t" + SanitizeTsv(c.Name) + "\t" + SanitizeTsv(c.PublicId)
                            + "\t" + c.Indexed.ToString(CultureInfo.InvariantCulture)
                            + "\t" + c.Updated.ToString(CultureInfo.InvariantCulture)
                            + "\t" + c.Favorited.ToString(CultureInfo.InvariantCulture));
                    }
                    try
                    {
                        AtomicWriteAllLines(PawCreatorsTsvFile, tsvLines.ToArray(), new UTF8Encoding(false));
                        // Compact TSV supersedes the raw 15+ MB JSON cache; reclaim disk immediately.
                        if (File.Exists(PawCreatorsCacheFile)) try { File.Delete(PawCreatorsCacheFile); } catch { }
                    }
                    catch { }
                }
            }
            catch (Exception ex)
            {
                err = "Failed to read creators cache: " + ex.Message;
            }
            return list;
        }

        private static Dictionary<string, string> LoadPawCreatorNameMapIfCached()
        {
            var map = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            try
            {
                if (File.Exists(PawCreatorsTsvFile))
                {
                    foreach (string line in File.ReadLines(PawCreatorsTsvFile, Encoding.UTF8))
                    {
                        if (string.IsNullOrEmpty(line)) continue;
                        int t1 = line.IndexOf('\t');
                        if (t1 <= 0) continue;
                        int t2 = line.IndexOf('\t', t1 + 1);
                        if (t2 <= t1) continue;
                        int t3 = line.IndexOf('\t', t2 + 1);
                        if (t3 <= t2) continue;
                        string name = line.Substring(t2 + 1, t3 - t2 - 1);
                        if (!string.IsNullOrEmpty(name))
                            map[line.Substring(0, t1) + ":" + line.Substring(t1 + 1, t2 - t1 - 1)] = name;
                    }
                    return map;
                }
                if (!File.Exists(PawCreatorsCacheFile))
                    return map;
                string err;
                var list = EnsurePawCreators(false, out err);
                foreach (var c in list)
                {
                    if (!string.IsNullOrEmpty(c.Service) && !string.IsNullOrEmpty(c.Id) && !string.IsNullOrEmpty(c.Name))
                        map[c.Service + ":" + c.Id] = c.Name;
                }
            }
            catch { }
            return map;
        }

        private static Dictionary<string, object> SerializePawCreator(PawCreator c)
        {
            return new Dictionary<string, object>
            {
                { "key", c.Service + ":" + c.Id },
                { "id", c.Id },
                { "name", string.IsNullOrEmpty(c.Name) ? c.Id : c.Name },
                { "publicId", c.PublicId ?? "" },
                { "service", c.Service },
                { "indexed", c.Indexed },
                { "updated", c.Updated },
                { "favorited", c.Favorited },
                { "iconUrl", PAW_BASE + "/icons/" + c.Service + "/" + c.Id },
                { "bannerUrl", PAW_BASE + "/banners/" + c.Service + "/" + c.Id },
                { "profileUrl", PAW_BASE + "/" + c.Service + "/user/" + c.Id }
            };
        }

        private static string PawThumbFromPath(string path)
        {
            if (string.IsNullOrEmpty(path)) return "";
            string p = path.StartsWith("/") ? path : ("/" + path);
            string kind = MediaKindFromName(p);
            if (kind == "image" || kind == "gif")
                return PAW_IMG + "/thumbnail/data" + p;
            return "";
        }

        private static string PawFullFromObj(IDictionary<string, object> fileObj)
        {
            if (fileObj == null) return "";
            string path = Str(fileObj, "path");
            if (string.IsNullOrEmpty(path)) return "";
            bool previewOnly = BoolVal(fileObj, "preview_only", false);
            string srv = Str(fileObj, "server").TrimEnd('/');
            if (previewOnly || string.IsNullOrEmpty(srv))
                return PawThumbFromPath(path);
            string p = path.StartsWith("/") ? path : ("/" + path);
            return srv + "/data" + p;
        }

        private static Dictionary<string, object> NormalizePawPost(IDictionary<string, object> d, Dictionary<string, string> creatorNames)
        {
            string id = Str(d, "id");
            string user = Str(d, "user");
            string service = Str(d, "service").ToLowerInvariant();
            string cKey = service + ":" + user;
            string creatorName = "";
            if (creatorNames != null) creatorNames.TryGetValue(cKey, out creatorName);
            if (string.IsNullOrEmpty(creatorName)) creatorName = user;

            var media = new List<Dictionary<string, object>>();
            var seenPaths = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

            var mainFile = AsDict(d.ContainsKey("file") ? d["file"] : null);
            if (mainFile != null && !string.IsNullOrEmpty(Str(mainFile, "path")))
            {
                string mp = Str(mainFile, "path");
                string mn = Str(mainFile, "name");
                if (string.IsNullOrEmpty(mn)) mn = Path.GetFileName(mp);
                if (seenPaths.Add(mp))
                {
                    string mk = MediaKindFromName(!string.IsNullOrEmpty(Path.GetExtension(mp)) ? mp : mn);
                    media.Add(new Dictionary<string, object>
                    {
                        { "name", mn },
                        { "path", mp },
                        { "kind", mk },
                        { "thumbUrl", PawThumbFromPath(mp) },
                        { "fullUrl", PawFullFromObj(mainFile) }
                    });
                }
            }

            var atts = AsList(d.ContainsKey("attachments") ? d["attachments"] : null);
            if (atts != null)
            {
                foreach (object ao in atts)
                {
                    var ad = AsDict(ao);
                    if (ad == null) continue;
                    string ap = Str(ad, "path");
                    if (string.IsNullOrEmpty(ap) || !seenPaths.Add(ap)) continue;
                    string an = Str(ad, "name");
                    if (string.IsNullOrEmpty(an)) an = Path.GetFileName(ap);
                    string ak = MediaKindFromName(!string.IsNullOrEmpty(Path.GetExtension(ap)) ? ap : an);
                    media.Add(new Dictionary<string, object>
                    {
                        { "name", an },
                        { "path", ap },
                        { "kind", ak },
                        { "thumbUrl", PawThumbFromPath(ap) },
                        { "fullUrl", PawFullFromObj(ad) }
                    });
                }
            }

            string thumbUrl = "";
            string fullUrl = "";
            int imageCount = 0;
            int videoCount = 0;
            int audioCount = 0;
            int fileCount = 0;
            foreach (var m in media)
            {
                string mk = Convert.ToString(m["kind"]);
                if (mk == "image" || mk == "gif")
                {
                    imageCount++;
                    if (string.IsNullOrEmpty(thumbUrl)) thumbUrl = Convert.ToString(m["thumbUrl"]);
                    if (string.IsNullOrEmpty(fullUrl)) fullUrl = Convert.ToString(m["fullUrl"]);
                }
                else if (mk == "video") videoCount++;
                else if (mk == "audio") audioCount++;
                else fileCount++;
            }
            if (string.IsNullOrEmpty(fullUrl) && media.Count > 0)
                fullUrl = Convert.ToString(media[0]["fullUrl"]);

            string contentHtml = d.ContainsKey("content") ? Str(d, "content") : Str(d, "substring");
            string contentText = StripHtml(contentHtml);
            var tagsList = new List<string>();
            object rawTagsObj = d.ContainsKey("tags") ? d["tags"] : null;
            var rawTags = AsList(rawTagsObj);
            if (rawTags != null)
            {
                foreach (object t in rawTags)
                {
                    string ts = Convert.ToString(t, CultureInfo.InvariantCulture);
                    if (!string.IsNullOrEmpty(ts)) tagsList.Add(ts.Trim());
                }
            }
            else if (rawTagsObj is string)
            {
                // Pawchive post detail API returns Postgres array string e.g. "{tag1,tag2,\"multi word\"}"
                string pg = ((string)rawTagsObj).Trim();
                if (pg.StartsWith("{") && pg.EndsWith("}"))
                    pg = pg.Substring(1, pg.Length - 2);
                if (!string.IsNullOrEmpty(pg))
                {
                    foreach (Match tm in Regex.Matches(pg, @"""([^""]+)""|([^,]+)"))
                    {
                        string ts = (tm.Groups[1].Success ? tm.Groups[1].Value : tm.Groups[2].Value).Trim();
                        if (!string.IsNullOrEmpty(ts)) tagsList.Add(ts);
                    }
                }
            }

            return new Dictionary<string, object>
            {
                { "key", cKey + ":" + id },
                { "id", id },
                { "user", user },
                { "service", service },
                { "creatorKey", cKey },
                { "creatorName", creatorName },
                { "creatorIconUrl", PAW_BASE + "/icons/" + service + "/" + user },
                { "title", string.IsNullOrEmpty(Str(d, "title")) ? ("Post #" + id) : Str(d, "title") },
                { "contentText", contentText },
                { "links", ExtractHtmlLinks(contentHtml) },
                { "published", Str(d, "published") },
                { "added", Str(d, "added") },
                { "edited", Str(d, "edited") },
                { "thumbUrl", thumbUrl },
                { "fullUrl", fullUrl },
                { "attachmentCount", media.Count },
                { "imageCount", imageCount },
                { "videoCount", videoCount },
                { "audioCount", audioCount },
                { "fileCount", fileCount },
                { "media", media },
                { "tags", tagsList },
                { "next", Str(d, "next") },
                { "prev", Str(d, "prev") },
                { "url", PAW_BASE + "/" + service + "/user/" + user + "/post/" + id }
            };
        }

        private static List<Dictionary<string, object>> ParsePawHtmlPostCards(string html, Dictionary<string, string> creatorNames, HashSet<string> hiddenCreators)
        {
            var outList = new List<Dictionary<string, object>>();
            if (string.IsNullOrEmpty(html)) return outList;

            foreach (Match m in Regex.Matches(html, @"<article\b([^>]*)>([\s\S]*?)</article>", RegexOptions.IgnoreCase))
            {
                string attrs = m.Groups[1].Value;
                string inner = m.Groups[2].Value;

                string id = Regex.Match(attrs, @"data-id=""([^""]+)""").Groups[1].Value;
                string svc = Regex.Match(attrs, @"data-service=""([^""]+)""").Groups[1].Value.ToLowerInvariant();
                string usr = Regex.Match(attrs, @"data-user=""([^""]+)""").Groups[1].Value;
                if (string.IsNullOrEmpty(id) || string.IsNullOrEmpty(svc) || string.IsNullOrEmpty(usr))
                    continue;

                string cKey = svc + ":" + usr;
                if (hiddenCreators != null && hiddenCreators.Contains(cKey))
                    continue;

                string title = HtmlDecode(Regex.Match(inner, @"<header[^>]*class=""[^""]*post-card__header[^""]*""[^>]*>([\s\S]*?)</header>", RegexOptions.IgnoreCase).Groups[1].Value);
                title = Regex.Replace(title, @"\s+", " ").Trim();
                if (string.IsNullOrEmpty(title)) title = "Post #" + id;

                string thumb = HtmlDecode(Regex.Match(inner, @"<img[^>]*class=""[^""]*post-card__image[^""]*""[^>]*src=""([^""]+)""", RegexOptions.IgnoreCase).Groups[1].Value);
                if (thumb.StartsWith("/")) thumb = PAW_BASE + thumb;

                string pub = Regex.Match(inner, @"datetime=""([^""]+)""").Groups[1].Value.Trim();
                int attCnt = 0;
                var attM = Regex.Match(inner, @"(\d+)\s+attachment", RegexOptions.IgnoreCase);
                if (attM.Success) int.TryParse(attM.Groups[1].Value, out attCnt);
                int favCnt = 0;
                var favM = Regex.Match(inner, @"(\d+)\s+favorite", RegexOptions.IgnoreCase);
                if (favM.Success) int.TryParse(favM.Groups[1].Value, out favCnt);

                string creatorName = "";
                if (creatorNames != null) creatorNames.TryGetValue(cKey, out creatorName);
                if (string.IsNullOrEmpty(creatorName)) creatorName = usr;

                outList.Add(new Dictionary<string, object>
                {
                    { "key", cKey + ":" + id },
                    { "id", id },
                    { "user", usr },
                    { "service", svc },
                    { "creatorKey", cKey },
                    { "creatorName", creatorName },
                    { "creatorIconUrl", PAW_BASE + "/icons/" + svc + "/" + usr },
                    { "title", title },
                    { "contentText", "" },
                    { "published", pub },
                    { "thumbUrl", thumb },
                    { "fullUrl", thumb },
                    { "attachmentCount", Math.Max(attCnt, string.IsNullOrEmpty(thumb) ? 0 : 1) },
                    { "favorites", favCnt },
                    { "url", PAW_BASE + "/" + svc + "/user/" + usr + "/post/" + id }
                });
            }
            return outList;
        }

        // ── Pawchive Commands ──

        private static List<Dictionary<string, object>> FetchPawAccountFavorites(string cookie, string favType, Dictionary<string, string> creatorNames, out int statusCode, out string err)
        {
            statusCode = 0;
            err = "";
            var list = new List<Dictionary<string, object>>();
            var r = SendHttp("GET", PAW_BASE + "/api/v1/account/favorites?type=" + Uri.EscapeDataString(favType), cookieHeader: cookie, allowRedirect: false);
            statusCode = r.StatusCode;
            if (r.StatusCode != 200)
            {
                err = r.StatusCode == 401 || r.StatusCode == 302 ? "Not logged in or session expired" : (r.Error ?? ("HTTP " + r.StatusCode));
                return list;
            }
            try
            {
                var arr = AsList(Json.DeserializeObject(r.Body));
                if (arr != null)
                {
                    foreach (object o in arr)
                    {
                        var d = AsDict(o);
                        if (d == null) continue;
                        if (favType == "artist")
                        {
                            string id = Str(d, "id");
                            string svc = Str(d, "service").ToLowerInvariant();
                            string name = Str(d, "name");
                            if (string.IsNullOrEmpty(name)) name = id;
                            list.Add(new Dictionary<string, object>
                            {
                                { "key", svc + ":" + id },
                                { "id", id },
                                { "name", name },
                                { "service", svc },
                                { "indexed", Str(d, "indexed") },
                                { "updated", Str(d, "updated") },
                                { "favedSeq", Lng(d, "faved_seq") },
                                { "iconUrl", PAW_BASE + "/icons/" + svc + "/" + id },
                                { "bannerUrl", PAW_BASE + "/banners/" + svc + "/" + id },
                                { "profileUrl", PAW_BASE + "/" + svc + "/user/" + id }
                            });
                        }
                        else
                        {
                            list.Add(NormalizePawPost(d, creatorNames));
                        }
                    }
                }
            }
            catch (Exception ex) { err = ex.Message; }
            return list;
        }

        private static string ExtractPawUsernameFromAccountPage(string cookie)
        {
            var r = SendHttp("GET", PAW_BASE + "/account", cookieHeader: cookie, allowRedirect: false);
            if (r.StatusCode == 200 && !string.IsNullOrEmpty(r.Body))
            {
                var m = Regex.Match(r.Body, @"Logged in as\s*(?:<[^>]+>)*([^<\r\n]+)", RegexOptions.IgnoreCase);
                if (m.Success) return HtmlDecode(m.Groups[1].Value).Trim();
                var m2 = Regex.Match(r.Body, @"<h1[^>]*>([^<]+)</h1>", RegexOptions.IgnoreCase);
                if (m2.Success)
                {
                    string h = HtmlDecode(m2.Groups[1].Value).Trim();
                    if (!string.IsNullOrEmpty(h) && !h.Equals("Account", StringComparison.OrdinalIgnoreCase))
                        return h;
                }
            }
            return "";
        }

        private static void RunPawLogin(string username, string password, string manualCookie)
        {
            string cookieStr = "";
            string effUser = (username ?? "").Trim();

            if (!string.IsNullOrEmpty(manualCookie))
            {
                cookieStr = NormalizeCookieHeader(manualCookie);
                if (string.IsNullOrEmpty(cookieStr))
                {
                    EmitError("Paste a valid Pawchive 'session' cookie value.");
                    return;
                }
            }
            else
            {
                if (string.IsNullOrWhiteSpace(effUser) || string.IsNullOrEmpty(password))
                {
                    EmitError("Enter your Pawchive username and password (or paste a session cookie).");
                    return;
                }
                string form = "username=" + Uri.EscapeDataString(effUser)
                    + "&password=" + Uri.EscapeDataString(password)
                    + "&location=" + Uri.EscapeDataString("/account");
                var r = SendHttp("POST", PAW_BASE + "/account/login", body: form, contentType: "application/x-www-form-urlencoded",
                    referer: PAW_BASE + "/account/login", allowRedirect: false);
                if (r.StatusCode == 0)
                {
                    EmitError("Cannot reach pawchive.pw (" + r.Error + ").");
                    return;
                }
                if (r.Location != null && r.Location.IndexOf("/account/login", StringComparison.OrdinalIgnoreCase) >= 0)
                {
                    EmitError("Invalid Pawchive username or password. Check your credentials or paste your browser session cookie.");
                    return;
                }
                var parts = new List<string>();
                if (r.SetCookies != null)
                {
                    foreach (string sc in r.SetCookies)
                    {
                        if (!string.IsNullOrEmpty(sc)) parts.Add(sc);
                    }
                }
                cookieStr = string.Join("; ", parts.ToArray());
                if (string.IsNullOrEmpty(cookieStr))
                {
                    EmitError("Pawchive login did not return a session cookie (HTTP " + r.StatusCode + "). Try pasting your browser 'session' cookie.");
                    return;
                }
            }

            var nameMap = LoadPawCreatorNameMapIfCached();
            int stA, stP;
            string errA, errP;
            var favCreators = FetchPawAccountFavorites(cookieStr, "artist", nameMap, out stA, out errA);
            if (stA != 200)
            {
                EmitError("Session verification failed (" + errA + "). Check your credentials or session cookie.");
                return;
            }
            var favPosts = FetchPawAccountFavorites(cookieStr, "post", nameMap, out stP, out errP);
            if (string.IsNullOrEmpty(effUser))
                effUser = ExtractPawUsernameFromAccountPage(cookieStr);
            if (string.IsNullOrEmpty(effUser))
                effUser = "Pawchive User";

            SavePawSession(effUser, cookieStr);
            Emit(new Dictionary<string, object>
            {
                { "ok", true },
                { "loggedIn", true },
                { "username", effUser },
                { "favCreators", favCreators },
                { "favPosts", favPosts }
            });
        }

        private static void RunPawStatus()
        {
            var sess = LoadPawSession();
            if (string.IsNullOrEmpty(sess.Cookie))
            {
                Emit(new Dictionary<string, object>
                {
                    { "ok", true },
                    { "loggedIn", false },
                    { "username", "" },
                    { "favCreators", new object[0] },
                    { "favPosts", new object[0] }
                });
                return;
            }
            var nameMap = LoadPawCreatorNameMapIfCached();
            int stA, stP;
            string errA, errP;
            var favCreators = FetchPawAccountFavorites(sess.Cookie, "artist", nameMap, out stA, out errA);
            if (stA != 200)
            {
                Emit(new Dictionary<string, object>
                {
                    { "ok", true },
                    { "loggedIn", false },
                    { "expired", stA == 401 || stA == 302 },
                    { "username", sess.Username },
                    { "error", errA },
                    { "favCreators", new object[0] },
                    { "favPosts", new object[0] }
                });
                return;
            }
            var favPosts = FetchPawAccountFavorites(sess.Cookie, "post", nameMap, out stP, out errP);
            Emit(new Dictionary<string, object>
            {
                { "ok", true },
                { "loggedIn", true },
                { "username", string.IsNullOrEmpty(sess.Username) ? "Pawchive User" : sess.Username },
                { "favCreators", favCreators },
                { "favPosts", favPosts }
            });
        }

        private static void RunPawPosts(string q, string tag, int offset, string serviceFilter, HashSet<string> hiddenCreators)
        {
            var nameMap = LoadPawCreatorNameMapIfCached();
            int stepOffset = Math.Max(0, (offset / 50) * 50);

            if (!string.IsNullOrWhiteSpace(tag))
            {
                string url = PAW_BASE + "/posts?tag=" + Uri.EscapeDataString(tag.Trim()) + "&o=" + stepOffset;
                if (!string.IsNullOrWhiteSpace(q))
                    url += "&q=" + Uri.EscapeDataString(q.Trim());
                var r = SendHttp("GET", url);
                if (r.StatusCode != 200) { EmitError(r.Error ?? ("HTTP " + r.StatusCode)); return; }
                var items = ParsePawHtmlPostCards(r.Body, nameMap, hiddenCreators);
                if (!string.IsNullOrWhiteSpace(serviceFilter))
                {
                    string sf = serviceFilter.Trim().ToLowerInvariant();
                    items = items.FindAll(x => Convert.ToString(x["service"]) == sf);
                }
                Emit(new Dictionary<string, object>
                {
                    { "ok", true },
                    { "offset", stepOffset },
                    { "hasMore", items.Count >= 20 || r.Body.IndexOf("o=" + (stepOffset + 50), StringComparison.OrdinalIgnoreCase) >= 0 },
                    { "items", items }
                });
                return;
            }

            string apiUrl = PAW_BASE + "/api/v1/posts?o=" + stepOffset;
            if (!string.IsNullOrWhiteSpace(q) && q.Trim().Length >= 3)
                apiUrl += "&q=" + Uri.EscapeDataString(q.Trim());
            var resp = SendHttp("GET", apiUrl);
            if (resp.StatusCode != 200) { EmitError(resp.Error ?? ("HTTP " + resp.StatusCode)); return; }

            var outItems = new List<Dictionary<string, object>>();
            int rawCount = 0;
            try
            {
                var arr = AsList(Json.DeserializeObject(resp.Body));
                if (arr != null)
                {
                    rawCount = arr.Count;
                    string sf = (serviceFilter ?? "").Trim().ToLowerInvariant();
                    string qLow = (!string.IsNullOrWhiteSpace(q) && q.Trim().Length < 3) ? q.Trim().ToLowerInvariant() : "";
                    foreach (object o in arr)
                    {
                        var d = AsDict(o);
                        if (d == null) continue;
                        string svc = Str(d, "service").ToLowerInvariant();
                        string usr = Str(d, "user");
                        if (hiddenCreators != null && hiddenCreators.Contains(svc + ":" + usr)) continue;
                        if (!string.IsNullOrEmpty(sf) && svc != sf) continue;
                        var norm = NormalizePawPost(d, nameMap);
                        if (!string.IsNullOrEmpty(qLow))
                        {
                            string blob = (Convert.ToString(norm["title"]) + " " + Convert.ToString(norm["creatorName"])).ToLowerInvariant();
                            if (!blob.Contains(qLow)) continue;
                        }
                        outItems.Add(norm);
                    }
                }
            }
            catch (Exception ex) { EmitError("Parse error: " + ex.Message); return; }

            Emit(new Dictionary<string, object>
            {
                { "ok", true },
                { "offset", stepOffset },
                { "hasMore", rawCount >= 50 },
                { "items", outItems }
            });
        }

        private static void RunPawPopular(string period, string date, int offset, HashSet<string> hiddenCreators)
        {
            var nameMap = LoadPawCreatorNameMapIfCached();
            int stepOffset = Math.Max(0, (offset / 50) * 50);
            string effPeriod = string.IsNullOrWhiteSpace(period) ? "recent" : period.Trim().ToLowerInvariant();
            var qs = new List<string>();
            if (effPeriod != "recent")
                qs.Add("period=" + Uri.EscapeDataString(effPeriod));
            if (!string.IsNullOrWhiteSpace(date) && effPeriod != "recent")
                qs.Add("date=" + Uri.EscapeDataString(date.Trim()));
            if (stepOffset > 0)
                qs.Add("o=" + stepOffset);
            string url = PAW_BASE + "/posts/popular" + (qs.Count > 0 ? ("?" + string.Join("&", qs.ToArray())) : "");
            var r = SendHttp("GET", url);
            if (r.StatusCode != 200) { EmitError(r.Error ?? ("HTTP " + r.StatusCode)); return; }
            var items = ParsePawHtmlPostCards(r.Body, nameMap, hiddenCreators);

            // Extract exact server-provided prevDate / nextDate / display label from Pawchive's paginator-dates HTML
            string prevDate = "";
            string nextDate = "";
            string dateLabel = "";
            try
            {
                var h1m = Regex.Match(r.Body, @"<h1[^>]*>[\s\S]*?<span[^>]*>([\s\S]*?)</span>", RegexOptions.IgnoreCase);
                if (h1m.Success)
                    dateLabel = Regex.Replace(HtmlDecode(h1m.Groups[1].Value), @"\s+", " ").Trim();

                string blockId = effPeriod == "day" ? "daily" : effPeriod == "week" ? "weekly" : effPeriod == "month" ? "monthly" : "";
                if (!string.IsNullOrEmpty(blockId))
                {
                    var bm = Regex.Match(r.Body, @"<div\s+id=""" + blockId + @"""[^>]*>([\s\S]*?)</div>", RegexOptions.IgnoreCase);
                    if (bm.Success)
                    {
                        string blk = bm.Groups[1].Value;
                        var pm = Regex.Match(blk, @"<a\s+href=""([^""]*date=(\d{4}-\d{2}-\d{2})[^""]*)""[^>]*>[^<]*prev", RegexOptions.IgnoreCase);
                        if (pm.Success) prevDate = pm.Groups[2].Value;
                        var nm = Regex.Match(blk, @"<a\s+href=""([^""]*date=(\d{4}-\d{2}-\d{2})[^""]*)""[^>]*>[^<]*next", RegexOptions.IgnoreCase);
                        if (nm.Success) nextDate = nm.Groups[2].Value;
                    }
                }
            }
            catch { }

            string resolvedDate = (date ?? "").Trim();
            try
            {
                if (string.IsNullOrEmpty(resolvedDate) && effPeriod != "recent")
                {
                    var dm1 = Regex.Match(r.Body, @"href=""[^""]*o=\d+(?:&amp;|&)date=(\d{4}-\d{2}-\d{2})[^""]*""", RegexOptions.IgnoreCase);
                    if (dm1.Success) resolvedDate = dm1.Groups[1].Value;
                    else
                    {
                        var dm2 = Regex.Match(r.Body, @"href=""[^""]*date=(\d{4}-\d{2}-\d{2})(?:&amp;|&)o=\d+[^""]*""", RegexOptions.IgnoreCase);
                        if (dm2.Success) resolvedDate = dm2.Groups[1].Value;
                    }
                }
            }
            catch { }

            Emit(new Dictionary<string, object>
            {
                { "ok", true },
                { "period", effPeriod },
                { "date", date ?? "" },
                { "resolvedDate", resolvedDate },
                { "prevDate", prevDate },
                { "nextDate", nextDate },
                { "dateLabel", dateLabel },
                { "offset", stepOffset },
                { "hasMore", items.Count > 0 && r.Body.IndexOf("o=" + (stepOffset + 50), StringComparison.OrdinalIgnoreCase) >= 0 },
                { "items", items }
            });
        }

        private static void RunPawTags(string q, int limit)
        {
            var tags = new List<Dictionary<string, object>>();
            bool needFetch = !File.Exists(PawTagsCacheFile);
            if (!needFetch)
            {
                try { if ((DateTime.UtcNow - File.GetLastWriteTimeUtc(PawTagsCacheFile)).TotalHours > 2) needFetch = true; }
                catch { needFetch = true; }
            }
            if (needFetch)
            {
                var r = SendHttp("GET", PAW_BASE + "/posts/tags");
                if (r.StatusCode == 200 && !string.IsNullOrEmpty(r.Body))
                {
                    var parsed = new List<Dictionary<string, object>>();
                    foreach (Match m in Regex.Matches(r.Body, @"href=""/posts\?tag=([^""]+)""[^>]*>\s*<span>([\s\S]*?)</span>\s*<span>(\d+)</span>", RegexOptions.IgnoreCase))
                    {
                        string t = HtmlDecode(m.Groups[2].Value).Trim();
                        int cnt = 0;
                        int.TryParse(m.Groups[3].Value, out cnt);
                        if (!string.IsNullOrEmpty(t))
                            parsed.Add(new Dictionary<string, object> { { "tag", t }, { "count", cnt } });
                    }
                    if (parsed.Count > 0)
                    {
                        try { AtomicWriteAllText(PawTagsCacheFile, Json.Serialize(parsed), new UTF8Encoding(false)); } catch { }
                    }
                }
            }

            try
            {
                if (File.Exists(PawTagsCacheFile))
                {
                    var arr = AsList(Json.DeserializeObject(File.ReadAllText(PawTagsCacheFile, Encoding.UTF8)));
                    string qLow = (q ?? "").Trim().ToLowerInvariant();
                    if (arr != null)
                    {
                        foreach (object o in arr)
                        {
                            var d = AsDict(o);
                            if (d == null) continue;
                            string t = Str(d, "tag");
                            if (!string.IsNullOrEmpty(qLow) && t.ToLowerInvariant().IndexOf(qLow, StringComparison.Ordinal) < 0)
                                continue;
                            tags.Add(new Dictionary<string, object> { { "tag", t }, { "count", Lng(d, "count") } });
                            if (tags.Count >= limit) break;
                        }
                    }
                }
            }
            catch { }

            Emit(new Dictionary<string, object> { { "ok", true }, { "items", tags } });
        }

        private static void RunPawCreators(string q, string service, string sort, string order, int page, int limit, bool refresh, HashSet<string> hiddenCreators, HashSet<string> onlyKeys)
        {
            string err;
            var all = EnsurePawCreators(refresh, out err);
            if (!string.IsNullOrEmpty(err) && all.Count == 0)
            {
                EmitError(err);
                return;
            }

            string qLow = (q ?? "").Trim().ToLowerInvariant();
            string svcLow = (service ?? "").Trim().ToLowerInvariant();
            var filtered = new List<PawCreator>();
            foreach (var c in all)
            {
                string key = c.Service + ":" + c.Id;
                if (onlyKeys != null && onlyKeys.Count > 0)
                {
                    if (!onlyKeys.Contains(key)) continue;
                }
                else if (hiddenCreators != null && hiddenCreators.Contains(key))
                {
                    continue;
                }
                if (!string.IsNullOrEmpty(svcLow) && c.Service != svcLow) continue;
                if (!string.IsNullOrEmpty(qLow))
                {
                    if ((c.Name ?? "").ToLowerInvariant().IndexOf(qLow, StringComparison.Ordinal) < 0
                        && (c.Id ?? "").ToLowerInvariant().IndexOf(qLow, StringComparison.Ordinal) < 0
                        && (c.PublicId ?? "").ToLowerInvariant().IndexOf(qLow, StringComparison.Ordinal) < 0)
                        continue;
                }
                filtered.Add(c);
            }

            bool asc = string.Equals(order, "asc", StringComparison.OrdinalIgnoreCase);
            string sKey = (sort ?? "favorited").ToLowerInvariant();
            filtered.Sort((a, b) =>
            {
                int cmp;
                if (sKey == "updated") cmp = b.Updated.CompareTo(a.Updated);
                else if (sKey == "indexed") cmp = b.Indexed.CompareTo(a.Indexed);
                else if (sKey == "name") cmp = string.Compare(a.Name ?? "", b.Name ?? "", StringComparison.OrdinalIgnoreCase);
                else if (sKey == "service") cmp = string.Compare(a.Service ?? "", b.Service ?? "", StringComparison.OrdinalIgnoreCase);
                else cmp = b.Favorited.CompareTo(a.Favorited);
                if (asc && sKey != "name" && sKey != "service") cmp = -cmp;
                else if (!asc && (sKey == "name" || sKey == "service")) cmp = -cmp;
                if (cmp == 0) cmp = b.Favorited.CompareTo(a.Favorited);
                return cmp;
            });

            int total = filtered.Count;
            int effPage = Math.Max(1, page);
            int effLimit = Math.Max(1, Math.Min(100, limit));
            int start = (effPage - 1) * effLimit;
            int end = Math.Min(total, start + effLimit);
            var outItems = new List<Dictionary<string, object>>();
            for (int i = start; i < end; i++)
                outItems.Add(SerializePawCreator(filtered[i]));

            Emit(new Dictionary<string, object>
            {
                { "ok", true },
                { "page", effPage },
                { "total", total },
                { "totalIndexed", all.Count },
                { "hasMore", end < total },
                { "items", outItems }
            });
        }

        private static void RunPawCreatorProfile(string service, string creatorId)
        {
            string svc = (service ?? "").Trim().ToLowerInvariant();
            string cid = (creatorId ?? "").Trim();
            if (string.IsNullOrEmpty(svc) || string.IsNullOrEmpty(cid))
            {
                EmitError("Missing service or creator ID.");
                return;
            }
            string baseP = PAW_BASE + "/api/v1/" + Uri.EscapeDataString(svc) + "/user/" + Uri.EscapeDataString(cid);
            var rProf = SendHttp("GET", baseP + "/profile");
            if (rProf.StatusCode != 200) { EmitError(rProf.Error ?? "Creator not found."); return; }
            var prof = AsDict(Json.DeserializeObject(rProf.Body)) ?? new Dictionary<string, object>();

            var tags = new List<Dictionary<string, object>>();
            var rTags = SendHttp("GET", baseP + "/tags", timeoutMs: 10000);
            if (rTags.StatusCode == 200)
            {
                try
                {
                    var arr = AsList(Json.DeserializeObject(rTags.Body));
                    if (arr != null)
                    {
                        foreach (object o in arr)
                        {
                            var d = AsDict(o);
                            if (d != null && !string.IsNullOrEmpty(Str(d, "tag")))
                                tags.Add(new Dictionary<string, object> { { "tag", Str(d, "tag") }, { "count", Lng(d, "post_count") } });
                        }
                    }
                }
                catch { }
            }

            var links = new List<Dictionary<string, object>>();
            var rLinks = SendHttp("GET", baseP + "/links", timeoutMs: 10000);
            if (rLinks.StatusCode == 200)
            {
                try
                {
                    var arr = AsList(Json.DeserializeObject(rLinks.Body));
                    if (arr != null)
                    {
                        foreach (object o in arr)
                        {
                            var d = AsDict(o);
                            if (d == null) continue;
                            string ls = Str(d, "service").ToLowerInvariant();
                            string li = Str(d, "id");
                            links.Add(new Dictionary<string, object>
                            {
                                { "key", ls + ":" + li },
                                { "id", li },
                                { "service", ls },
                                { "name", Str(d, "name", li) },
                                { "iconUrl", PAW_BASE + "/icons/" + ls + "/" + li }
                            });
                        }
                    }
                }
                catch { }
            }

            var announcements = new List<Dictionary<string, object>>();
            var rAnn = SendHttp("GET", baseP + "/announcements", timeoutMs: 10000);
            if (rAnn.StatusCode == 200)
            {
                try
                {
                    var arr = AsList(Json.DeserializeObject(rAnn.Body));
                    if (arr != null)
                    {
                        foreach (object o in arr)
                        {
                            var d = AsDict(o);
                            if (d == null) continue;
                            announcements.Add(new Dictionary<string, object>
                            {
                                { "content", StripHtml(Str(d, "content")) },
                                { "added", Str(d, "added") }
                            });
                        }
                    }
                }
                catch { }
            }

            var fancards = new List<Dictionary<string, object>>();
            if (svc == "fanbox")
            {
                var rFc = SendHttp("GET", baseP + "/fancards", timeoutMs: 10000);
                if (rFc.StatusCode == 200)
                {
                    try
                    {
                        var arr = AsList(Json.DeserializeObject(rFc.Body));
                        if (arr != null)
                        {
                            foreach (object o in arr)
                            {
                                var d = AsDict(o);
                                if (d == null) continue;
                                string h = Str(d, "hash");
                                string ext = Str(d, "ext", ".jpg");
                                if (h.Length >= 4)
                                {
                                    string path = "/" + h.Substring(0, 2) + "/" + h.Substring(2, 2) + "/" + h + ext;
                                    fancards.Add(new Dictionary<string, object>
                                    {
                                        { "id", Str(d, "id") },
                                        { "added", Str(d, "added") },
                                        { "thumbUrl", PAW_IMG + "/thumbnail/data" + path },
                                        { "fullUrl", "https://n1.pawchive.pw/data" + path }
                                    });
                                }
                            }
                        }
                    }
                    catch { }
                }
            }

            Emit(new Dictionary<string, object>
            {
                { "ok", true },
                { "profile", new Dictionary<string, object>
                    {
                        { "key", svc + ":" + cid },
                        { "id", cid },
                        { "service", svc },
                        { "name", Str(prof, "name", cid) },
                        { "publicId", Str(prof, "public_id") },
                        { "indexed", Str(prof, "indexed") },
                        { "updated", Str(prof, "updated") },
                        { "iconUrl", PAW_BASE + "/icons/" + svc + "/" + cid },
                        { "bannerUrl", PAW_BASE + "/banners/" + svc + "/" + cid },
                        { "profileUrl", PAW_BASE + "/" + svc + "/user/" + cid }
                    }
                },
                { "tags", tags },
                { "links", links },
                { "announcements", announcements },
                { "fancards", fancards }
            });
        }

        private static void RunPawCreatorPosts(string service, string creatorId, string q, string tag, int offset)
        {
            string svc = (service ?? "").Trim().ToLowerInvariant();
            string cid = (creatorId ?? "").Trim();
            int stepOffset = Math.Max(0, (offset / 50) * 50);
            var qs = new List<string> { "o=" + stepOffset };
            if (!string.IsNullOrWhiteSpace(tag))
                qs.Add("tag=" + Uri.EscapeDataString(tag.Trim()));
            else if (!string.IsNullOrWhiteSpace(q) && q.Trim().Length >= 3)
                qs.Add("q=" + Uri.EscapeDataString(q.Trim()));

            string url = PAW_BASE + "/api/v1/" + Uri.EscapeDataString(svc) + "/user/" + Uri.EscapeDataString(cid) + "?" + string.Join("&", qs.ToArray());
            var r = SendHttp("GET", url, timeoutMs: 25000);
            if (r.StatusCode != 200) { EmitError(r.Error ?? ("HTTP " + r.StatusCode)); return; }

            var nameMap = LoadPawCreatorNameMapIfCached();
            var items = new List<Dictionary<string, object>>();
            int rawCount = 0;
            try
            {
                var arr = AsList(Json.DeserializeObject(r.Body));
                if (arr != null)
                {
                    rawCount = arr.Count;
                    string qLow = (string.IsNullOrWhiteSpace(tag) && !string.IsNullOrWhiteSpace(q) && q.Trim().Length < 3) ? q.Trim().ToLowerInvariant() : "";
                    foreach (object o in arr)
                    {
                        var d = AsDict(o);
                        if (d == null) continue;
                        var norm = NormalizePawPost(d, nameMap);
                        if (!string.IsNullOrEmpty(qLow) && Convert.ToString(norm["title"]).ToLowerInvariant().IndexOf(qLow, StringComparison.Ordinal) < 0)
                            continue;
                        items.Add(norm);
                    }
                }
            }
            catch (Exception ex) { EmitError("Parse error: " + ex.Message); return; }

            Emit(new Dictionary<string, object>
            {
                { "ok", true },
                { "offset", stepOffset },
                { "hasMore", rawCount >= 50 },
                { "items", items }
            });
        }

        private static void RunPawPostDetail(string service, string creatorId, string postId)
        {
            string svc = (service ?? "").Trim().ToLowerInvariant();
            string cid = (creatorId ?? "").Trim();
            string pid = (postId ?? "").Trim();
            string baseP = PAW_BASE + "/api/v1/" + Uri.EscapeDataString(svc) + "/user/" + Uri.EscapeDataString(cid) + "/post/" + Uri.EscapeDataString(pid);

            var r = SendHttp("GET", baseP);
            if (r.StatusCode != 200) { EmitError(r.Error ?? "Post not found."); return; }
            var d = AsDict(Json.DeserializeObject(r.Body));
            if (d == null) { EmitError("Invalid post response."); return; }

            var nameMap = LoadPawCreatorNameMapIfCached();
            var post = NormalizePawPost(d, nameMap);

            // Fetch comments (best-effort)
            var comments = new List<Dictionary<string, object>>();
            var rc = SendHttp("GET", baseP + "/comments", timeoutMs: 8000);
            if (rc.StatusCode == 200)
            {
                try
                {
                    var arr = AsList(Json.DeserializeObject(rc.Body));
                    if (arr != null)
                    {
                        foreach (object o in arr)
                        {
                            var cd = AsDict(o);
                            if (cd == null) continue;
                            comments.Add(new Dictionary<string, object>
                            {
                                { "id", Str(cd, "id") },
                                { "commenter", Str(cd, "commenter_name", Str(cd, "commenter")) },
                                { "content", StripHtml(Str(cd, "content")) },
                                { "published", Str(cd, "published") }
                            });
                            if (comments.Count >= 60) break;
                        }
                    }
                }
                catch { }
            }

            // Fetch revisions count (best-effort)
            int revCount = 0;
            var rr = SendHttp("GET", baseP + "/revisions", timeoutMs: 8000);
            if (rr.StatusCode == 200)
            {
                try
                {
                    var arr = AsList(Json.DeserializeObject(rr.Body));
                    if (arr != null) revCount = arr.Count;
                }
                catch { }
            }

            post["comments"] = comments;
            post["revisionCount"] = revCount;
            Emit(new Dictionary<string, object> { { "ok", true }, { "post", post } });
        }

        private static void RunPawFavAction(string kind, string service, string creatorId, string postId, string action)
        {
            var sess = LoadPawSession();
            if (string.IsNullOrEmpty(sess.Cookie))
            {
                EmitError("Sign in to your Pawchive account in Settings to sync favorites.", true);
                return;
            }
            string svc = (service ?? "").Trim().ToLowerInvariant();
            string cid = (creatorId ?? "").Trim();
            string method = string.Equals(action, "remove", StringComparison.OrdinalIgnoreCase) ? "DELETE" : "POST";
            string url = kind == "creator"
                ? PAW_BASE + "/api/v1/favorites/creator/" + Uri.EscapeDataString(svc) + "/" + Uri.EscapeDataString(cid)
                : PAW_BASE + "/api/v1/favorites/post/" + Uri.EscapeDataString(svc) + "/" + Uri.EscapeDataString(cid) + "/" + Uri.EscapeDataString((postId ?? "").Trim());

            var r = SendHttp(method, url, cookieHeader: sess.Cookie, allowRedirect: false);
            if (r.StatusCode == 401 || r.StatusCode == 302)
            {
                EmitError("Pawchive session expired — please sign in again in Settings.", true);
                return;
            }
            if (r.StatusCode >= 200 && r.StatusCode < 300)
            {
                Emit(new Dictionary<string, object>
                {
                    { "ok", true },
                    { "synced", true },
                    { "favorited", method == "POST" },
                    { "kind", kind },
                    { "service", svc },
                    { "creatorId", cid },
                    { "postId", postId ?? "" }
                });
                return;
            }
            EmitError(r.Error ?? ("HTTP " + r.StatusCode));
        }

        private static void RunPawRandom(string kind)
        {
            string url = kind == "creator" ? (PAW_BASE + "/artists/random") : (PAW_BASE + "/posts/random");
            var r = SendHttp("GET", url, allowRedirect: false);
            string loc = r.Location ?? "";
            if (string.IsNullOrEmpty(loc)) { EmitError("Random lookup did not return a target."); return; }

            var mp = Regex.Match(loc, @"/([^/]+)/user/([^/]+)/post/([^/?#]+)");
            if (mp.Success)
            {
                Emit(new Dictionary<string, object>
                {
                    { "ok", true },
                    { "kind", "post" },
                    { "service", mp.Groups[1].Value.ToLowerInvariant() },
                    { "creatorId", mp.Groups[2].Value },
                    { "postId", mp.Groups[3].Value }
                });
                return;
            }
            var mc = Regex.Match(loc, @"/([^/]+)/user/([^/?#]+)");
            if (mc.Success)
            {
                Emit(new Dictionary<string, object>
                {
                    { "ok", true },
                    { "kind", "creator" },
                    { "service", mc.Groups[1].Value.ToLowerInvariant() },
                    { "creatorId", mc.Groups[2].Value }
                });
                return;
            }
            EmitError("Unexpected random redirect: " + loc);
        }

        private static void RunPawHashLookup(string hashArg, string filePath)
        {
            string hash = (hashArg ?? "").Trim().ToLowerInvariant();
            if (string.IsNullOrEmpty(hash) && !string.IsNullOrEmpty(filePath) && File.Exists(filePath))
            {
                using (var sha = SHA256.Create())
                using (var fs = File.OpenRead(filePath))
                {
                    byte[] digest = sha.ComputeHash(fs);
                    var sb = new StringBuilder(64);
                    foreach (byte b in digest) sb.AppendFormat("{0:x2}", b);
                    hash = sb.ToString();
                }
            }
            if (hash.Length != 64)
            {
                EmitError("Provide a valid 64-character SHA-256 hash or select a file.");
                return;
            }
            var r = SendHttp("GET", PAW_BASE + "/api/v1/search_hash/" + hash);
            if (r.StatusCode == 404)
            {
                Emit(new Dictionary<string, object> { { "ok", true }, { "hash", hash }, { "found", false }, { "items", new object[0] } });
                return;
            }
            if (r.StatusCode != 200) { EmitError(r.Error ?? ("HTTP " + r.StatusCode)); return; }
            var d = AsDict(Json.DeserializeObject(r.Body));
            var nameMap = LoadPawCreatorNameMapIfCached();
            var items = new List<Dictionary<string, object>>();
            if (d != null)
            {
                var posts = AsList(d.ContainsKey("posts") ? d["posts"] : null);
                if (posts != null)
                {
                    foreach (object o in posts)
                    {
                        var pd = AsDict(o);
                        if (pd != null) items.Add(NormalizePawPost(pd, nameMap));
                    }
                }
            }
            Emit(new Dictionary<string, object> { { "ok", true }, { "hash", hash }, { "found", items.Count > 0 }, { "items", items } });
        }

        // ── Danbooru Helpers & Commands ──

        private static HttpResp SendDanbooru(string method, string pathAndQuery, DbAuth auth, string body = null, string contentType = null)
        {
            string baseUrl = string.IsNullOrEmpty(auth.BaseUrl) ? DEFAULT_DB_BASE : auth.BaseUrl.TrimEnd('/');
            string url = baseUrl + (pathAndQuery.StartsWith("/") ? pathAndQuery : ("/" + pathAndQuery));
            return SendHttp(method, url, body: body, contentType: contentType,
                basicAuthUser: auth.Login, basicAuthPass: auth.ApiKey, proxyUrl: auth.Proxy,
                timeoutMs: 20000, useAutoDns: auth.AutoDns);
        }

        private static string[] SplitSpaceTags(string raw)
        {
            if (string.IsNullOrWhiteSpace(raw)) return new string[0];
            return raw.Split(new[] { ' ', '\t', '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries);
        }

        private static Dictionary<string, object> NormalizeDbPost(IDictionary<string, object> d, string baseUrl)
        {
            long id = Lng(d, "id");
            string fileUrl = Str(d, "file_url");
            string largeUrl = Str(d, "large_file_url");
            string previewUrl = Str(d, "preview_file_url");

            // Upgrade thumbnail to crisp 360x360 or 720x720 variant when media_asset.variants is present
            string crispThumb = previewUrl;
            string v720 = "";
            string v360 = "";
            var ma = AsDict(d.ContainsKey("media_asset") ? d["media_asset"] : null);
            if (ma != null)
            {
                var variants = AsList(ma.ContainsKey("variants") ? ma["variants"] : null);
                if (variants != null)
                {
                    foreach (object vo in variants)
                    {
                        var vd = AsDict(vo);
                        if (vd == null) continue;
                        string vt = Str(vd, "type");
                        string vu = Str(vd, "url");
                        if (string.IsNullOrEmpty(vu)) continue;
                        if (vt == "720x720") v720 = vu;
                        else if (vt == "360x360") v360 = vu;
                        else if (vt == "sample" && string.IsNullOrEmpty(largeUrl)) largeUrl = vu;
                        else if (vt == "original" && string.IsNullOrEmpty(fileUrl)) fileUrl = vu;
                    }
                }
            }
            if (!string.IsNullOrEmpty(v720)) crispThumb = v720;
            else if (!string.IsNullOrEmpty(v360)) crispThumb = v360;
            else if (string.IsNullOrEmpty(crispThumb)) crispThumb = !string.IsNullOrEmpty(largeUrl) ? largeUrl : fileUrl;

            string sampleUrl = !string.IsNullOrEmpty(largeUrl) ? largeUrl : (!string.IsNullOrEmpty(fileUrl) ? fileUrl : crispThumb);
            string origUrl = !string.IsNullOrEmpty(fileUrl) ? fileUrl : sampleUrl;
            string ext = Str(d, "file_ext").ToLowerInvariant();
            string mediaKind = (ext == "mp4" || ext == "webm" || ext == "zip") ? "video" : (ext == "gif" ? "gif" : "image");

            string[] artists = SplitSpaceTags(Str(d, "tag_string_artist"));
            string[] characters = SplitSpaceTags(Str(d, "tag_string_character"));
            string[] copyrights = SplitSpaceTags(Str(d, "tag_string_copyright"));
            string[] general = SplitSpaceTags(Str(d, "tag_string_general"));
            string[] meta = SplitSpaceTags(Str(d, "tag_string_meta"));

            long w = Lng(d, "image_width", 0);
            long h = Lng(d, "image_height", 0);

            return new Dictionary<string, object>
            {
                { "id", id.ToString(CultureInfo.InvariantCulture) },
                { "numId", id },
                { "rating", Str(d, "rating", "g") },
                { "score", Lng(d, "score") },
                { "upScore", Lng(d, "up_score") },
                { "downScore", Lng(d, "down_score") },
                { "favCount", Lng(d, "fav_count") },
                { "width", w },
                { "height", h },
                { "aspect", (w > 0 && h > 0) ? Math.Round((double)w / (double)h, 4) : 1.0 },
                { "fileExt", ext },
                { "fileSize", Lng(d, "file_size") },
                { "mediaKind", mediaKind },
                { "md5", Str(d, "md5") },
                { "source", Str(d, "source") },
                { "pixivId", Str(d, "pixiv_id") },
                { "parentId", Str(d, "parent_id") },
                { "hasChildren", BoolVal(d, "has_children") },
                { "createdAt", Str(d, "created_at") },
                { "thumbUrl", crispThumb },
                { "sampleUrl", sampleUrl },
                { "fileUrl", origUrl },
                { "tagString", Str(d, "tag_string") },
                { "artists", artists },
                { "characters", characters },
                { "copyrights", copyrights },
                { "general", general },
                { "meta", meta },
                { "url", baseUrl.TrimEnd('/') + "/posts/" + id }
            };
        }

        private static string FriendlyDbError(HttpResp r, DbAuth auth)
        {
            if (r.StatusCode == 401) return "Danbooru authentication failed — check your username and API key.";
            if (r.StatusCode == 403) return "Danbooru access denied (check account permissions or tag limit).";
            if (r.StatusCode == 422)
            {
                try
                {
                    var d = AsDict(Json.DeserializeObject(r.Body));
                    string msg = Str(d, "message");
                    if (!string.IsNullOrEmpty(msg)) return msg;
                }
                catch { }
                return "Danbooru query rejected (e.g., exceeded tag limit for account tier).";
            }
            if (r.StatusCode == 0)
                return "Cannot reach " + auth.BaseUrl + " (" + r.Error + "). " + (auth.AutoDns ? "Auto DNS (DoH) was attempted — check your internet connection or try a mirror in Settings." : "Enable Auto DNS (DoH) in Settings or configure a mirror/proxy.");
            return r.Error ?? ("HTTP " + r.StatusCode);
        }

        private static void RunDbLogin(string login, string apiKey, string baseUrl, string proxy)
        {
            var auth = LoadDbAuth();
            if (!string.IsNullOrWhiteSpace(baseUrl)) auth.BaseUrl = baseUrl.Trim().TrimEnd('/');
            if (proxy != null) auth.Proxy = proxy.Trim();
            auth.Login = (login ?? "").Trim();
            auth.ApiKey = (apiKey ?? "").Trim();

            if (string.IsNullOrEmpty(auth.Login) || string.IsNullOrEmpty(auth.ApiKey))
            {
                EmitError("Enter both your Danbooru username and API key (generate one at /profile).");
                return;
            }

            var r = SendDanbooru("GET", "/profile.json", auth);
            if (r.StatusCode != 200)
            {
                EmitError(FriendlyDbError(r, auth), r.StatusCode == 401);
                return;
            }
            var d = AsDict(Json.DeserializeObject(r.Body));
            if (d == null || Lng(d, "id") <= 0)
            {
                EmitError("Login did not return a valid Danbooru profile. Check your username and API key.", true);
                return;
            }
            auth.UserId = Lng(d, "id");
            SaveDbAuth(auth);

            Emit(new Dictionary<string, object>
            {
                { "ok", true },
                { "loggedIn", true },
                { "id", auth.UserId },
                { "name", Str(d, "name", auth.Login) },
                { "level", Lng(d, "level") },
                { "levelString", Str(d, "level_string", "Member") },
                { "favoriteCount", Lng(d, "favorite_count") },
                { "favoriteGroupCount", Lng(d, "favorite_group_count") },
                { "blacklistedTags", Str(d, "blacklisted_tags") },
                { "baseUrl", auth.BaseUrl },
                { "proxy", auth.Proxy },
                { "autoDns", auth.AutoDns }
            });
        }

        private static void RunDbStatus()
        {
            var auth = LoadDbAuth();
            if (string.IsNullOrEmpty(auth.Login) || string.IsNullOrEmpty(auth.ApiKey))
            {
                Emit(new Dictionary<string, object>
                {
                    { "ok", true },
                    { "loggedIn", false },
                    { "name", "" },
                    { "baseUrl", auth.BaseUrl },
                    { "proxy", auth.Proxy },
                    { "autoDns", auth.AutoDns },
                    { "blacklistedTags", "" }
                });
                return;
            }
            var r = SendDanbooru("GET", "/profile.json", auth);
            if (r.StatusCode != 200)
            {
                Emit(new Dictionary<string, object>
                {
                    { "ok", true },
                    { "loggedIn", false },
                    { "name", auth.Login },
                    { "baseUrl", auth.BaseUrl },
                    { "proxy", auth.Proxy },
                    { "autoDns", auth.AutoDns },
                    { "error", FriendlyDbError(r, auth) }
                });
                return;
            }
            var d = AsDict(Json.DeserializeObject(r.Body));
            bool valid = d != null && Lng(d, "id") > 0;
            if (valid)
            {
                auth.UserId = Lng(d, "id");
                SaveDbAuth(auth);
            }
            Emit(new Dictionary<string, object>
            {
                { "ok", true },
                { "loggedIn", valid },
                { "id", valid ? Lng(d, "id") : 0 },
                { "name", valid ? Str(d, "name", auth.Login) : auth.Login },
                { "level", valid ? Lng(d, "level") : 0 },
                { "levelString", valid ? Str(d, "level_string", "Member") : "" },
                { "favoriteCount", valid ? Lng(d, "favorite_count") : 0 },
                { "favoriteGroupCount", valid ? Lng(d, "favorite_group_count") : 0 },
                { "blacklistedTags", valid ? Str(d, "blacklisted_tags") : "" },
                { "baseUrl", auth.BaseUrl },
                { "proxy", auth.Proxy },
                { "autoDns", auth.AutoDns }
            });
        }

        private static void RunDbPosts(string tags, int page, int limit, bool randomMode)
        {
            var auth = LoadDbAuth();
            int effLimit = Math.Max(1, Math.Min(100, limit));
            int effPage = Math.Max(1, page);
            var qs = new List<string> { "limit=" + effLimit, "page=" + effPage };
            if (!string.IsNullOrWhiteSpace(tags))
                qs.Add("tags=" + Uri.EscapeDataString(tags.Trim()));
            if (randomMode)
                qs.Add("random=true");
            var r = SendDanbooru("GET", "/posts.json?" + string.Join("&", qs.ToArray()), auth);
            if (r.StatusCode != 200) { EmitError(FriendlyDbError(r, auth)); return; }

            var items = new List<Dictionary<string, object>>();
            int rawCount = 0;
            try
            {
                var arr = AsList(Json.DeserializeObject(r.Body));
                if (arr != null)
                {
                    rawCount = arr.Count;
                    foreach (object o in arr)
                    {
                        var d = AsDict(o);
                        if (d == null || Lng(d, "id") <= 0) continue;
                        // Skip deleted/banned posts with no media URLs
                        var norm = NormalizeDbPost(d, auth.BaseUrl);
                        if (string.IsNullOrEmpty(Convert.ToString(norm["thumbUrl"])) && string.IsNullOrEmpty(Convert.ToString(norm["fileUrl"])))
                            continue;
                        items.Add(norm);
                    }
                }
            }
            catch (Exception ex) { EmitError("Parse error: " + ex.Message); return; }

            Emit(new Dictionary<string, object>
            {
                { "ok", true },
                { "page", effPage },
                { "hasMore", rawCount >= effLimit },
                { "items", items }
            });
        }

        private static void RunDbPopular(string kind, string scale, string date, int page, int limit)
        {
            var auth = LoadDbAuth();
            string effKind = string.IsNullOrWhiteSpace(kind) ? "popular" : kind.Trim().ToLowerInvariant();
            string path = "/explore/posts/popular.json";
            if (effKind == "viewed") path = "/explore/posts/viewed.json";

            int effPage = Math.Max(1, page);
            int effLimit = Math.Max(1, Math.Min(100, limit));
            var qs = new List<string>();
            if (effKind != "viewed")
            {
                if (!string.IsNullOrWhiteSpace(scale))
                    qs.Add("scale=" + Uri.EscapeDataString(scale.Trim()));
                qs.Add("page=" + effPage);
                qs.Add("limit=" + effLimit);
            }
            if (!string.IsNullOrWhiteSpace(date))
                qs.Add("date=" + Uri.EscapeDataString(date.Trim()));
            if (qs.Count > 0) path += "?" + string.Join("&", qs.ToArray());

            var r = SendDanbooru("GET", path, auth);
            if (r.StatusCode != 200) { EmitError(FriendlyDbError(r, auth)); return; }

            var items = new List<Dictionary<string, object>>();
            int rawCount = 0;
            try
            {
                var arr = AsList(Json.DeserializeObject(r.Body));
                if (arr != null)
                {
                    rawCount = arr.Count;
                    foreach (object o in arr)
                    {
                        var d = AsDict(o);
                        if (d == null || Lng(d, "id") <= 0) continue;
                        var norm = NormalizeDbPost(d, auth.BaseUrl);
                        if (string.IsNullOrEmpty(Convert.ToString(norm["thumbUrl"])) && string.IsNullOrEmpty(Convert.ToString(norm["fileUrl"])))
                            continue;
                        items.Add(norm);
                    }
                }
            }
            catch (Exception ex) { EmitError("Parse error: " + ex.Message); return; }

            Emit(new Dictionary<string, object>
            {
                { "ok", true },
                { "kind", effKind },
                { "scale", string.IsNullOrEmpty(scale) ? "day" : scale },
                { "page", effPage },
                { "hasMore", effKind != "viewed" && rawCount >= effLimit },
                { "items", items }
            });
        }

        private static void RunDbPostDetail(string postId)
        {
            var auth = LoadDbAuth();
            string pid = (postId ?? "").Trim();
            var r = SendDanbooru("GET", "/posts/" + Uri.EscapeDataString(pid) + ".json", auth);
            if (r.StatusCode != 200) { EmitError(FriendlyDbError(r, auth)); return; }
            var d = AsDict(Json.DeserializeObject(r.Body));
            if (d == null) { EmitError("Post not found."); return; }
            var post = NormalizeDbPost(d, auth.BaseUrl);

            // Comments
            var comments = new List<Dictionary<string, object>>();
            var rc = SendDanbooru("GET", "/comments.json?search[post_id]=" + Uri.EscapeDataString(pid) + "&limit=30", auth);
            if (rc.StatusCode == 200)
            {
                try
                {
                    var arr = AsList(Json.DeserializeObject(rc.Body));
                    if (arr != null)
                    {
                        foreach (object o in arr)
                        {
                            var cd = AsDict(o);
                            if (cd == null || BoolVal(cd, "is_deleted")) continue;
                            comments.Add(new Dictionary<string, object>
                            {
                                { "id", Str(cd, "id") },
                                { "creatorId", Str(cd, "creator_id") },
                                { "body", Str(cd, "body") },
                                { "score", Lng(cd, "score") },
                                { "createdAt", Str(cd, "created_at") }
                            });
                        }
                    }
                }
                catch { }
            }

            // Pools containing this post
            var pools = new List<Dictionary<string, object>>();
            var rp = SendDanbooru("GET", "/pools.json?search[post_ids_include_all]=" + Uri.EscapeDataString(pid) + "&limit=10", auth);
            if (rp.StatusCode == 200)
            {
                try
                {
                    var arr = AsList(Json.DeserializeObject(rp.Body));
                    if (arr != null)
                    {
                        foreach (object o in arr)
                        {
                            var pd = AsDict(o);
                            if (pd == null) continue;
                            pools.Add(new Dictionary<string, object>
                            {
                                { "id", Str(pd, "id") },
                                { "name", Str(pd, "name").Replace("_", " ") },
                                { "postCount", Lng(pd, "post_count") }
                            });
                        }
                    }
                }
                catch { }
            }

            // Check if authenticated user has favorited this post
            bool isFav = false;
            if (!string.IsNullOrEmpty(auth.Login) && !string.IsNullOrEmpty(auth.ApiKey))
            {
                string fq = "/favorites.json?search[post_id]=" + Uri.EscapeDataString(pid);
                if (auth.UserId > 0) fq += "&search[user_id]=" + auth.UserId;
                var rf = SendDanbooru("GET", fq, auth);
                if (rf.StatusCode == 200)
                {
                    try
                    {
                        var arr = AsList(Json.DeserializeObject(rf.Body));
                        if (arr != null && arr.Count > 0) isFav = true;
                    }
                    catch { }
                }
            }

            post["comments"] = comments;
            post["pools"] = pools;
            post["isFavorited"] = isFav;
            Emit(new Dictionary<string, object> { { "ok", true }, { "post", post } });
        }

        private static void RunDbAutocomplete(string q, string type)
        {
            var auth = LoadDbAuth();
            string t = string.IsNullOrWhiteSpace(type) ? "tag_query" : type.Trim();
            var r = SendDanbooru("GET", "/autocomplete.json?search[query]=" + Uri.EscapeDataString(q ?? "") + "&search[type]=" + Uri.EscapeDataString(t) + "&limit=12", auth);
            if (r.StatusCode != 200) { EmitError(FriendlyDbError(r, auth)); return; }
            var items = new List<Dictionary<string, object>>();
            try
            {
                var arr = AsList(Json.DeserializeObject(r.Body));
                if (arr != null)
                {
                    foreach (object o in arr)
                    {
                        var d = AsDict(o);
                        if (d == null) continue;
                        items.Add(new Dictionary<string, object>
                        {
                            { "label", Str(d, "label") },
                            { "value", Str(d, "value") },
                            { "category", Lng(d, "category", 0) },
                            { "postCount", Lng(d, "post_count", 0) }
                        });
                    }
                }
            }
            catch { }
            Emit(new Dictionary<string, object> { { "ok", true }, { "items", items } });
        }

        private static void RunDbFav(string postId, string action)
        {
            var auth = LoadDbAuth();
            if (string.IsNullOrEmpty(auth.Login) || string.IsNullOrEmpty(auth.ApiKey))
            {
                EmitError("Sign in with your Danbooru username & API key in Settings.", true);
                return;
            }
            string pid = (postId ?? "").Trim();
            bool remove = string.Equals(action, "remove", StringComparison.OrdinalIgnoreCase);
            var r = remove
                ? SendDanbooru("DELETE", "/favorites/" + Uri.EscapeDataString(pid) + ".json", auth)
                : SendDanbooru("POST", "/favorites.json?post_id=" + Uri.EscapeDataString(pid), auth);
            if (r.StatusCode >= 200 && r.StatusCode < 300 || r.StatusCode == 422 && !remove)
            {
                Emit(new Dictionary<string, object> { { "ok", true }, { "id", pid }, { "favorited", !remove } });
                return;
            }
            EmitError(FriendlyDbError(r, auth), r.StatusCode == 401);
        }

        private static void RunDbVote(string postId, int score)
        {
            var auth = LoadDbAuth();
            if (string.IsNullOrEmpty(auth.Login) || string.IsNullOrEmpty(auth.ApiKey))
            {
                EmitError("Sign in with your Danbooru username & API key in Settings.", true);
                return;
            }
            string pid = (postId ?? "").Trim();
            var r = score == 0
                ? SendDanbooru("DELETE", "/posts/" + Uri.EscapeDataString(pid) + "/votes.json", auth)
                : SendDanbooru("POST", "/posts/" + Uri.EscapeDataString(pid) + "/votes.json?score=" + (score > 0 ? "1" : "-1"), auth);
            if (r.StatusCode >= 200 && r.StatusCode < 300)
            {
                Emit(new Dictionary<string, object> { { "ok", true }, { "id", pid }, { "score", score } });
                return;
            }
            EmitError(FriendlyDbError(r, auth), r.StatusCode == 401);
        }

        private static void RunDbFavGroups()
        {
            var auth = LoadDbAuth();
            if (string.IsNullOrEmpty(auth.Login) || string.IsNullOrEmpty(auth.ApiKey))
            {
                Emit(new Dictionary<string, object> { { "ok", true }, { "items", new object[0] } });
                return;
            }
            string q = "/favorite_groups.json?limit=100";
            if (auth.UserId > 0) q += "&search[creator_id]=" + auth.UserId;
            else q += "&search[creator_name]=" + Uri.EscapeDataString(auth.Login);
            var r = SendDanbooru("GET", q, auth);
            if (r.StatusCode != 200) { EmitError(FriendlyDbError(r, auth)); return; }
            var items = new List<Dictionary<string, object>>();
            try
            {
                var arr = AsList(Json.DeserializeObject(r.Body));
                if (arr != null)
                {
                    foreach (object o in arr)
                    {
                        var d = AsDict(o);
                        if (d == null) continue;
                        var pids = AsList(d.ContainsKey("post_ids") ? d["post_ids"] : null);
                        items.Add(new Dictionary<string, object>
                        {
                            { "id", Str(d, "id") },
                            { "name", Str(d, "name").Replace("_", " ") },
                            { "rawName", Str(d, "name") },
                            { "postCount", pids != null ? pids.Count : 0 },
                            { "isPublic", BoolVal(d, "is_public") }
                        });
                    }
                }
            }
            catch { }
            Emit(new Dictionary<string, object> { { "ok", true }, { "items", items } });
        }

        private static void RunDbFavGroupOp(string groupId, string postId, string action)
        {
            var auth = LoadDbAuth();
            if (string.IsNullOrEmpty(auth.Login) || string.IsNullOrEmpty(auth.ApiKey))
            {
                EmitError("Sign in with your Danbooru username & API key in Settings.", true);
                return;
            }
            string ep = string.Equals(action, "remove", StringComparison.OrdinalIgnoreCase) ? "remove_post.json" : "add_post.json";
            var r = SendDanbooru("PUT", "/favorite_groups/" + Uri.EscapeDataString(groupId) + "/" + ep + "?post_id=" + Uri.EscapeDataString(postId), auth);
            if (r.StatusCode >= 200 && r.StatusCode < 300)
                Emit(new Dictionary<string, object> { { "ok", true }, { "groupId", groupId }, { "postId", postId }, { "action", action } });
            else
                EmitError(FriendlyDbError(r, auth), r.StatusCode == 401);
        }

        private static void RunDbPools(string q, int page, int limit)
        {
            var auth = LoadDbAuth();
            var qs = new List<string> { "limit=" + Math.Max(1, Math.Min(100, limit)), "page=" + Math.Max(1, page), "search[order]=updated_at" };
            if (!string.IsNullOrWhiteSpace(q))
                qs.Add("search[name_matches]=" + Uri.EscapeDataString("*" + q.Trim() + "*"));
            var r = SendDanbooru("GET", "/pools.json?" + string.Join("&", qs.ToArray()), auth);
            if (r.StatusCode != 200) { EmitError(FriendlyDbError(r, auth)); return; }
            var items = new List<Dictionary<string, object>>();
            try
            {
                var arr = AsList(Json.DeserializeObject(r.Body));
                if (arr != null)
                {
                    foreach (object o in arr)
                    {
                        var d = AsDict(o);
                        if (d == null || BoolVal(d, "is_deleted")) continue;
                        items.Add(new Dictionary<string, object>
                        {
                            { "id", Str(d, "id") },
                            { "name", Str(d, "name").Replace("_", " ") },
                            { "category", Str(d, "category") },
                            { "postCount", Lng(d, "post_count") },
                            { "description", Str(d, "description") },
                            { "updatedAt", Str(d, "updated_at") }
                        });
                    }
                }
            }
            catch { }
            Emit(new Dictionary<string, object> { { "ok", true }, { "page", page }, { "hasMore", items.Count >= limit }, { "items", items } });
        }

        private static void RunDbArtists(string q, int page, int limit)
        {
            var auth = LoadDbAuth();
            var qs = new List<string> { "limit=" + Math.Max(1, Math.Min(100, limit)), "page=" + Math.Max(1, page), "search[order]=post_count", "search[is_deleted]=false" };
            if (!string.IsNullOrWhiteSpace(q))
                qs.Add("search[any_name_matches]=" + Uri.EscapeDataString("*" + q.Trim() + "*"));
            var r = SendDanbooru("GET", "/artists.json?" + string.Join("&", qs.ToArray()), auth);
            if (r.StatusCode != 200) { EmitError(FriendlyDbError(r, auth)); return; }
            var items = new List<Dictionary<string, object>>();
            try
            {
                var arr = AsList(Json.DeserializeObject(r.Body));
                if (arr != null)
                {
                    foreach (object o in arr)
                    {
                        var d = AsDict(o);
                        if (d == null) continue;
                        var other = AsList(d.ContainsKey("other_names") ? d["other_names"] : null);
                        var otherList = new List<string>();
                        if (other != null)
                        {
                            foreach (object n in other)
                            {
                                string s = Convert.ToString(n, CultureInfo.InvariantCulture);
                                if (!string.IsNullOrEmpty(s)) otherList.Add(s);
                            }
                        }
                        items.Add(new Dictionary<string, object>
                        {
                            { "id", Str(d, "id") },
                            { "name", Str(d, "name") },
                            { "otherNames", otherList },
                            { "groupName", Str(d, "group_name") },
                            { "isBanned", BoolVal(d, "is_banned") }
                        });
                    }
                }
            }
            catch { }
            Emit(new Dictionary<string, object> { { "ok", true }, { "page", page }, { "hasMore", items.Count >= limit }, { "items", items } });
        }

        private static void RunDbSavedSearches()
        {
            var auth = LoadDbAuth();
            if (string.IsNullOrEmpty(auth.Login) || string.IsNullOrEmpty(auth.ApiKey))
            {
                Emit(new Dictionary<string, object> { { "ok", true }, { "items", new object[0] } });
                return;
            }
            var r = SendDanbooru("GET", "/saved_searches.json?limit=100", auth);
            if (r.StatusCode != 200) { EmitError(FriendlyDbError(r, auth)); return; }
            var items = new List<Dictionary<string, object>>();
            try
            {
                var arr = AsList(Json.DeserializeObject(r.Body));
                if (arr != null)
                {
                    foreach (object o in arr)
                    {
                        var d = AsDict(o);
                        if (d == null) continue;
                        items.Add(new Dictionary<string, object>
                        {
                            { "id", Str(d, "id") },
                            { "query", Str(d, "query") },
                            { "labels", d.ContainsKey("labels") ? d["labels"] : new object[0] }
                        });
                    }
                }
            }
            catch { }
            Emit(new Dictionary<string, object> { { "ok", true }, { "items", items } });
        }

        private static void RunDbWiki(string title)
        {
            var auth = LoadDbAuth();
            var r = SendDanbooru("GET", "/wiki_pages.json?search[title]=" + Uri.EscapeDataString((title ?? "").Trim()), auth);
            if (r.StatusCode != 200) { EmitError(FriendlyDbError(r, auth)); return; }
            try
            {
                var arr = AsList(Json.DeserializeObject(r.Body));
                if (arr != null && arr.Count > 0)
                {
                    var d = AsDict(arr[0]);
                    if (d != null)
                    {
                        Emit(new Dictionary<string, object>
                        {
                            { "ok", true },
                            { "found", true },
                            { "title", Str(d, "title") },
                            { "body", Str(d, "body") },
                            { "otherNames", d.ContainsKey("other_names") ? d["other_names"] : new object[0] }
                        });
                        return;
                    }
                }
            }
            catch { }
            Emit(new Dictionary<string, object> { { "ok", true }, { "found", false } });
        }

        private static void RunDbBlacklistSync(string rawTags)
        {
            var auth = LoadDbAuth();
            if (string.IsNullOrEmpty(auth.Login) || string.IsNullOrEmpty(auth.ApiKey) || auth.UserId <= 0)
            {
                EmitError("Sign in with your Danbooru account to sync your blacklist.", true);
                return;
            }
            string tagsText = DecodeB64OrRaw(rawTags);
            string body = "user[blacklisted_tags]=" + Uri.EscapeDataString(tagsText);
            var r = SendDanbooru("PATCH", "/users/" + auth.UserId + ".json", auth, body: body, contentType: "application/x-www-form-urlencoded");
            if (r.StatusCode >= 200 && r.StatusCode < 300)
                Emit(new Dictionary<string, object> { { "ok", true }, { "synced", true } });
            else
                EmitError(FriendlyDbError(r, auth), r.StatusCode == 401);
        }

        // ── Download, Wallpaper & Local Loopback Media Relay (Auto DoH + Clean UA) ──

        private static void RunDownload(string url, string destPath, string referer, string proxyUrl)
        {
            if (string.IsNullOrWhiteSpace(url) || string.IsNullOrWhiteSpace(destPath))
            {
                EmitError("Missing URL or destination path.");
                return;
            }
            try
            {
                string dir = Path.GetDirectoryName(destPath);
                if (!string.IsNullOrEmpty(dir) && !Directory.Exists(dir))
                    Directory.CreateDirectory(dir);

                var dbAuth = LoadDbAuth();
                string effProxy = !string.IsNullOrEmpty(proxyUrl) ? proxyUrl.Trim() : "";
                var r = SendHttp("GET", url, proxyUrl: effProxy, referer: referer, allowRedirect: true,
                    timeoutMs: 60000, useAutoDns: dbAuth.AutoDns, binary: true, accept: "*/*");
                if (r.StatusCode < 200 || r.StatusCode >= 300 || r.BodyBytes == null)
                {
                    EmitError("Download failed: " + (string.IsNullOrEmpty(r.Error) ? ("HTTP " + r.StatusCode) : r.Error));
                    return;
                }

                AtomicWriteAllBytes(destPath, r.BodyBytes);
                Emit(new Dictionary<string, object> { { "ok", true }, { "path", destPath }, { "bytes", r.BodyBytes.LongLength } });
            }
            catch (Exception ex)
            {
                EmitError("Download failed: " + ex.Message);
            }
        }

        private sealed class CachedMediaItem
        {
            public byte[] Data;
            public string ContentType;
            public long LastTouch;
        }

        private static readonly object RelayCacheLock = new object();
        private static readonly Dictionary<string, CachedMediaItem> RelayCache = new Dictionary<string, CachedMediaItem>(StringComparer.Ordinal);
        private static long RelayCacheBytes = 0;
        private static long RelayTouchSeq = 0;
        private static long RelayLastActivityTicks = DateTime.UtcNow.Ticks;
        private static volatile bool RelayStopFlag = false;
        private static int RelayServerPort = 0;
        private static string RelayServerToken = "";
        private static readonly SemaphoreSlim RelayFetchSem = new SemaphoreSlim(6, 6);

        private static string EncodeBase64Url(string s)
        {
            if (string.IsNullOrEmpty(s)) return "";
            return Convert.ToBase64String(Encoding.UTF8.GetBytes(s)).TrimEnd('=').Replace('+', '-').Replace('/', '_');
        }

        private static string GenerateRelayToken()
        {
            byte[] buf = new byte[12];
            using (var rng = new RNGCryptoServiceProvider())
                rng.GetBytes(buf);
            var sb = new StringBuilder(24);
            for (int i = 0; i < buf.Length; i++)
                sb.AppendFormat("{0:x2}", buf[i]);
            return sb.ToString();
        }

        private static string DecodeBase64Url(string s)
        {
            if (string.IsNullOrEmpty(s)) return "";
            string t = s.Replace('-', '+').Replace('_', '/');
            int mod = t.Length % 4;
            if (mod == 2) t += "==";
            else if (mod == 3) t += "=";
            try { return Encoding.UTF8.GetString(Convert.FromBase64String(t)); }
            catch { return ""; }
        }

        private static bool ProbeRelayHealth(int port, string token, out string version)
        {
            version = "";
            if (port <= 0 || string.IsNullOrEmpty(token)) return false;
            try
            {
                using (var tcp = new TcpClient())
                {
                    var ar = tcp.BeginConnect(IPAddress.Loopback, port, null, null);
                    try
                    {
                        if (!ar.AsyncWaitHandle.WaitOne(400)) return false;
                        tcp.EndConnect(ar);
                    }
                    finally
                    {
                        try { ar.AsyncWaitHandle.Close(); } catch { }
                    }
                    tcp.ReceiveTimeout = 600;
                    tcp.SendTimeout = 600;
                    var st = tcp.GetStream();
                    byte[] req = Encoding.ASCII.GetBytes("GET /health?t=" + token + " HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n");
                    st.Write(req, 0, req.Length);
                    using (var sr = new StreamReader(st, Encoding.ASCII))
                    {
                        string first = sr.ReadLine() ?? "";
                        if (!first.Contains(" 200 ")) return false;
                        string raw = sr.ReadToEnd();
                        int sep = raw.IndexOf("\r\n\r\n", StringComparison.Ordinal);
                        string body = (sep >= 0 ? raw.Substring(sep + 4) : "").Trim();
                        if (body.StartsWith("ok:")) version = body.Substring(3).Trim();
                        return true;
                    }
                }
            }
            catch { return false; }
        }

        private static bool ProbeRelayHealth(int port, string token)
        {
            string unused;
            return ProbeRelayHealth(port, token, out unused);
        }

        private static void WriteRelayResponse(Stream st, int statusCode, string reason, string contentType, byte[] body, bool cacheable)
        {
            try
            {
                byte[] payload = body ?? new byte[0];
                var sb = new StringBuilder(256);
                sb.Append("HTTP/1.1 ").Append(statusCode).Append(' ').Append(reason).Append("\r\n");
                sb.Append("Content-Type: ").Append(string.IsNullOrEmpty(contentType) ? "application/octet-stream" : contentType).Append("\r\n");
                sb.Append("Content-Length: ").Append(payload.Length).Append("\r\n");
                if (cacheable)
                    sb.Append("Cache-Control: public, max-age=3600\r\n");
                else
                    sb.Append("Cache-Control: no-store\r\n");
                sb.Append("Connection: close\r\n\r\n");
                byte[] hdr = Encoding.ASCII.GetBytes(sb.ToString());
                st.Write(hdr, 0, hdr.Length);
                if (payload.Length > 0)
                    st.Write(payload, 0, payload.Length);
                st.Flush();
            }
            catch { }
        }

        private static string GuessMimeFromUrl(string url)
        {
            string u = (url ?? "").Split('?')[0].ToLowerInvariant();
            if (u.EndsWith(".png")) return "image/png";
            if (u.EndsWith(".gif")) return "image/gif";
            if (u.EndsWith(".webp")) return "image/webp";
            if (u.EndsWith(".bmp")) return "image/bmp";
            if (u.EndsWith(".svg")) return "image/svg+xml";
            if (u.EndsWith(".mp4") || u.EndsWith(".m4v")) return "video/mp4";
            if (u.EndsWith(".webm")) return "video/webm";
            if (u.EndsWith(".mov")) return "video/quicktime";
            if (u.EndsWith(".mkv")) return "video/x-matroska";
            if (u.EndsWith(".avi")) return "video/x-msvideo";
            if (u.EndsWith(".ogv")) return "video/ogg";
            if (u.EndsWith(".mp3")) return "audio/mpeg";
            if (u.EndsWith(".wav")) return "audio/wav";
            if (u.EndsWith(".m4a") || u.EndsWith(".aac")) return "audio/mp4";
            if (u.EndsWith(".flac")) return "audio/flac";
            if (u.EndsWith(".ogg") || u.EndsWith(".opus")) return "audio/ogg";
            if (u.EndsWith(".wma")) return "audio/x-ms-wma";
            return "application/octet-stream";
        }

        private static void ApplyRangeHeader(HttpWebRequest req, string rangeHeader)
        {
            if (req == null || string.IsNullOrWhiteSpace(rangeHeader)) return;
            string r = rangeHeader.Trim();
            if (r.StartsWith("bytes=", StringComparison.OrdinalIgnoreCase))
                r = r.Substring(6).Trim();
            int comma = r.IndexOf(',');
            if (comma > 0) r = r.Substring(0, comma).Trim();
            int dash = r.IndexOf('-');
            if (dash < 0) return;
            string sFrom = r.Substring(0, dash).Trim();
            string sTo = r.Substring(dash + 1).Trim();
            long fromVal, toVal;
            if (sFrom.Length > 0 && sTo.Length > 0)
            {
                if (long.TryParse(sFrom, out fromVal) && long.TryParse(sTo, out toVal) && toVal >= fromVal)
                    req.AddRange(fromVal, toVal);
            }
            else if (sFrom.Length > 0)
            {
                if (long.TryParse(sFrom, out fromVal) && fromVal >= 0)
                    req.AddRange(fromVal);
            }
            else if (sTo.Length > 0)
            {
                if (long.TryParse(sTo, out toVal) && toVal > 0)
                    req.AddRange(-toVal);
            }
        }

        private static void ProxyStreamToClient(Stream clientStream, string method, string rangeHeader, string url, string localPathHint, int reqGen)
        {
            bool isHead = string.Equals(method, "HEAD", StringComparison.OrdinalIgnoreCase);
            var auth = LoadDbAuth();
            string curUrl = url;
            string proxyUrl = "";
            try
            {
                string h0 = new Uri(url).Host.ToLowerInvariant();
                if (!string.IsNullOrEmpty(auth.Proxy) && (h0.EndsWith("donmai.us") || h0.EndsWith("aibooru.online") || auth.BaseUrl.ToLowerInvariant().Contains(h0)))
                    proxyUrl = auth.Proxy;
            }
            catch { }

            try
            {
                for (int hop = 0; hop <= 5; hop++)
                {
                    if (VideoHost.IsGenStale(reqGen)) return;
                    var uri = new Uri(curUrl);
                    bool useDoh = auth.AutoDns && string.IsNullOrEmpty(proxyUrl) && ShouldPreferDohHost(uri.Host);

                    if (useDoh)
                    {
                        string ip = ResolveHostViaDoh(uri.Host, false);
                        if (string.IsNullOrEmpty(ip))
                        {
                            WriteRelayResponse(clientStream, 502, "Bad Gateway", "text/plain", Encoding.ASCII.GetBytes("Auto DNS failed"), false);
                            return;
                        }
                        bool isHttps = uri.Scheme.Equals("https", StringComparison.OrdinalIgnoreCase);
                        int port = uri.IsDefaultPort ? (isHttps ? 443 : 80) : uri.Port;
                        using (var tcp = new TcpClient())
                        {
                            var ar = tcp.BeginConnect(ip, port, null, null);
                            try
                            {
                                if (!ar.AsyncWaitHandle.WaitOne(10000))
                                {
                                    WriteRelayResponse(clientStream, 504, "Gateway Timeout", "text/plain", Encoding.ASCII.GetBytes("Upstream timeout"), false);
                                    return;
                                }
                                tcp.EndConnect(ar);
                            }
                            finally
                            {
                                try { ar.AsyncWaitHandle.Close(); } catch { }
                            }
                            tcp.ReceiveTimeout = 20000;
                            tcp.SendTimeout = 10000;
                            Stream upStream = tcp.GetStream();
                            SslStream ssl = null;
                            if (isHttps)
                            {
                                ssl = new SslStream(upStream, false);
                                try { ssl.AuthenticateAsClient(uri.Host, null, SslProtocols.Tls12 | (SslProtocols)12288, false); }
                                catch { ssl.AuthenticateAsClient(uri.Host); }
                                upStream = ssl;
                            }
                            try
                            {
                                var reqSb = new StringBuilder(320);
                                reqSb.Append(isHead ? "HEAD " : "GET ").Append(uri.PathAndQuery).Append(" HTTP/1.1\r\n");
                                reqSb.Append("Host: ").Append(uri.IsDefaultPort ? uri.Host : (uri.Host + ":" + uri.Port)).Append("\r\n");
                                reqSb.Append("User-Agent: ").Append(UA).Append("\r\n");
                                reqSb.Append("Accept: */*\r\n");
                                if (!string.IsNullOrEmpty(rangeHeader))
                                    reqSb.Append("Range: ").Append(rangeHeader).Append("\r\n");
                                reqSb.Append("Connection: close\r\n\r\n");
                                byte[] hb = Encoding.ASCII.GetBytes(reqSb.ToString());
                                upStream.Write(hb, 0, hb.Length);
                                upStream.Flush();

                                using (var bs = new BufferedStream(upStream, 32768))
                                {
                                    string statusLine = ReadHttpLine(bs);
                                    if (string.IsNullOrEmpty(statusLine)) return;
                                    string[] sp = statusLine.Split(new[] { ' ' }, 3);
                                    int sc = 200;
                                    string reason = sp.Length >= 3 ? sp[2] : "OK";
                                    if (sp.Length >= 2) int.TryParse(sp[1], out sc);
                                    long contentLen = -1;
                                    bool isChunked = false;
                                    string contentType = "";
                                    string contentRange = "";
                                    string loc = "";
                                    while (true)
                                    {
                                        string hl = ReadHttpLine(bs);
                                        if (string.IsNullOrEmpty(hl)) break;
                                        int c = hl.IndexOf(':');
                                        if (c <= 0) continue;
                                        string hk = hl.Substring(0, c).Trim();
                                        string hv = hl.Substring(c + 1).Trim();
                                        if (hk.Equals("Content-Length", StringComparison.OrdinalIgnoreCase)) long.TryParse(hv, out contentLen);
                                        else if (hk.Equals("Content-Type", StringComparison.OrdinalIgnoreCase)) contentType = hv;
                                        else if (hk.Equals("Content-Range", StringComparison.OrdinalIgnoreCase)) contentRange = hv;
                                        else if (hk.Equals("Transfer-Encoding", StringComparison.OrdinalIgnoreCase) && hv.IndexOf("chunked", StringComparison.OrdinalIgnoreCase) >= 0) isChunked = true;
                                        else if (hk.Equals("Location", StringComparison.OrdinalIgnoreCase)) loc = hv;
                                    }
                                    if ((sc == 301 || sc == 302 || sc == 303 || sc == 307 || sc == 308) && !string.IsNullOrEmpty(loc))
                                    {
                                        curUrl = new Uri(uri, loc).AbsoluteUri;
                                        continue;
                                    }
                                    if (string.IsNullOrEmpty(contentType) || contentType.StartsWith("application/octet-stream", StringComparison.OrdinalIgnoreCase))
                                        contentType = GuessMimeFromUrl(!string.IsNullOrEmpty(localPathHint) ? localPathHint : curUrl);

                                    var respSb = new StringBuilder(256);
                                    respSb.Append("HTTP/1.1 ").Append(sc).Append(' ').Append(reason).Append("\r\n");
                                    respSb.Append("Content-Type: ").Append(contentType).Append("\r\n");
                                    respSb.Append("Accept-Ranges: bytes\r\n");
                                    if (!string.IsNullOrEmpty(contentRange))
                                        respSb.Append("Content-Range: ").Append(contentRange).Append("\r\n");
                                    if (contentLen >= 0)
                                        respSb.Append("Content-Length: ").Append(contentLen).Append("\r\n");
                                    respSb.Append("Connection: close\r\n\r\n");
                                    byte[] outHdr = Encoding.ASCII.GetBytes(respSb.ToString());
                                    clientStream.Write(outHdr, 0, outHdr.Length);
                                    clientStream.Flush();
                                    if (isHead) return;

                                    byte[] buf = new byte[32768];
                                    if (isChunked)
                                    {
                                        while (true)
                                        {
                                            if (VideoHost.IsGenStale(reqGen)) return;
                                            string sl = ReadHttpLine(bs);
                                            if (sl == null) break;
                                            int sm = sl.IndexOf(';');
                                            if (sm >= 0) sl = sl.Substring(0, sm);
                                            int clen;
                                            if (!int.TryParse(sl.Trim(), NumberStyles.HexNumber, CultureInfo.InvariantCulture, out clen) || clen <= 0) break;
                                            int rem = clen;
                                            while (rem > 0)
                                            {
                                                if (VideoHost.IsGenStale(reqGen)) return;
                                                int r = bs.Read(buf, 0, Math.Min(buf.Length, rem));
                                                if (r <= 0) break;
                                                clientStream.Write(buf, 0, r);
                                                rem -= r;
                                                Interlocked.Exchange(ref RelayLastActivityTicks, DateTime.UtcNow.Ticks);
                                            }
                                            ReadHttpLine(bs);
                                        }
                                    }
                                    else
                                    {
                                        long rem = contentLen;
                                        while (contentLen < 0 || rem > 0)
                                        {
                                            if (VideoHost.IsGenStale(reqGen)) return;
                                            int toRead = contentLen < 0 ? buf.Length : (int)Math.Min(buf.Length, rem);
                                            int r = bs.Read(buf, 0, toRead);
                                            if (r <= 0) break;
                                            clientStream.Write(buf, 0, r);
                                            if (contentLen >= 0) rem -= r;
                                            Interlocked.Exchange(ref RelayLastActivityTicks, DateTime.UtcNow.Ticks);
                                        }
                                    }
                                    try { clientStream.Flush(); } catch { }
                                    return;
                                }
                            }
                            finally
                            {
                                if (ssl != null) try { ssl.Dispose(); } catch { }
                            }
                        }
                    }
                    else
                    {
                        var req = (HttpWebRequest)WebRequest.Create(curUrl);
                        req.Method = isHead ? "HEAD" : "GET";
                        req.UserAgent = UA;
                        req.Accept = "*/*";
                        req.Timeout = 15000;
                        req.ReadWriteTimeout = 20000;
                        req.AllowAutoRedirect = true;
                        if (!string.IsNullOrEmpty(proxyUrl))
                        {
                            try { req.Proxy = new WebProxy(proxyUrl.Trim()); } catch { }
                        }
                        if (!string.IsNullOrEmpty(rangeHeader))
                            ApplyRangeHeader(req, rangeHeader);

                        HttpWebResponse resp = null;
                        try
                        {
                            resp = (HttpWebResponse)req.GetResponse();
                        }
                        catch (WebException wex)
                        {
                            resp = wex.Response as HttpWebResponse;
                            if (resp == null)
                            {
                                WriteRelayResponse(clientStream, 502, "Bad Gateway", "text/plain", Encoding.ASCII.GetBytes(wex.Message), false);
                                return;
                            }
                        }
                        using (resp)
                        {
                            int sc = (int)resp.StatusCode;
                            string reason = resp.StatusDescription ?? (sc == 206 ? "Partial Content" : "OK");
                            string ct = resp.ContentType ?? "";
                            if (string.IsNullOrEmpty(ct) || ct.StartsWith("application/octet-stream", StringComparison.OrdinalIgnoreCase))
                                ct = GuessMimeFromUrl(!string.IsNullOrEmpty(localPathHint) ? localPathHint : curUrl);
                            string cr = resp.Headers["Content-Range"] ?? "";
                            long clen = resp.ContentLength;

                            var respSb = new StringBuilder(256);
                            respSb.Append("HTTP/1.1 ").Append(sc).Append(' ').Append(reason).Append("\r\n");
                            respSb.Append("Content-Type: ").Append(ct).Append("\r\n");
                            respSb.Append("Accept-Ranges: bytes\r\n");
                            if (!string.IsNullOrEmpty(cr))
                                respSb.Append("Content-Range: ").Append(cr).Append("\r\n");
                            if (clen >= 0)
                                respSb.Append("Content-Length: ").Append(clen).Append("\r\n");
                            respSb.Append("Connection: close\r\n\r\n");
                            byte[] outHdr = Encoding.ASCII.GetBytes(respSb.ToString());
                            clientStream.Write(outHdr, 0, outHdr.Length);
                            clientStream.Flush();
                            if (isHead) return;

                            using (var src = resp.GetResponseStream())
                            {
                                if (src != null)
                                {
                                    byte[] buf = new byte[32768];
                                    int r;
                                    while ((r = src.Read(buf, 0, buf.Length)) > 0)
                                    {
                                        if (VideoHost.IsGenStale(reqGen)) return;
                                        clientStream.Write(buf, 0, r);
                                        Interlocked.Exchange(ref RelayLastActivityTicks, DateTime.UtcNow.Ticks);
                                    }
                                }
                            }
                            try { clientStream.Flush(); } catch { }
                            return;
                        }
                    }
                }
            }
            catch { }
        }

        private static void HandleRelayClient(TcpClient client, string expectedToken, TcpListener listener)
        {
            using (client)
            {
                try
                {
                    client.ReceiveTimeout = 8000;
                    client.SendTimeout = 25000;
                    var stream = client.GetStream();
                    string reqLine = ReadHttpLine(stream);
                    if (string.IsNullOrEmpty(reqLine)) return;

                    string rangeHeader = "";
                    // Drain request headers (capture Range for progressive streaming)
                    while (true)
                    {
                        string h = ReadHttpLine(stream);
                        if (string.IsNullOrEmpty(h)) break;
                        if (h.StartsWith("Range:", StringComparison.OrdinalIgnoreCase))
                            rangeHeader = h.Substring(6).Trim();
                    }

                    Interlocked.Exchange(ref RelayLastActivityTicks, DateTime.UtcNow.Ticks);
                    string[] parts = reqLine.Split(' ');
                    if (parts.Length < 2)
                    {
                        WriteRelayResponse(stream, 400, "Bad Request", "text/plain", Encoding.ASCII.GetBytes("bad request"), false);
                        return;
                    }
                    string method = parts[0].ToUpperInvariant();
                    string rawTarget = parts[1];
                    string path = rawTarget;
                    string query = "";
                    int qIdx = rawTarget.IndexOf('?');
                    if (qIdx >= 0)
                    {
                        path = rawTarget.Substring(0, qIdx);
                        query = rawTarget.Substring(qIdx + 1);
                    }

                    var qp = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
                    foreach (string kv in query.Split('&'))
                    {
                        int eq = kv.IndexOf('=');
                        if (eq > 0)
                            qp[Uri.UnescapeDataString(kv.Substring(0, eq))] = Uri.UnescapeDataString(kv.Substring(eq + 1));
                    }

                    string tok = qp.ContainsKey("t") ? qp["t"] : "";
                    if (!string.Equals(tok, expectedToken, StringComparison.Ordinal))
                    {
                        WriteRelayResponse(stream, 403, "Forbidden", "text/plain", Encoding.ASCII.GetBytes("forbidden"), false);
                        return;
                    }

                    if (path == "/health")
                    {
                        WriteRelayResponse(stream, 200, "OK", "text/plain", Encoding.ASCII.GetBytes("ok:" + GetSelfFingerprint()), false);
                        return;
                    }

                    if (path == "/shutdown")
                    {
                        WriteRelayResponse(stream, 200, "OK", "text/plain", Encoding.ASCII.GetBytes("bye"), false);
                        VideoHost.StopPlayback();
                        RelayStopFlag = true;
                        try { listener.Stop(); } catch { }
                        return;
                    }

                    if (path.StartsWith("/stream/", StringComparison.OrdinalIgnoreCase))
                    {
                        string encUrl = qp.ContainsKey("u") ? qp["u"] : "";
                        string targetUrl = DecodeBase64Url(encUrl);
                        if (string.IsNullOrEmpty(targetUrl) || (!targetUrl.StartsWith("https://", StringComparison.OrdinalIgnoreCase) && !targetUrl.StartsWith("http://", StringComparison.OrdinalIgnoreCase)))
                        {
                            WriteRelayResponse(stream, 400, "Bad Request", "text/plain", Encoding.ASCII.GetBytes("invalid stream url"), false);
                            return;
                        }
                        int reqGen = (int)ParseDoubleOpt(qp, "g", 0);
                        ProxyStreamToClient(stream, method, rangeHeader, targetUrl, path, reqGen);
                        return;
                    }

                    if (path == "/vid/open")
                    {
                        string encUrl = qp.ContainsKey("u") ? qp["u"] : "";
                        string targetUrl = DecodeBase64Url(encUrl);
                        if (string.IsNullOrEmpty(targetUrl) || (!targetUrl.StartsWith("https://", StringComparison.OrdinalIgnoreCase) && !targetUrl.StartsWith("http://", StringComparison.OrdinalIgnoreCase)))
                        {
                            WriteRelayResponse(stream, 400, "Bad Request", "application/json", Encoding.UTF8.GetBytes("{\"ok\":false,\"error\":\"invalid media url\"}"), false);
                            return;
                        }
                        double rx = ParseDoubleOpt(qp, "rx", 0.05);
                        double ry = ParseDoubleOpt(qp, "ry", 0.08);
                        double rw = ParseDoubleOpt(qp, "rw", 0.60);
                        double rh = ParseDoubleOpt(qp, "rh", 0.72);
                        bool loop = !qp.ContainsKey("loop") || qp["loop"] != "0";
                        float vol = (float)Math.Max(0.0, Math.Min(1.0, ParseDoubleOpt(qp, "vol", 1.0)));
                        bool muted = qp.ContainsKey("muted") && (qp["muted"] == "1" || qp["muted"].Equals("true", StringComparison.OrdinalIgnoreCase));
                        bool audioOnly = qp.ContainsKey("audio") && (qp["audio"] == "1" || qp["audio"].Equals("true", StringComparison.OrdinalIgnoreCase));
                        string owner = qp.ContainsKey("owner") && !string.IsNullOrEmpty(qp["owner"]) ? qp["owner"] : "MatterWallpapersManager";
                        VideoHost.Open(targetUrl, owner, rx, ry, rw, rh, loop, vol, muted, audioOnly);
                        WriteRelayResponse(stream, 200, "OK", "application/json; charset=utf-8", Encoding.UTF8.GetBytes(VideoHost.GetStatusJson()), false);
                        return;
                    }

                    if (path == "/vid/rect")
                    {
                        double rx = ParseDoubleOpt(qp, "rx", -1);
                        double ry = ParseDoubleOpt(qp, "ry", -1);
                        double rw = ParseDoubleOpt(qp, "rw", -1);
                        double rh = ParseDoubleOpt(qp, "rh", -1);
                        if (rx >= 0 && ry >= 0 && rw > 0 && rh > 0)
                            VideoHost.UpdateRect(rx, ry, rw, rh);
                        WriteRelayResponse(stream, 200, "OK", "application/json; charset=utf-8", Encoding.UTF8.GetBytes("{\"ok\":true}"), false);
                        return;
                    }

                    if (path == "/vid/cmd")
                    {
                        string op = qp.ContainsKey("op") ? qp["op"].Trim().ToLowerInvariant() : "";
                        double val = ParseDoubleOpt(qp, "val", 0.0);
                        VideoHost.ExecuteCommand(op, val);
                        WriteRelayResponse(stream, 200, "OK", "application/json; charset=utf-8", Encoding.UTF8.GetBytes(VideoHost.GetStatusJson()), false);
                        return;
                    }

                    if (path == "/vid/status")
                    {
                        WriteRelayResponse(stream, 200, "OK", "application/json; charset=utf-8", Encoding.UTF8.GetBytes(VideoHost.GetStatusJson()), false);
                        return;
                    }

                    if (path == "/img")
                    {
                        string encUrl = qp.ContainsKey("u") ? qp["u"] : "";
                        string targetUrl = DecodeBase64Url(encUrl);
                        if (string.IsNullOrEmpty(targetUrl) || (!targetUrl.StartsWith("https://", StringComparison.OrdinalIgnoreCase) && !targetUrl.StartsWith("http://", StringComparison.OrdinalIgnoreCase)))
                        {
                            WriteRelayResponse(stream, 400, "Bad Request", "text/plain", Encoding.ASCII.GetBytes("invalid url"), false);
                            return;
                        }

                        // Check bounded in-memory LRU cache first
                        CachedMediaItem hit = null;
                        lock (RelayCacheLock)
                        {
                            if (RelayCache.TryGetValue(targetUrl, out hit) && hit != null)
                                hit.LastTouch = Interlocked.Increment(ref RelayTouchSeq);
                        }
                        if (hit != null)
                        {
                            WriteRelayResponse(stream, 200, "OK", hit.ContentType, hit.Data, true);
                            return;
                        }

                        var auth = LoadDbAuth();
                        string proxy = "";
                        try
                        {
                            string h = new Uri(targetUrl).Host.ToLowerInvariant();
                            if (!string.IsNullOrEmpty(auth.Proxy) && (h.EndsWith("donmai.us") || h.EndsWith("aibooru.online") || auth.BaseUrl.ToLowerInvariant().Contains(h)))
                                proxy = auth.Proxy;
                        }
                        catch { }

                        HttpResp up;
                        RelayFetchSem.Wait();
                        try
                        {
                            up = SendHttp("GET", targetUrl, proxyUrl: proxy, allowRedirect: true,
                                timeoutMs: 25000, useAutoDns: auth.AutoDns, binary: true,
                                accept: "image/avif,image/webp,image/apng,image/*,*/*;q=0.8");
                        }
                        finally
                        {
                            RelayFetchSem.Release();
                        }

                        if (up.StatusCode >= 200 && up.StatusCode < 300 && up.BodyBytes != null && up.BodyBytes.Length > 0)
                        {
                            string ct = string.IsNullOrEmpty(up.ContentType) ? GuessMimeFromUrl(targetUrl) : up.ContentType.Split(';')[0].Trim();
                            // Cache images up to 6 MB inside a 36 MB / 96 item LRU
                            if (up.BodyBytes.Length <= 6 * 1024 * 1024)
                            {
                                lock (RelayCacheLock)
                                {
                                    if (!RelayCache.ContainsKey(targetUrl))
                                    {
                                        while ((RelayCache.Count >= 300 || RelayCacheBytes + up.BodyBytes.Length > 80L * 1024 * 1024) && RelayCache.Count > 0)
                                        {
                                            string oldestKey = null;
                                            long oldestTouch = long.MaxValue;
                                            foreach (var kv in RelayCache)
                                            {
                                                if (kv.Value.LastTouch < oldestTouch)
                                                {
                                                    oldestTouch = kv.Value.LastTouch;
                                                    oldestKey = kv.Key;
                                                }
                                            }
                                            if (oldestKey != null)
                                            {
                                                RelayCacheBytes -= RelayCache[oldestKey].Data.Length;
                                                RelayCache.Remove(oldestKey);
                                            }
                                            else break;
                                        }
                                        RelayCache[targetUrl] = new CachedMediaItem
                                        {
                                            Data = up.BodyBytes,
                                            ContentType = ct,
                                            LastTouch = Interlocked.Increment(ref RelayTouchSeq)
                                        };
                                        RelayCacheBytes += up.BodyBytes.Length;
                                    }
                                }
                            }
                            WriteRelayResponse(stream, 200, "OK", ct, up.BodyBytes, true);
                        }
                        else
                        {
                            int code = up.StatusCode > 0 ? up.StatusCode : 502;
                            WriteRelayResponse(stream, code, "Upstream Error", "text/plain", Encoding.ASCII.GetBytes(up.Error ?? "upstream error"), false);
                        }
                        return;
                    }

                    WriteRelayResponse(stream, 404, "Not Found", "text/plain", Encoding.ASCII.GetBytes("not found"), false);
                }
                catch { }
            }
        }

        // ── Native In-Lightbox MFPlay Video Player (MP4 / WebM / HEVC / VP9 / AV1) ──

        private static double ParseDoubleOpt(Dictionary<string, string> qp, string key, double defVal)
        {
            string s;
            double v;
            if (qp != null && qp.TryGetValue(key, out s) && double.TryParse(s, NumberStyles.Float, CultureInfo.InvariantCulture, out v) && !double.IsNaN(v) && !double.IsInfinity(v))
                return v;
            return defVal;
        }

        private static bool DownloadStreamToFile(
            string url,
            string destPath,
            string proxyUrl,
            bool useAutoDns,
            Action<long, long> onProgress,
            Func<bool> isCancelled,
            out string errMsg)
        {
            errMsg = "";
            string curUrl = url;
            string tmpPath = destPath + "." + Process.GetCurrentProcess().Id + "." + Thread.CurrentThread.ManagedThreadId + ".part";
            try
            {
                for (int hop = 0; hop <= 5; hop++)
                {
                    if (isCancelled != null && isCancelled()) { errMsg = "cancelled"; return false; }
                    var uri = new Uri(curUrl);
                    bool useDoh = useAutoDns && string.IsNullOrEmpty(proxyUrl) && ShouldPreferDohHost(uri.Host);

                    if (useDoh)
                    {
                        string ip = ResolveHostViaDoh(uri.Host, false);
                        if (string.IsNullOrEmpty(ip)) { errMsg = "Auto DNS failed for " + uri.Host; return false; }
                        bool isHttps = uri.Scheme.Equals("https", StringComparison.OrdinalIgnoreCase);
                        int port = uri.IsDefaultPort ? (isHttps ? 443 : 80) : uri.Port;

                        using (var tcp = new TcpClient())
                        {
                            var ar = tcp.BeginConnect(ip, port, null, null);
                            try
                            {
                                if (!ar.AsyncWaitHandle.WaitOne(10000)) { errMsg = "Timed out connecting to " + uri.Host; return false; }
                                tcp.EndConnect(ar);
                            }
                            finally
                            {
                                try { ar.AsyncWaitHandle.Close(); } catch { }
                            }
                            tcp.ReceiveTimeout = 30000;
                            tcp.SendTimeout = 15000;
                            Stream stream = tcp.GetStream();
                            SslStream ssl = null;
                            if (isHttps)
                            {
                                ssl = new SslStream(stream, false);
                                try { ssl.AuthenticateAsClient(uri.Host, null, SslProtocols.Tls12 | (SslProtocols)12288, false); }
                                catch { ssl.AuthenticateAsClient(uri.Host); }
                                stream = ssl;
                            }
                            try
                            {
                                var reqSb = new StringBuilder(256);
                                reqSb.Append("GET ").Append(uri.PathAndQuery).Append(" HTTP/1.1\r\n");
                                reqSb.Append("Host: ").Append(uri.IsDefaultPort ? uri.Host : (uri.Host + ":" + uri.Port)).Append("\r\n");
                                reqSb.Append("User-Agent: ").Append(UA).Append("\r\n");
                                reqSb.Append("Accept: */*\r\n");
                                reqSb.Append("Connection: close\r\n\r\n");
                                byte[] hb = Encoding.ASCII.GetBytes(reqSb.ToString());
                                stream.Write(hb, 0, hb.Length);
                                stream.Flush();

                                using (var bs = new BufferedStream(stream, 32768))
                                {
                                    string statusLine = ReadHttpLine(bs);
                                    if (string.IsNullOrEmpty(statusLine)) { errMsg = "Empty response"; return false; }
                                    string[] sp = statusLine.Split(new[] { ' ' }, 3);
                                    int sc = 0;
                                    if (sp.Length >= 2) int.TryParse(sp[1], out sc);
                                    long contentLen = -1;
                                    bool isChunked = false;
                                    string loc = "";
                                    while (true)
                                    {
                                        string hl = ReadHttpLine(bs);
                                        if (string.IsNullOrEmpty(hl)) break;
                                        int c = hl.IndexOf(':');
                                        if (c <= 0) continue;
                                        string hk = hl.Substring(0, c).Trim();
                                        string hv = hl.Substring(c + 1).Trim();
                                        if (hk.Equals("Content-Length", StringComparison.OrdinalIgnoreCase)) long.TryParse(hv, out contentLen);
                                        else if (hk.Equals("Transfer-Encoding", StringComparison.OrdinalIgnoreCase) && hv.IndexOf("chunked", StringComparison.OrdinalIgnoreCase) >= 0) isChunked = true;
                                        else if (hk.Equals("Location", StringComparison.OrdinalIgnoreCase)) loc = hv;
                                    }
                                    if ((sc == 301 || sc == 302 || sc == 303 || sc == 307 || sc == 308) && !string.IsNullOrEmpty(loc))
                                    {
                                        curUrl = new Uri(uri, loc).AbsoluteUri;
                                        continue;
                                    }
                                    if (sc < 200 || sc >= 300) { errMsg = "HTTP " + sc; return false; }

                                    using (var fs = File.Create(tmpPath))
                                    {
                                        long written = 0;
                                        if (isChunked)
                                        {
                                            while (true)
                                            {
                                                if (isCancelled != null && isCancelled()) { errMsg = "cancelled"; return false; }
                                                string sl = ReadHttpLine(bs);
                                                if (sl == null) break;
                                                int sm = sl.IndexOf(';');
                                                if (sm >= 0) sl = sl.Substring(0, sm);
                                                int clen;
                                                if (!int.TryParse(sl.Trim(), NumberStyles.HexNumber, CultureInfo.InvariantCulture, out clen) || clen <= 0) break;
                                                byte[] buf = new byte[Math.Min(32768, clen)];
                                                int rem = clen;
                                                while (rem > 0)
                                                {
                                                    if (isCancelled != null && isCancelled()) { errMsg = "cancelled"; return false; }
                                                    int r = bs.Read(buf, 0, Math.Min(buf.Length, rem));
                                                    if (r <= 0) break;
                                                    fs.Write(buf, 0, r);
                                                    rem -= r;
                                                    written += r;
                                                    if (onProgress != null) onProgress(written, contentLen);
                                                }
                                                ReadHttpLine(bs);
                                            }
                                        }
                                        else
                                        {
                                            byte[] buf = new byte[32768];
                                            long rem = contentLen;
                                            while (contentLen < 0 || rem > 0)
                                            {
                                                if (isCancelled != null && isCancelled()) { errMsg = "cancelled"; return false; }
                                                int toRead = contentLen < 0 ? buf.Length : (int)Math.Min(buf.Length, rem);
                                                int r = bs.Read(buf, 0, toRead);
                                                if (r <= 0) break;
                                                fs.Write(buf, 0, r);
                                                written += r;
                                                if (contentLen >= 0) rem -= r;
                                                if (onProgress != null) onProgress(written, contentLen);
                                            }
                                        }
                                    }
                                    AtomicReplaceFile(tmpPath, destPath);
                                    return true;
                                }
                            }
                            finally
                            {
                                if (ssl != null) try { ssl.Dispose(); } catch { }
                            }
                        }
                    }
                    else
                    {
                        var req = (HttpWebRequest)WebRequest.Create(curUrl);
                        req.Method = "GET";
                        req.UserAgent = UA;
                        req.Accept = "*/*";
                        req.Timeout = 30000;
                        req.ReadWriteTimeout = 30000;
                        req.AllowAutoRedirect = true;
                        if (!string.IsNullOrEmpty(proxyUrl))
                        {
                            try { req.Proxy = new WebProxy(proxyUrl.Trim()); } catch { }
                        }
                        using (var resp = (HttpWebResponse)req.GetResponse())
                        using (var src = resp.GetResponseStream())
                        using (var fs = File.Create(tmpPath))
                        {
                            long total = resp.ContentLength;
                            long written = 0;
                            byte[] buf = new byte[32768];
                            int r;
                            while ((r = src.Read(buf, 0, buf.Length)) > 0)
                            {
                                if (isCancelled != null && isCancelled()) { errMsg = "cancelled"; return false; }
                                fs.Write(buf, 0, r);
                                written += r;
                                if (onProgress != null) onProgress(written, total);
                            }
                        }
                        AtomicReplaceFile(tmpPath, destPath);
                        return true;
                    }
                }
                errMsg = "Too many redirects";
                return false;
            }
            catch (Exception ex)
            {
                errMsg = ex.Message;
                return false;
            }
            finally
            {
                try { if (File.Exists(tmpPath)) File.Delete(tmpPath); } catch { }
            }
        }

        private sealed class NoActivateVideoSurface : Panel
        {
            public Action OnVideoClick;
            public Action OnVideoRefresh;
            public Action<bool> OnMouseNav;

            public NoActivateVideoSurface()
            {
                Dock = DockStyle.Fill;
                BackColor = Color.FromArgb(6, 8, 14);
                SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.UserPaint, true);
            }

            protected override void WndProc(ref Message m)
            {
                if (m.Msg == 0x0021) // WM_MOUSEACTIVATE
                {
                    m.Result = (IntPtr)3; // MA_NOACTIVATE
                    return;
                }
                if (m.Msg == 0x020B || m.Msg == 0x020D) // WM_XBUTTONDOWN | WM_XBUTTONDBLCLK
                {
                    m.Result = (IntPtr)1;
                    return;
                }
                if (m.Msg == 0x020C) // WM_XBUTTONUP
                {
                    int xb = (int)(((long)m.WParam >> 16) & 0xFFFF);
                    if ((xb == 1 || xb == 2) && OnMouseNav != null) OnMouseNav(xb == 2);
                    m.Result = (IntPtr)1;
                    return;
                }
                if (m.Msg == 0x0319) // WM_APPCOMMAND
                {
                    int cmd = (int)(((long)m.LParam >> 16) & 0x0FFF);
                    if ((cmd == 1 || cmd == 2) && OnMouseNav != null)
                    {
                        OnMouseNav(cmd == 2);
                        m.Result = (IntPtr)1;
                        return;
                    }
                }
                if (m.Msg == 0x0202) // WM_LBUTTONUP
                {
                    if (OnVideoClick != null) OnVideoClick();
                }
                base.WndProc(ref m);
                if (m.Msg == 0x0005 || m.Msg == 0x000F) // WM_SIZE | WM_PAINT
                {
                    if (OnVideoRefresh != null) OnVideoRefresh();
                }
            }
        }

        private sealed class VideoNavMessageFilter : IMessageFilter
        {
            private readonly Action<bool> _onNav;
            public VideoNavMessageFilter(Action<bool> onNav) { _onNav = onNav; }

            public bool PreFilterMessage(ref Message m)
            {
                if (m.Msg == 0x020B || m.Msg == 0x020D) // WM_XBUTTONDOWN | WM_XBUTTONDBLCLK
                    return true;
                if (m.Msg == 0x020C) // WM_XBUTTONUP (catches HostForm + VideoSurface + any internal EVR child HWND)
                {
                    int xb = (int)(((long)m.WParam >> 16) & 0xFFFF);
                    if ((xb == 1 || xb == 2) && _onNav != null)
                        _onNav(xb == 2);
                    return true;
                }
                return false;
            }
        }

        private sealed class NoActivateVideoForm : Form
        {
            public Action OnVideoClick;
            public Action OnVideoRefresh;
            public Action<bool> OnMouseNav;
            private NoActivateVideoSurface _surface;

            public NoActivateVideoForm()
            {
                FormBorderStyle = FormBorderStyle.None;
                ShowInTaskbar = false;
                StartPosition = FormStartPosition.Manual;
                BackColor = Color.FromArgb(6, 8, 14);
                SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.UserPaint, true);
            }

            public void DestroyVideoSurface()
            {
                if (_surface != null)
                {
                    var old = _surface;
                    _surface = null;
                    try { Controls.Remove(old); } catch { }
                    try { old.Dispose(); } catch { }
                }
                try { Invalidate(true); Update(); } catch { }
            }

            public IntPtr RecreateVideoSurface()
            {
                DestroyVideoSurface();
                var panel = new NoActivateVideoSurface();
                panel.OnVideoClick = () => { if (OnVideoClick != null) OnVideoClick(); };
                panel.OnVideoRefresh = () => { if (OnVideoRefresh != null) OnVideoRefresh(); };
                panel.OnMouseNav = fwd => { if (OnMouseNav != null) OnMouseNav(fwd); };
                Controls.Add(panel);
                _surface = panel;
                return panel.Handle;
            }

            protected override bool ShowWithoutActivation { get { return true; } }

            protected override CreateParams CreateParams
            {
                get
                {
                    CreateParams cp = base.CreateParams;
                    cp.ExStyle |= 0x00000080 | 0x08000000 | 0x00000008; // WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_TOPMOST
                    return cp;
                }
            }

            protected override void WndProc(ref Message m)
            {
                if (m.Msg == 0x0021) // WM_MOUSEACTIVATE
                {
                    m.Result = (IntPtr)3; // MA_NOACTIVATE — never steal focus from MatterMediaBrowser!
                    return;
                }
                if (m.Msg == 0x020B || m.Msg == 0x020D) // WM_XBUTTONDOWN | WM_XBUTTONDBLCLK
                {
                    m.Result = (IntPtr)1;
                    return;
                }
                if (m.Msg == 0x020C) // WM_XBUTTONUP
                {
                    int xb = (int)(((long)m.WParam >> 16) & 0xFFFF);
                    if ((xb == 1 || xb == 2) && OnMouseNav != null) OnMouseNav(xb == 2);
                    m.Result = (IntPtr)1;
                    return;
                }
                if (m.Msg == 0x0319) // WM_APPCOMMAND
                {
                    int cmd = (int)(((long)m.LParam >> 16) & 0x0FFF);
                    if ((cmd == 1 || cmd == 2) && OnMouseNav != null)
                    {
                        OnMouseNav(cmd == 2);
                        m.Result = (IntPtr)1;
                        return;
                    }
                }
                if (m.Msg == 0x0202) // WM_LBUTTONUP
                {
                    if (OnVideoClick != null) OnVideoClick();
                }
                base.WndProc(ref m);
                if (m.Msg == 0x0005 || m.Msg == 0x000F) // WM_SIZE | WM_PAINT
                {
                    if (OnVideoRefresh != null) OnVideoRefresh();
                }
            }
        }

        private static class VideoHost
        {
            private static readonly object Sync = new object();
            private static readonly Guid MFP_POS_100NS = Guid.Empty;
            private static Thread StaThread = null;
            private static int StaThreadId = 0;
            private static ManualResetEvent ReadyEvt = null;
            private static NoActivateVideoForm HostForm = null;
            private static IMFPMediaPlayer Player = null;
            private static System.Windows.Forms.Timer PollTimer = null;
            private static bool MfInitialized = false;

            private static int Gen = 0;
            private static string State = "stopped"; // stopped | loading | playing | paused | error
            private static string LastError = "";
            private static double PosSec = 0;
            private static double DurSec = 0;
            private static float Volume = 1.0f;
            private static bool Muted = false;
            private static bool Loop = true;
            private static bool ExpectedPlaying = false;
            private static long DlBytes = 0;
            private static long DlTotal = 0;
            private static string ActiveLocalPath = "";
            private static bool AudioOnly = false;
            private static bool StreamingMode = false;

            public static bool IsGenStale(int g)
            {
                return g > 0 && g != Volatile.Read(ref Gen);
            }

            private static string OwnerTitle = "MatterWallpapersManager";
            private static IntPtr OwnerHwnd = IntPtr.Zero;
            private static RECT LastOwnerRect;
            private static double RelX = 0.05, RelY = 0.08, RelW = 0.60, RelH = 0.72;
            private static bool VisibleOnScreen = false;
            private static long LastNavForwardTick = 0;

            private static void ForwardMouseNavToOwner(bool isForward)
            {
                long now = Environment.TickCount;
                if (Math.Abs(now - LastNavForwardTick) < 120)
                    return;
                LastNavForwardTick = now;
                IntPtr hOwner = OwnerHwnd;
                if (hOwner == IntPtr.Zero || !IsWindow(hOwner))
                    hOwner = FindWindowW(null, OwnerTitle);
                if (hOwner == IntPtr.Zero || !IsWindow(hOwner))
                    return;
                IntPtr vk = (IntPtr)(isForward ? 0xA7 : 0xA6); // VK_BROWSER_FORWARD / VK_BROWSER_BACK
                PostMessageW(hOwner, 0x0100, vk, (IntPtr)0x00000001); // WM_KEYDOWN
                PostMessageW(hOwner, 0x0101, vk, (IntPtr)unchecked((int)0xC0000001)); // WM_KEYUP
            }

            private static void EnsureStaStarted()
            {
                ManualResetEvent evt;
                lock (Sync)
                {
                    if (StaThread != null && StaThread.IsAlive && HostForm != null && !HostForm.IsDisposed && StaThreadId != 0)
                        return;
                    if (StaThread == null || !StaThread.IsAlive)
                    {
                        ReadyEvt = new ManualResetEvent(false);
                        HostForm = null;
                        PollTimer = null;
                        StaThreadId = 0;
                        StaThread = new Thread(StaMain);
                        StaThread.SetApartmentState(ApartmentState.STA);
                        StaThread.IsBackground = true;
                        StaThread.Start();
                    }
                    evt = ReadyEvt;
                }
                if (evt != null) evt.WaitOne(10000);
            }

            private static void StaMain()
            {
                try
                {
                    try { Application.SetUnhandledExceptionMode(UnhandledExceptionMode.CatchException); } catch { }
                    Application.ThreadException += (s, e) => { };

                    try
                    {
                        MFStartup(0x00020070, 0);
                        MfInitialized = true;
                    }
                    catch { }

                    var navFilter = new VideoNavMessageFilter(fwd => { try { ForwardMouseNavToOwner(fwd); } catch { } });
                    Application.AddMessageFilter(navFilter);

                    var form = new NoActivateVideoForm();
                    IntPtr dummy = form.Handle; // force HWND creation on this STA thread before publishing
                    form.OnVideoClick = () => { try { ExecuteCommandOnSta("toggle", 0); } catch { } };
                    form.OnVideoRefresh = () => { if (Player != null) try { Player.UpdateVideo(); } catch { } };
                    form.OnMouseNav = fwd => { try { ForwardMouseNavToOwner(fwd); } catch { } };

                    var timer = new System.Windows.Forms.Timer();
                    timer.Interval = 120;
                    timer.Tick += (s, e) =>
                    {
                        try { TickOnSta(); }
                        catch { }
                    };
                    timer.Start();

                    lock (Sync)
                    {
                        StaThreadId = Thread.CurrentThread.ManagedThreadId;
                        HostForm = form;
                        PollTimer = timer;
                    }

                    var evt = ReadyEvt;
                    if (evt != null) evt.Set();
                    Application.Run();
                }
                catch
                {
                    var evt = ReadyEvt;
                    if (evt != null) try { evt.Set(); } catch { }
                }
                finally
                {
                    lock (Sync)
                    {
                        if (StaThreadId == Thread.CurrentThread.ManagedThreadId)
                        {
                            StaThreadId = 0;
                            HostForm = null;
                            PollTimer = null;
                        }
                    }
                }
            }

            private static void RunOnSta(Action act)
            {
                if (act == null) return;
                EnsureStaStarted();
                NoActivateVideoForm f;
                int staId;
                lock (Sync)
                {
                    f = HostForm;
                    staId = StaThreadId;
                }
                if (f == null || f.IsDisposed || staId == 0) return;
                try
                {
                    if (Thread.CurrentThread.ManagedThreadId == staId)
                    {
                        act();
                    }
                    else if (f.IsHandleCreated)
                    {
                        f.BeginInvoke((Action)(() =>
                        {
                            try { act(); }
                            catch { }
                        }));
                    }
                }
                catch { }
            }

            private static void DisposePlayerOnSta()
            {
                if (Player != null)
                {
                    try { Player.Stop(); } catch { }
                    try { Player.Shutdown(); } catch { }
                    try { Marshal.ReleaseComObject(Player); } catch { }
                    Player = null;
                }
                if (HostForm != null && !HostForm.IsDisposed)
                {
                    HostForm.DestroyVideoSurface();
                }
            }

            private static void HideFormOnSta()
            {
                VisibleOnScreen = false;
                if (HostForm != null && !HostForm.IsDisposed)
                {
                    ShowWindow(HostForm.Handle, 0); // SW_HIDE
                    HostForm.DestroyVideoSurface();
                }
            }

            private static bool PositionOverOwnerOnSta(bool showIfReady)
            {
                if (HostForm == null || HostForm.IsDisposed) return false;
                IntPtr hOwner = FindWindowW(null, OwnerTitle);
                if (hOwner == IntPtr.Zero || !IsWindow(hOwner) || !IsWindowVisible(hOwner))
                    return false;
                RECT rc;
                if (!GetWindowRect(hOwner, out rc)) return false;
                int pw = rc.Right - rc.Left;
                int ph = rc.Bottom - rc.Top;
                if (pw < 100 || ph < 100) return false;

                if (OwnerHwnd != hOwner)
                {
                    OwnerHwnd = hOwner;
                    try { SetWindowLongPtr(HostForm.Handle, -8, hOwner); } catch { }
                }
                LastOwnerRect = rc;

                int vx = rc.Left + (int)Math.Round(RelX * pw);
                int vy = rc.Top + (int)Math.Round(RelY * ph);
                int vw = Math.Max(40, (int)Math.Round(RelW * pw));
                int vh = Math.Max(40, (int)Math.Round(RelH * ph));

                const uint SWP_NOACTIVATE = 0x0010;
                const uint SWP_SHOWWINDOW = 0x0040;
                uint flags = SWP_NOACTIVATE | (showIfReady ? SWP_SHOWWINDOW : 0u);
                SetWindowPos(HostForm.Handle, new IntPtr(-1), vx, vy, vw, vh, flags);
                if (showIfReady)
                    VisibleOnScreen = true;
                if (Player != null)
                    try { Player.UpdateVideo(); } catch { }
                return true;
            }

            private static void TickOnSta()
            {
                if (Thread.CurrentThread.ManagedThreadId != StaThreadId) return;
                if (!VisibleOnScreen && Player == null) return;

                // Stop immediately if MatterMediaBrowser closed or hid
                if (OwnerHwnd == IntPtr.Zero || !IsWindow(OwnerHwnd) || !IsWindowVisible(OwnerHwnd))
                {
                    StopOnSta();
                    return;
                }

                RECT rc;
                if (!AudioOnly && GetWindowRect(OwnerHwnd, out rc))
                {
                    if (rc.Left != LastOwnerRect.Left || rc.Top != LastOwnerRect.Top || rc.Right != LastOwnerRect.Right || rc.Bottom != LastOwnerRect.Bottom)
                        PositionOverOwnerOnSta(false);
                }

                if (Player == null) return;
                int mfSt = 0;
                if (Player.GetState(out mfSt) != 0) return;

                Guid g = MFP_POS_100NS;
                PropVariant pv, dv;
                double pos = PosSec;
                double dur = DurSec;
                if (Player.GetDuration(ref g, out dv) == 0 && dv.hVal > 0)
                    dur = dv.hVal / 10000000.0;
                if (Player.GetPosition(ref g, out pv) == 0 && pv.hVal >= 0)
                    pos = pv.hVal / 10000000.0;

                // Smooth loop or end-of-playback handling
                if (ExpectedPlaying && dur > 0.15 && (mfSt == 1 || pos >= dur - 0.08))
                {
                    if (Loop)
                    {
                        PropVariant z = new PropVariant { vt = 20, hVal = 0 };
                        Player.SetPosition(ref g, ref z);
                        Player.Play();
                        pos = 0;
                        mfSt = 2;
                    }
                    else
                    {
                        ExpectedPlaying = false;
                        pos = dur;
                        mfSt = 3;
                    }
                }

                lock (Sync)
                {
                    DurSec = dur;
                    PosSec = Math.Min(pos, dur > 0 ? dur : pos);
                    if (State != "loading" && State != "error")
                        State = (mfSt == 2) ? "playing" : "paused";
                }
            }

            private static bool LoadMediaSourceOnSta(int reqGen, string mediaSource, bool audioOnly, bool reportErrors)
            {
                if (Thread.CurrentThread.ManagedThreadId != StaThreadId) return false;
                if (reqGen != Volatile.Read(ref Gen)) return false;
                DisposePlayerOnSta();

                if (audioOnly)
                {
                    HideFormOnSta();
                    IntPtr hOwner = FindWindowW(null, OwnerTitle);
                    if (hOwner == IntPtr.Zero || !IsWindow(hOwner) || !IsWindowVisible(hOwner))
                    {
                        lock (Sync) { State = "stopped"; }
                        return false;
                    }
                    OwnerHwnd = hOwner;
                }
                else
                {
                    if (!PositionOverOwnerOnSta(false))
                    {
                        lock (Sync) { State = "stopped"; }
                        HideFormOnSta();
                        return false;
                    }
                }

                try
                {
                    // Fresh child HWND per playback completely destroys any previous EVR/DWM frame surface
                    IntPtr targetHwnd = audioOnly ? HostForm.Handle : HostForm.RecreateVideoSurface();
                    IMFPMediaPlayer p;
                    int hr = MFPCreateMediaPlayer(null, false, 0, IntPtr.Zero, targetHwnd, out p);
                    if (hr != 0 || p == null)
                    {
                        if (reportErrors)
                            lock (Sync) { State = "error"; LastError = "Media player init failed (0x" + hr.ToString("X8") + ")"; }
                        HideFormOnSta();
                        return false;
                    }
                    IntPtr item;
                    int hrItem = p.CreateMediaItemFromURL(mediaSource, true, IntPtr.Zero, out item);
                    if (reqGen != Volatile.Read(ref Gen))
                    {
                        if (item != IntPtr.Zero) try { Marshal.Release(item); } catch { }
                        try { p.Shutdown(); Marshal.ReleaseComObject(p); } catch { }
                        HideFormOnSta();
                        return false;
                    }
                    if (hrItem != 0 || item == IntPtr.Zero)
                    {
                        try { p.Shutdown(); Marshal.ReleaseComObject(p); } catch { }
                        if (reportErrors)
                            lock (Sync) { State = "error"; LastError = "Unsupported media codec/format (0x" + hrItem.ToString("X8") + ")"; }
                        HideFormOnSta();
                        return false;
                    }
                    int hrSet = p.SetMediaItem(item);
                    Marshal.Release(item);
                    if (hrSet != 0)
                    {
                        try { p.Shutdown(); Marshal.ReleaseComObject(p); } catch { }
                        if (reportErrors)
                            lock (Sync) { State = "error"; LastError = "Failed to load media stream (0x" + hrSet.ToString("X8") + ")"; }
                        HideFormOnSta();
                        return false;
                    }

                    Player = p;
                    if (!audioOnly)
                        try { Player.SetBorderColor(0x000E0806); } catch { }
                    try { Player.SetVolume(Volume); } catch { }
                    try { Player.SetMute(Muted); } catch { }

                    Guid g = MFP_POS_100NS;
                    PropVariant dv;
                    double dur = 0;
                    if (Player.GetDuration(ref g, out dv) == 0 && dv.hVal > 0)
                        dur = dv.hVal / 10000000.0;

                    if (!audioOnly)
                    {
                        Player.Play();
                        Player.UpdateVideo();
                        PositionOverOwnerOnSta(true);
                        Player.UpdateVideo();
                    }
                    else
                    {
                        HideFormOnSta();
                        Player.Play();
                    }

                    lock (Sync)
                    {
                        ActiveLocalPath = mediaSource;
                        DurSec = dur;
                        PosSec = 0;
                        ExpectedPlaying = true;
                        State = "playing";
                        LastError = "";
                    }
                    return true;
                }
                catch (Exception ex)
                {
                    DisposePlayerOnSta();
                    HideFormOnSta();
                    if (reportErrors)
                        lock (Sync) { State = "error"; LastError = ex.Message; }
                    return false;
                }
            }

            private static void StopOnSta()
            {
                DisposePlayerOnSta();
                HideFormOnSta();
                lock (Sync)
                {
                    ActiveLocalPath = "";
                    ExpectedPlaying = false;
                    State = "stopped";
                    PosSec = 0;
                    DurSec = 0;
                    LastError = "";
                }
            }

            private static void ExecuteCommandOnSta(string op, double val)
            {
                if (Thread.CurrentThread.ManagedThreadId != StaThreadId) return;
                if (op == "stop")
                {
                    Interlocked.Increment(ref Gen);
                    StopOnSta();
                    return;
                }
                if (op == "loop")
                {
                    lock (Sync) { Loop = val > 0.5; }
                    return;
                }
                if (op == "vol")
                {
                    float v = (float)Math.Max(0.0, Math.Min(1.0, val));
                    lock (Sync) { Volume = v; if (v > 0) Muted = false; }
                    if (Player != null)
                    {
                        try { Player.SetVolume(v); if (v > 0) Player.SetMute(false); } catch { }
                    }
                    return;
                }
                if (op == "mute")
                {
                    bool m = val > 0.5;
                    lock (Sync) { Muted = m; }
                    if (Player != null) try { Player.SetMute(m); } catch { }
                    return;
                }
                if (Player == null) return;

                if (op == "play")
                {
                    Guid g = MFP_POS_100NS;
                    if (DurSec > 0.15 && PosSec >= DurSec - 0.12)
                    {
                        PropVariant z = new PropVariant { vt = 20, hVal = 0 };
                        try { Player.SetPosition(ref g, ref z); } catch { }
                    }
                    try { Player.Play(); } catch { }
                    lock (Sync) { ExpectedPlaying = true; State = "playing"; }
                }
                else if (op == "pause")
                {
                    try { Player.Pause(); } catch { }
                    lock (Sync) { ExpectedPlaying = false; State = "paused"; }
                }
                else if (op == "toggle")
                {
                    int st = 0;
                    try { Player.GetState(out st); } catch { st = ExpectedPlaying ? 2 : 3; }
                    if (st == 2) ExecuteCommandOnSta("pause", 0);
                    else ExecuteCommandOnSta("play", 0);
                }
                else if (op == "seek")
                {
                    double clamped = Math.Max(0.0, DurSec > 0 ? Math.Min(DurSec - 0.05, val) : val);
                    Guid g = MFP_POS_100NS;
                    PropVariant pv = new PropVariant { vt = 20, hVal = (long)(clamped * 10000000.0) };
                    try { Player.SetPosition(ref g, ref pv); } catch { }
                    lock (Sync) { PosSec = clamped; }
                }
            }

            private static void PruneVideoCache(string keepPath)
            {
                try
                {
                    var files = new List<FileInfo>();
                    long total = 0;
                    foreach (string f in Directory.GetFiles(VidCacheDir))
                    {
                        if (f.EndsWith(".part", StringComparison.OrdinalIgnoreCase)) continue;
                        var fi = new FileInfo(f);
                        files.Add(fi);
                        total += fi.Length;
                    }
                    if (files.Count <= 8 && total <= 200L * 1024 * 1024) return;
                    files.Sort((a, b) => a.LastWriteTimeUtc.CompareTo(b.LastWriteTimeUtc));
                    int remaining = files.Count;
                    foreach (var fi in files)
                    {
                        if (remaining <= 6 && total <= 140L * 1024 * 1024) break;
                        if (string.Equals(fi.FullName, keepPath, StringComparison.OrdinalIgnoreCase)) continue;
                        try
                        {
                            long sz = fi.Length;
                            fi.Delete();
                            total -= sz;
                            remaining--;
                        }
                        catch { }
                    }
                }
                catch { }
            }

            private static string ExtractMediaExt(string url, bool audioOnly)
            {
                string fallback = audioOnly ? ".mp3" : ".mp4";
                try
                {
                    string p = new Uri(url).AbsolutePath;
                    string e = Path.GetExtension(p).ToLowerInvariant();
                    if (e == ".mp4" || e == ".webm" || e == ".mov" || e == ".mkv" || e == ".m4v" || e == ".avi" || e == ".ogv"
                        || e == ".mp3" || e == ".wav" || e == ".ogg" || e == ".flac" || e == ".m4a" || e == ".aac" || e == ".opus" || e == ".wma")
                        return e;
                }
                catch { }
                return fallback;
            }

            private static string ComputeCachePath(string url, bool audioOnly)
            {
                string ext = ExtractMediaExt(url, audioOnly);
                using (var sha = SHA256.Create())
                {
                    byte[] h = sha.ComputeHash(Encoding.UTF8.GetBytes(url));
                    var sb = new StringBuilder(16);
                    for (int i = 0; i < 8; i++) sb.AppendFormat("{0:x2}", h[i]);
                    return Path.Combine(VidCacheDir, sb.ToString() + ext);
                }
            }

            private static void StartDownloadFallback(int myGen, string url, string cachePath, bool audioOnly)
            {
                if (myGen != Volatile.Read(ref Gen)) return;
                lock (Sync) { StreamingMode = false; State = "loading"; DlBytes = 0; DlTotal = 0; }

                ThreadPool.QueueUserWorkItem(_ =>
                {
                    var auth = LoadDbAuth();
                    string proxy = "";
                    try
                    {
                        string h = new Uri(url).Host.ToLowerInvariant();
                        if (!string.IsNullOrEmpty(auth.Proxy) && (h.EndsWith("donmai.us") || h.EndsWith("aibooru.online") || auth.BaseUrl.ToLowerInvariant().Contains(h)))
                            proxy = auth.Proxy;
                    }
                    catch { }

                    string dlErr;
                    bool ok = DownloadStreamToFile(
                        url, cachePath, proxy, auth.AutoDns,
                        (got, tot) =>
                        {
                            lock (Sync) { DlBytes = got; DlTotal = tot; }
                        },
                        () => myGen != Volatile.Read(ref Gen),
                        out dlErr);

                    if (myGen != Volatile.Read(ref Gen)) return;
                    if (!ok)
                    {
                        lock (Sync) { State = "error"; LastError = string.IsNullOrEmpty(dlErr) ? "Failed to buffer media" : dlErr; }
                        return;
                    }
                    PruneVideoCache(cachePath);
                    if (myGen != Volatile.Read(ref Gen)) return;
                    RunOnSta(() => LoadMediaSourceOnSta(myGen, cachePath, audioOnly, true));
                });
            }

            public static void Open(string url, string owner, double rx, double ry, double rw, double rh, bool loop, float vol, bool muted, bool audioOnly)
            {
                int myGen = Interlocked.Increment(ref Gen);
                lock (Sync)
                {
                    OwnerTitle = string.IsNullOrEmpty(owner) ? "MatterWallpapersManager" : owner;
                    RelX = rx; RelY = ry; RelW = rw; RelH = rh;
                    Loop = loop; Volume = vol; Muted = muted;
                    AudioOnly = audioOnly;
                    StreamingMode = false;
                    State = "loading";
                    LastError = "";
                    PosSec = 0; DurSec = 0;
                    DlBytes = 0; DlTotal = 0;
                    ExpectedPlaying = false;
                }

                // Hide previous video immediately while new media opens
                RunOnSta(() => { DisposePlayerOnSta(); HideFormOnSta(); });

                string cachePath = ComputeCachePath(url, audioOnly);
                bool haveCached = false;
                try
                {
                    if (File.Exists(cachePath) && new FileInfo(cachePath).Length > 1024)
                    {
                        File.SetLastWriteTimeUtc(cachePath, DateTime.UtcNow);
                        haveCached = true;
                    }
                }
                catch { }

                if (haveCached)
                {
                    long len = new FileInfo(cachePath).Length;
                    lock (Sync) { DlBytes = len; DlTotal = len; }
                    RunOnSta(() => LoadMediaSourceOnSta(myGen, cachePath, audioOnly, true));
                    return;
                }

                // Prefer instant progressive HTTP Range streaming via local loopback relay (plays immediately before 100% download!)
                if (RelayServerPort > 0 && !string.IsNullOrEmpty(RelayServerToken))
                {
                    string ext = ExtractMediaExt(url, audioOnly);
                    string streamUrl = "http://127.0.0.1:" + RelayServerPort.ToString(CultureInfo.InvariantCulture)
                        + "/stream/media" + ext
                        + "?t=" + RelayServerToken
                        + "&g=" + myGen.ToString(CultureInfo.InvariantCulture)
                        + "&u=" + EncodeBase64Url(url);
                    lock (Sync) { StreamingMode = true; }
                    RunOnSta(() =>
                    {
                        bool started = LoadMediaSourceOnSta(myGen, streamUrl, audioOnly, false);
                        if (!started && myGen == Volatile.Read(ref Gen))
                        {
                            // Only fall back to full download if owner window is still alive/visible
                            IntPtr hOwner = FindWindowW(null, OwnerTitle);
                            if (hOwner != IntPtr.Zero && IsWindow(hOwner) && IsWindowVisible(hOwner))
                                StartDownloadFallback(myGen, url, cachePath, audioOnly);
                        }
                    });
                    return;
                }

                StartDownloadFallback(myGen, url, cachePath, audioOnly);
            }

            public static void UpdateRect(double rx, double ry, double rw, double rh)
            {
                lock (Sync)
                {
                    RelX = rx; RelY = ry; RelW = rw; RelH = rh;
                }
                RunOnSta(() => { if (!AudioOnly && VisibleOnScreen) PositionOverOwnerOnSta(false); });
            }

            public static void ExecuteCommand(string op, double val)
            {
                if (op == "stop")
                {
                    Interlocked.Increment(ref Gen);
                    lock (Sync)
                    {
                        State = "stopped";
                        ExpectedPlaying = false;
                        PosSec = 0; DurSec = 0;
                        LastError = "";
                    }
                    if (StaThread != null && StaThread.IsAlive)
                        RunOnSta(StopOnSta);
                    return;
                }
                if (op == "loop")
                {
                    lock (Sync) { Loop = val > 0.5; }
                    return;
                }
                if (op == "vol")
                {
                    float v = (float)Math.Max(0.0, Math.Min(1.0, val));
                    lock (Sync) { Volume = v; if (v > 0) Muted = false; }
                }
                else if (op == "mute")
                {
                    lock (Sync) { Muted = val > 0.5; }
                }
                RunOnSta(() => ExecuteCommandOnSta(op, val));
            }

            public static void StopPlayback()
            {
                ExecuteCommand("stop", 0);
            }

            public static void Shutdown()
            {
                Interlocked.Increment(ref Gen);
                if (StaThread != null && StaThread.IsAlive)
                {
                    RunOnSta(() =>
                    {
                        StopOnSta();
                        if (PollTimer != null) try { PollTimer.Stop(); PollTimer.Dispose(); } catch { }
                        if (HostForm != null && !HostForm.IsDisposed) try { HostForm.Close(); HostForm.Dispose(); } catch { }
                        if (MfInitialized) try { MFShutdown(); MfInitialized = false; } catch { }
                        Application.ExitThread();
                    });
                }
            }

            public static string GetStatusJson()
            {
                lock (Sync)
                {
                    double dlProg = 0.0;
                    if (State == "playing" || State == "paused") dlProg = 1.0;
                    else if (DlTotal > 0) dlProg = Math.Min(1.0, (double)DlBytes / (double)DlTotal);
                    var d = new Dictionary<string, object>
                    {
                        { "ok", true },
                        { "state", State },
                        { "pos", Math.Round(PosSec, 2) },
                        { "dur", Math.Round(DurSec, 2) },
                        { "vol", Math.Round(Volume, 2) },
                        { "muted", Muted },
                        { "loop", Loop },
                        { "dlProgress", Math.Round(dlProg, 3) },
                        { "dlBytes", DlBytes },
                        { "dlTotal", DlTotal },
                        { "streaming", StreamingMode },
                        { "audioOnly", AudioOnly },
                        { "error", LastError ?? "" }
                    };
                    return Json.Serialize(d);
                }
            }
        }

        private static void RunMediaRelayServer(int parentPid)
        {
            try { SetProcessDpiAwarenessContext(new IntPtr(-4)); } catch { }
            bool createdNew = false;
            Mutex relayMutex = null;
            try
            {
                relayMutex = new Mutex(true, "Local\\YASB_Matter_MediaRelay_v1", out createdNew);
            }
            catch
            {
                createdNew = true;
            }
            if (!createdNew)
            {
                if (relayMutex != null) try { relayMutex.Dispose(); } catch { }
                return;
            }
            try
            {
            string token = GenerateRelayToken();
            var listener = new TcpListener(IPAddress.Loopback, 0);
            listener.Start(32);
            int port = ((IPEndPoint)listener.LocalEndpoint).Port;
            int myPid = Process.GetCurrentProcess().Id;
            string myFp = GetSelfFingerprint();
            RelayServerPort = port;
            RelayServerToken = token;

            try
            {
                var state = new Dictionary<string, object>
                {
                    { "ok", true },
                    { "port", port },
                    { "token", token },
                    { "pid", myPid },
                    { "version", myFp },
                    { "startedAt", UnixNow() }
                };
                AtomicWriteAllText(RelayStateFile, Json.Serialize(state), new UTF8Encoding(false));
            }
            catch { }

            // Watchdog thread: shut down automatically if parent process exits or idle > 20 minutes
            var wd = new Thread(() =>
            {
                while (!RelayStopFlag)
                {
                    Thread.Sleep(3000);
                    if (parentPid > 0)
                    {
                        bool alive = false;
                        try
                        {
                            using (var pp = Process.GetProcessById(parentPid))
                                alive = !pp.HasExited;
                        }
                        catch { alive = false; }
                        if (!alive)
                        {
                            RelayStopFlag = true;
                            try { listener.Stop(); } catch { }
                            break;
                        }
                    }
                    long lastTicks = Interlocked.Read(ref RelayLastActivityTicks);
                    if ((DateTime.UtcNow - new DateTime(lastTicks, DateTimeKind.Utc)).TotalMinutes > 20)
                    {
                        RelayStopFlag = true;
                        try { listener.Stop(); } catch { }
                        break;
                    }
                }
            });
            wd.IsBackground = true;
            wd.Start();

            try
            {
                while (!RelayStopFlag)
                {
                    TcpClient client = listener.AcceptTcpClient();
                    ThreadPool.QueueUserWorkItem(_ => HandleRelayClient(client, token, listener));
                }
            }
            catch { }
            finally
            {
                try { VideoHost.Shutdown(); } catch { }
                try { listener.Stop(); } catch { }
                try
                {
                    if (File.Exists(RelayStateFile))
                    {
                        var cur = AsDict(Json.DeserializeObject(File.ReadAllText(RelayStateFile, Encoding.UTF8)));
                        if (cur != null && Lng(cur, "pid", 0) == myPid)
                            File.Delete(RelayStateFile);
                    }
                }
                catch { }
            }
            }
            finally
            {
                if (relayMutex != null)
                {
                    try { relayMutex.ReleaseMutex(); } catch { }
                    try { relayMutex.Dispose(); } catch { }
                }
            }
        }

        private static void RunRelayStart(int parentPid)
        {
            string wantFp = GetSelfFingerprint();
            // Reuse existing healthy relay ONLY if it matches the current media-bridge.exe fingerprint
            try
            {
                if (File.Exists(RelayStateFile))
                {
                    var d = AsDict(Json.DeserializeObject(File.ReadAllText(RelayStateFile, Encoding.UTF8)));
                    if (d != null)
                    {
                        int port = (int)Lng(d, "port", 0);
                        string token = Str(d, "token");
                        int pid = (int)Lng(d, "pid", 0);
                        string liveFp;
                        if (port > 0 && !string.IsNullOrEmpty(token) && ProbeRelayHealth(port, token, out liveFp))
                        {
                            string recordedFp = Str(d, "version");
                            string effFp = !string.IsNullOrEmpty(liveFp) ? liveFp : recordedFp;
                            if (string.Equals(effFp, wantFp, StringComparison.Ordinal))
                            {
                                Emit(new Dictionary<string, object>
                                {
                                    { "ok", true },
                                    { "port", port },
                                    { "token", token },
                                    { "pid", pid },
                                    { "reused", true }
                                });
                                return;
                            }
                            // Binary updated on disk: gracefully stop stale relay so the new build takes over
                            try
                            {
                                using (var tcp = new TcpClient())
                                {
                                    var ar = tcp.BeginConnect(IPAddress.Loopback, port, null, null);
                                    try
                                    {
                                        if (ar.AsyncWaitHandle.WaitOne(400))
                                        {
                                            tcp.EndConnect(ar);
                                            var st = tcp.GetStream();
                                            byte[] req = Encoding.ASCII.GetBytes("GET /shutdown?t=" + token + " HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n");
                                            st.Write(req, 0, req.Length);
                                        }
                                    }
                                    finally
                                    {
                                        try { ar.AsyncWaitHandle.Close(); } catch { }
                                    }
                                }
                            }
                            catch { }
                            if (pid > 0)
                            {
                                try
                                {
                                    using (var p = Process.GetProcessById(pid))
                                    {
                                        if (!p.HasExited && p.ProcessName.IndexOf("media-bridge", StringComparison.OrdinalIgnoreCase) >= 0)
                                            if (!p.WaitForExit(1000)) try { p.Kill(); } catch { }
                                    }
                                }
                                catch { }
                            }
                        }
                    }
                }
            }
            catch { }

            try { if (File.Exists(RelayStateFile)) File.Delete(RelayStateFile); } catch { }

            // Auto-detect yasb parent PID if not explicitly specified
            int watchPid = parentPid;
            if (watchPid <= 0)
            {
                try
                {
                    var ys = Process.GetProcessesByName("yasb");
                    if (ys != null && ys.Length > 0) watchPid = ys[0].Id;
                }
                catch { }
            }

            string selfExe = Process.GetCurrentProcess().MainModule.FileName;
            string relayArgs = "media-relay" + (watchPid > 0 ? (" --parent-pid " + watchPid.ToString(CultureInfo.InvariantCulture)) : "");
            int spawnedPid = SpawnDetachedNoInherit(selfExe, relayArgs);
            if (spawnedPid <= 0)
            {
                EmitError("Failed to start local media relay.");
                return;
            }

            for (int i = 0; i < 60; i++)
            {
                Thread.Sleep(50);
                try
                {
                    if (File.Exists(RelayStateFile))
                    {
                        var d = AsDict(Json.DeserializeObject(File.ReadAllText(RelayStateFile, Encoding.UTF8)));
                        if (d != null)
                        {
                            int recPid = (int)Lng(d, "pid", 0);
                            int port = (int)Lng(d, "port", 0);
                            string token = Str(d, "token");
                            string liveFp;
                            if (port > 0 && !string.IsNullOrEmpty(token) && ProbeRelayHealth(port, token, out liveFp))
                            {
                                if (recPid == spawnedPid || string.Equals(liveFp, wantFp, StringComparison.Ordinal))
                                {
                                    Emit(new Dictionary<string, object>
                                    {
                                        { "ok", true },
                                        { "port", port },
                                        { "token", token },
                                        { "pid", recPid },
                                        { "reused", recPid != spawnedPid }
                                    });
                                    return;
                                }
                            }
                        }
                    }
                }
                catch { }
            }
            EmitError("Timed out starting local media relay.");
        }

        private static void RunRelayStop()
        {
            try
            {
                if (File.Exists(RelayStateFile))
                {
                    var d = AsDict(Json.DeserializeObject(File.ReadAllText(RelayStateFile, Encoding.UTF8)));
                    if (d != null)
                    {
                        int port = (int)Lng(d, "port", 0);
                        string token = Str(d, "token");
                        int pid = (int)Lng(d, "pid", 0);
                        if (port > 0 && !string.IsNullOrEmpty(token))
                        {
                            try
                            {
                                using (var tcp = new TcpClient())
                                {
                                    var ar = tcp.BeginConnect(IPAddress.Loopback, port, null, null);
                                    try
                                    {
                                        if (ar.AsyncWaitHandle.WaitOne(400))
                                        {
                                            tcp.EndConnect(ar);
                                            var st = tcp.GetStream();
                                            byte[] req = Encoding.ASCII.GetBytes("GET /shutdown?t=" + token + " HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n");
                                            st.Write(req, 0, req.Length);
                                        }
                                    }
                                    finally
                                    {
                                        try { ar.AsyncWaitHandle.Close(); } catch { }
                                    }
                                }
                            }
                            catch { }
                        }
                        if (pid > 0)
                        {
                            try
                            {
                                using (var p = Process.GetProcessById(pid))
                                {
                                    if (!p.HasExited && p.ProcessName.IndexOf("media-bridge", StringComparison.OrdinalIgnoreCase) >= 0)
                                    {
                                        if (!p.WaitForExit(300)) p.Kill();
                                    }
                                }
                            }
                            catch { }
                        }
                    }
                    try { File.Delete(RelayStateFile); } catch { }
                }
            }
            catch { }
            Emit(new Dictionary<string, object> { { "ok", true } });
        }

        private static void RunSetWallpaper(string imagePath)
        {
            if (string.IsNullOrWhiteSpace(imagePath) || !File.Exists(imagePath))
            {
                EmitError("Wallpaper image file not found.");
                return;
            }
            bool ok = SystemParametersInfoW(0x0014, 0, Path.GetFullPath(imagePath), 0x01 | 0x02);
            Emit(new Dictionary<string, object> { { "ok", ok }, { "path", Path.GetFullPath(imagePath) } });
        }

        // ── Entry Point ──

        private static int Main(string[] args)
        {
            Console.OutputEncoding = new UTF8Encoding(false);
            try { ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12 | (SecurityProtocolType)12288; }
            catch { ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12; }
            ServicePointManager.DefaultConnectionLimit = 16;

            string cmd = "";
            var opt = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            var flags = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            var pos = new List<string>();

            for (int i = 0; i < args.Length; i++)
            {
                string a = args[i];
                if (a.StartsWith("--"))
                {
                    string k = a.Substring(2);
                    if (k == "refresh" || k == "random")
                    {
                        flags.Add(k);
                    }
                    else if (i + 1 < args.Length)
                    {
                        opt[k] = args[++i];
                    }
                }
                else if (string.IsNullOrEmpty(cmd))
                {
                    cmd = a.ToLowerInvariant();
                }
                else
                {
                    pos.Add(a);
                }
            }

            Func<string, string, string> getOpt = (k, def) => opt.ContainsKey(k) ? opt[k] : def;
            Func<string, int, int> getInt = (k, def) => { int v; return opt.ContainsKey(k) && int.TryParse(opt[k], out v) ? v : def; };

            try
            {
                switch (cmd)
                {
                    case "watch-outside":
                        RunWatchOutside(pos.Count > 0 ? pos[0] : "MatterWallpapersManager");
                        break;
                    case "relay-start":
                        RunRelayStart(getInt("parent-pid", 0));
                        break;
                    case "relay-stop":
                        RunRelayStop();
                        break;
                    case "media-relay":
                        RunMediaRelayServer(getInt("parent-pid", 0));
                        break;
                    case "download":
                        RunDownload(getOpt("url", pos.Count > 0 ? pos[0] : ""), getOpt("dest", pos.Count > 1 ? pos[1] : ""), getOpt("referer", ""), getOpt("proxy", ""));
                        break;
                    case "set-wallpaper":
                        RunSetWallpaper(getOpt("path", pos.Count > 0 ? pos[0] : ""));
                        break;
                    case "pw-login":
                        RunPawLogin(DecodeB64OrRaw(getOpt("username", "")), DecodeB64OrRaw(getOpt("password", "")), DecodeB64OrRaw(getOpt("cookie", "")));
                        break;
                    case "pw-logout":
                        try { if (File.Exists(PawSessionFile)) File.Delete(PawSessionFile); } catch { }
                        Emit(new Dictionary<string, object> { { "ok", true }, { "loggedIn", false } });
                        break;
                    case "pw-status":
                        RunPawStatus();
                        break;
                    case "pw-posts":
                        RunPawPosts(DecodeB64OrRaw(getOpt("q", "")), DecodeB64OrRaw(getOpt("tag", "")), getInt("o", 0), getOpt("service", ""), ParseCsvSet(getOpt("hide-creators", "")));
                        break;
                    case "pw-popular":
                        RunPawPopular(getOpt("period", "recent"), getOpt("date", ""), getInt("o", 0), ParseCsvSet(getOpt("hide-creators", "")));
                        break;
                    case "pw-tags":
                        RunPawTags(DecodeB64OrRaw(getOpt("q", "")), getInt("limit", 120));
                        break;
                    case "pw-creators":
                        RunPawCreators(DecodeB64OrRaw(getOpt("q", "")), getOpt("service", ""), getOpt("sort", "favorited"), getOpt("order", "desc"), getInt("page", 1), getInt("limit", 48), flags.Contains("refresh"), ParseCsvSet(getOpt("hide-creators", "")), ParseCsvSet(getOpt("only-hidden", "")));
                        break;
                    case "pw-creator-profile":
                        RunPawCreatorProfile(getOpt("service", ""), getOpt("id", ""));
                        break;
                    case "pw-creator-posts":
                        RunPawCreatorPosts(getOpt("service", ""), getOpt("id", ""), DecodeB64OrRaw(getOpt("q", "")), DecodeB64OrRaw(getOpt("tag", "")), getInt("o", 0));
                        break;
                    case "pw-post":
                        RunPawPostDetail(getOpt("service", ""), getOpt("id", ""), getOpt("post-id", ""));
                        break;
                    case "pw-fav-creator":
                        RunPawFavAction("creator", getOpt("service", ""), getOpt("id", ""), "", getOpt("action", "add"));
                        break;
                    case "pw-fav-post":
                        RunPawFavAction("post", getOpt("service", ""), getOpt("id", ""), getOpt("post-id", ""), getOpt("action", "add"));
                        break;
                    case "pw-favorites":
                    {
                        var sess = LoadPawSession();
                        if (string.IsNullOrEmpty(sess.Cookie)) { EmitError("Sign in to Pawchive to view account favorites.", true); break; }
                        var nm = LoadPawCreatorNameMapIfCached();
                        int st; string er;
                        string ft = getOpt("type", "artist");
                        var list = FetchPawAccountFavorites(sess.Cookie, ft, nm, out st, out er);
                        if (st != 200) { EmitError(er, st == 401 || st == 302); break; }
                        var hid = ParseCsvSet(getOpt("hide-creators", ""));
                        if (hid.Count > 0)
                            list = list.FindAll(x => !hid.Contains(Convert.ToString(x.ContainsKey("creatorKey") ? x["creatorKey"] : x["key"])));
                        Emit(new Dictionary<string, object> { { "ok", true }, { "type", ft }, { "items", list } });
                        break;
                    }
                    case "pw-random":
                        RunPawRandom(getOpt("kind", "post"));
                        break;
                    case "pw-hash":
                        RunPawHashLookup(getOpt("hash", ""), getOpt("file", ""));
                        break;
                    case "pw-flag":
                    {
                        string svc = getOpt("service", "").Trim().ToLowerInvariant();
                        string cid = getOpt("id", "").Trim();
                        string pid = getOpt("post-id", "").Trim();
                        var r = SendHttp("POST", PAW_BASE + "/api/v1/" + Uri.EscapeDataString(svc) + "/user/" + Uri.EscapeDataString(cid) + "/post/" + Uri.EscapeDataString(pid) + "/flag");
                        if (r.StatusCode == 201 || r.StatusCode == 200 || r.StatusCode == 409)
                            Emit(new Dictionary<string, object> { { "ok", true }, { "alreadyFlagged", r.StatusCode == 409 } });
                        else
                            EmitError(r.Error ?? ("HTTP " + r.StatusCode));
                        break;
                    }
                    case "db-login":
                        RunDbLogin(DecodeB64OrRaw(getOpt("login", "")), DecodeB64OrRaw(getOpt("api-key", "")), getOpt("base-url", ""), opt.ContainsKey("proxy") ? opt["proxy"] : null);
                        break;
                    case "db-logout":
                    {
                        var a = LoadDbAuth();
                        a.Login = ""; a.ApiKey = ""; a.UserId = 0;
                        SaveDbAuth(a);
                        Emit(new Dictionary<string, object> { { "ok", true }, { "loggedIn", false } });
                        break;
                    }
                    case "db-config":
                    {
                        var a = LoadDbAuth();
                        if (opt.ContainsKey("base-url") && !string.IsNullOrWhiteSpace(opt["base-url"]))
                            a.BaseUrl = opt["base-url"].Trim().TrimEnd('/');
                        if (opt.ContainsKey("proxy"))
                            a.Proxy = opt["proxy"].Trim();
                        if (opt.ContainsKey("auto-dns"))
                        {
                            string ad = opt["auto-dns"].Trim().ToLowerInvariant();
                            a.AutoDns = (ad != "0" && ad != "false" && ad != "off");
                        }
                        SaveDbAuth(a);
                        Emit(new Dictionary<string, object> { { "ok", true }, { "baseUrl", a.BaseUrl }, { "proxy", a.Proxy }, { "autoDns", a.AutoDns } });
                        break;
                    }
                    case "db-status":
                        RunDbStatus();
                        break;
                    case "db-posts":
                        RunDbPosts(DecodeB64OrRaw(getOpt("tags", "")), getInt("page", 1), getInt("limit", 40), flags.Contains("random"));
                        break;
                    case "db-popular":
                        RunDbPopular(getOpt("kind", "popular"), getOpt("scale", "day"), getOpt("date", ""), getInt("page", 1), getInt("limit", 40));
                        break;
                    case "db-post":
                        RunDbPostDetail(getOpt("id", ""));
                        break;
                    case "db-autocomplete":
                        RunDbAutocomplete(DecodeB64OrRaw(getOpt("q", "")), getOpt("type", "tag_query"));
                        break;
                    case "db-fav":
                        RunDbFav(getOpt("id", ""), getOpt("action", "add"));
                        break;
                    case "db-vote":
                        RunDbVote(getOpt("id", ""), getInt("score", 1));
                        break;
                    case "db-fav-groups":
                        RunDbFavGroups();
                        break;
                    case "db-fav-group-op":
                        RunDbFavGroupOp(getOpt("group-id", ""), getOpt("post-id", ""), getOpt("action", "add"));
                        break;
                    case "db-pools":
                        RunDbPools(DecodeB64OrRaw(getOpt("q", "")), getInt("page", 1), getInt("limit", 30));
                        break;
                    case "db-artists":
                        RunDbArtists(DecodeB64OrRaw(getOpt("q", "")), getInt("page", 1), getInt("limit", 30));
                        break;
                    case "db-saved-searches":
                        RunDbSavedSearches();
                        break;
                    case "db-wiki":
                        RunDbWiki(DecodeB64OrRaw(getOpt("title", "")));
                        break;
                    case "db-blacklist-sync":
                        RunDbBlacklistSync(getOpt("tags", ""));
                        break;
                    default:
                        EmitError("Unknown command: " + cmd);
                        break;
                }
            }
            catch (Exception ex)
            {
                EmitError(ex.Message);
            }
            return 0;
        }
    }
}
