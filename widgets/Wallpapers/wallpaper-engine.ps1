# Wallpaper Engine bridge for YASB Wallpapers widget.
# Detects Wallpaper Engine installation & Workshop/My/Default projects,
# ensures the Steamworks ISteamUGC native bridge (we-steam-bridge.exe) is compiled,
# detects whether a live WE wallpaper is actively rendered on the desktop,
# reads/applies per-wallpaper properties live (-control applyProperties),
# runs playback controls (play/pause/mute/unmute/stop/openUI),
# reads/updates global Wallpaper Engine settings in config.json,
# applies WE wallpapers (optionally running Matugen on their preview image),
# and closes active WE wallpapers cleanly when switching back to static images.
#
# Modes:
#   -Scan                             Print JSON catalog + bridge path + WE status + global settings
#   -Apply <project.json>             Open wallpaper in WE (-Monitor -1 for all, >=0 for specific)
#                                     Optional -Preview <path>, -RunMatugen, -Paused (keep paused), -Muted (keep muted)
#   -Close [-Monitor <int>]           Close active WE wallpaper(s) without exiting WE
#   -GetProperties <project.json>     Read custom + built-in properties and current values
#   -ApplyProperties <json>           Apply properties live via -control applyProperties
#   -Control <cmd>                    pause | play | stop | mute | unmute | nextWallpaper | openUI
#   -GetGlobalSettings                Read global Wallpaper Engine settings from config.json
#   -SetAutostart <true|false>        Sync WE's autostart flag with the last-applied intent
#   -SetStatic <image>                Set a static wallpaper straight via SPI (no transition)
#   -SetGlobalSettings <json>         Save global WE settings to config.json (restarts WE cleanly)
#   -OptimizeForMatter                Configure WE config.json so it does not interfere with Matter
#   -BuildBridge                      Compile/verify we-steam-bridge.exe without scanning Workshop
param(
    [switch]$Scan,
    [switch]$BuildBridge,
    [string]$Apply = "",
    [int]$Monitor = -1,
    [int]$ScreenCount = 1,
    [string]$Preview = "",
    [string]$OldFrame = "",
    [switch]$RunMatugen,
    [switch]$Paused,
    [switch]$Muted,
    [switch]$Close,
    [string]$GetProperties = "",
    [string]$ApplyProperties = "",
    [string]$Project = "",
    [string]$Control = "",
    [switch]$GetGlobalSettings,
    [string]$SetGlobalSettings = "",
    [switch]$OptimizeForMatter,
    [string]$SetAutostart = "",
    [string]$SetStatic = "",
    [string]$ScanMtimes = "",
    [string]$GenFile = "",
    [int64]$Gen = 0
)

$ErrorActionPreference = "SilentlyContinue"
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)

# Escape non-ASCII chars as \uXXXX so JSON stdout survives any Windows codepage intact.
function ConvertTo-AsciiJson($Obj, [int]$Depth = 8) {
    $json = $Obj | ConvertTo-Json -Depth $Depth -Compress
    if (-not $json) { return "{}" }
    if ($json -notmatch '[^\x00-\x7F]') { return $json }
    return [regex]::Replace($json, '[^\x00-\x7F]', { param($m) '\u{0:x4}' -f [int][char]$m.Value[0] })
}

function Decode-JsonArg([string]$Raw) {
    if (-not $Raw) { return "" }
    $t = $Raw.Trim()
    if ($t.StartsWith("b64:", [System.StringComparison]::OrdinalIgnoreCase)) {
        try {
            $bytes = [System.Convert]::FromBase64String($t.Substring(4))
            return [System.Text.Encoding]::UTF8.GetString($bytes).Trim()
        } catch {
            return ""
        }
    }
    return $t
}

function Normalize-FullPath([string]$Path) {
    if (-not $Path) { return "" }
    $p = $Path.Trim() -replace '/', '\'
    try { $p = [System.IO.Path]::GetFullPath($p) } catch {}
    return $p
}

function Invoke-WeExeRaw([string]$ExePath, [string]$RawArguments, [int]$TimeoutMs = 8000) {
    if (-not $ExePath -or -not (Test-Path -LiteralPath $ExePath)) { return $false }
    $p = $null
    try {
        # UseShellExecute=$true avoids inheriting PowerShell's stdout/stderr pipes into WE / CEF children
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $ExePath
        $psi.Arguments = $RawArguments
        $psi.UseShellExecute = $true
        $psi.WindowStyle = [System.Diagnostics.ProcessWindowStyle]::Hidden
        $p = [System.Diagnostics.Process]::Start($psi)
        if ($p) {
            return [bool]$p.WaitForExit($TimeoutMs)
        }
    } catch {} finally {
        if ($p) { $p.Dispose() }
    }
    return $false
}

function Ensure-SteamBridgeExe {
    $srcPath = Join-Path $PSScriptRoot "we-steam-bridge.cs"
    if (-not (Test-Path -LiteralPath $srcPath)) { return "" }

    $outDir = Join-Path $env:LOCALAPPDATA "YASB\data\Wallpapers"
    if (-not (Test-Path -LiteralPath $outDir)) {
        New-Item -ItemType Directory -Force -Path $outDir | Out-Null
    }
    $exePath = Join-Path $outDir "we-steam-bridge.exe"

    # Best-effort prune leftover rotated old binaries
    Get-ChildItem -LiteralPath $outDir -Filter "we-steam-bridge.old.*.exe" -ErrorAction SilentlyContinue | ForEach-Object {
        Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue
    }
    $legacyOld = Join-Path $outDir "we-steam-bridge.old.exe"
    if (Test-Path -LiteralPath $legacyOld) {
        Remove-Item -LiteralPath $legacyOld -Force -ErrorAction SilentlyContinue
    }

    $hashFile = "$exePath.sha256"
    $srcHash = ""
    try {
        $sha = [System.Security.Cryptography.SHA256]::Create()
        try {
            $bytes = [System.IO.File]::ReadAllBytes($srcPath)
            $srcHash = [System.BitConverter]::ToString($sha.ComputeHash($bytes)).Replace("-", "").ToLowerInvariant()
        } finally {
            $sha.Dispose()
        }
    } catch {}

    $needsBuild = $true
    if (Test-Path -LiteralPath $exePath) {
        try {
            $exeLen = (Get-Item -LiteralPath $exePath).Length
            $savedHash = ""
            if (Test-Path -LiteralPath $hashFile) {
                $savedHash = ([System.IO.File]::ReadAllText($hashFile)).Trim().ToLowerInvariant()
            }
            if ($exeLen -gt 8192 -and $srcHash -ne "" -and $savedHash -eq $srcHash) {
                $needsBuild = $false
            } elseif ($exeLen -gt 8192 -and $srcHash -eq "" -and (Get-Item -LiteralPath $exePath).LastWriteTimeUtc -ge (Get-Item -LiteralPath $srcPath).LastWriteTimeUtc) {
                $needsBuild = $false
            }
        } catch {}
    }

    $buildOk = (-not $needsBuild)
    if ($needsBuild) {
        $cscCandidates = @(
            "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe",
            "C:\Windows\Microsoft.NET\Framework\v4.0.30319\csc.exe"
        )
        $csc = $cscCandidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
        if ($csc) {
            $tmpExe = Join-Path $outDir "we-steam-bridge.$PID.tmp.exe"
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $csc
            $psi.Arguments = "/nologo /platform:x64 /optimize+ /r:System.Drawing.dll `"/out:$tmpExe`" `"$srcPath`""
            $psi.UseShellExecute = $false
            $psi.CreateNoWindow = $true
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $p = $null
            $outEvent = $null
            $errEvent = $null
            try {
                $p = New-Object System.Diagnostics.Process
                $p.StartInfo = $psi
                # Drain stdout/stderr asynchronously so warnings never deadlock or corrupt caller JSON stdout
                $outEvent = Register-ObjectEvent -InputObject $p -EventName OutputDataReceived -Action {}
                $errEvent = Register-ObjectEvent -InputObject $p -EventName ErrorDataReceived -Action {}
                if ($p.Start()) {
                    $p.BeginOutputReadLine()
                    $p.BeginErrorReadLine()
                    $exited = $p.WaitForExit(20000)
                    if ($exited) { $p.WaitForExit() }
                    if (-not $exited) {
                        try { $p.Kill() } catch {}
                    } elseif ($p.ExitCode -eq 0 -and (Test-Path -LiteralPath $tmpExe)) {
                        try {
                            Move-Item -LiteralPath $tmpExe -Destination $exePath -Force -ErrorAction Stop
                            $buildOk = $true
                        } catch {
                            $oldName = "we-steam-bridge.old.$PID.exe"
                            $oldExe = Join-Path $outDir $oldName
                            Remove-Item -LiteralPath $oldExe -Force -ErrorAction SilentlyContinue
                            try {
                                Rename-Item -LiteralPath $exePath -NewName $oldName -Force -ErrorAction Stop
                                Move-Item -LiteralPath $tmpExe -Destination $exePath -Force -ErrorAction Stop
                                $buildOk = $true
                            } catch {}
                        }
                        if ($buildOk -and $srcHash -ne "") {
                            try { [System.IO.File]::WriteAllText($hashFile, $srcHash, [System.Text.UTF8Encoding]::new($false)) } catch {}
                        }
                    }
                }
            } catch {} finally {
                if ($outEvent) { Unregister-Event -SourceIdentifier $outEvent.Name -ErrorAction SilentlyContinue; Remove-Job -Id $outEvent.Id -Force -ErrorAction SilentlyContinue }
                if ($errEvent) { Unregister-Event -SourceIdentifier $errEvent.Name -ErrorAction SilentlyContinue; Remove-Job -Id $errEvent.Id -Force -ErrorAction SilentlyContinue }
                if ($p) { $p.Dispose() }
                if (Test-Path -LiteralPath $tmpExe) {
                    Remove-Item -LiteralPath $tmpExe -Force -ErrorAction SilentlyContinue
                }
            }
        }
    }

    if ($buildOk -and (Test-Path -LiteralPath $exePath)) { return (Normalize-FullPath $exePath) }
    if (Test-Path -LiteralPath $exePath) { return (Normalize-FullPath $exePath) }
    return ""
}

function Get-SteamLibraryPaths {
    $libs = New-Object System.Collections.Generic.List[string]
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

    $steamCandidates = New-Object System.Collections.Generic.List[string]
    foreach ($regPath in @(
        "HKCU:\Software\Valve\Steam",
        "HKLM:\SOFTWARE\WOW6432Node\Valve\Steam",
        "HKLM:\SOFTWARE\Valve\Steam"
    )) {
        $props = Get-ItemProperty -Path $regPath -ErrorAction SilentlyContinue
        if ($props) {
            foreach ($propName in @("SteamPath", "InstallPath")) {
                $val = $props.$propName
                if ($val -and (Test-Path -LiteralPath $val)) {
                    $steamCandidates.Add((Normalize-FullPath $val))
                }
            }
        }
    }
    foreach ($fallback in @("C:\Program Files (x86)\Steam", "C:\Program Files\Steam")) {
        if (Test-Path -LiteralPath $fallback) { $steamCandidates.Add($fallback) }
    }

    foreach ($root in $steamCandidates) {
        if ($seen.Add($root)) { $libs.Add($root) }
        $vdf = Join-Path $root "steamapps\libraryfolders.vdf"
        if (Test-Path -LiteralPath $vdf) {
            try {
                $raw = [System.IO.File]::ReadAllText($vdf, [System.Text.Encoding]::UTF8)
                $matches = [regex]::Matches($raw, '"path"\s+"([^"]+)"')
                foreach ($m in $matches) {
                    $libPath = $m.Groups[1].Value -replace '\\\\', '\'
                    $libPath = Normalize-FullPath $libPath
                    if ($libPath -and (Test-Path -LiteralPath $libPath) -and $seen.Add($libPath)) {
                        $libs.Add($libPath)
                    }
                }
            } catch {}
        }
    }
    return $libs
}

function Find-WallpaperEngine {
    $dir = ""
    $exe = ""

    # 1. Running process
    $proc = Get-Process -Name "wallpaper64", "wallpaper32" -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($proc -and $proc.Path -and (Test-Path -LiteralPath $proc.Path)) {
        $exe = Normalize-FullPath $proc.Path
        $dir = Split-Path -Parent $exe
    }

    # 2. Registry
    if (-not $dir) {
        $weReg = Get-ItemProperty -Path "HKCU:\Software\WallpaperEngine" -ErrorAction SilentlyContinue
        if ($weReg -and $weReg.installDirectory -and (Test-Path -LiteralPath $weReg.installDirectory)) {
            $dir = Normalize-FullPath $weReg.installDirectory
        }
    }
    if (-not $dir) {
        foreach ($u in @(
            "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Steam App 431960",
            "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\Steam App 431960"
        )) {
            $item = Get-ItemProperty -Path $u -ErrorAction SilentlyContinue
            if ($item -and $item.InstallLocation -and (Test-Path -LiteralPath $item.InstallLocation)) {
                $dir = Normalize-FullPath $item.InstallLocation
                break
            }
        }
    }

    # 3. Steam library folders
    $steamLibs = Get-SteamLibraryPaths
    if (-not $dir) {
        foreach ($lib in $steamLibs) {
            $cand = Join-Path $lib "steamapps\common\wallpaper_engine"
            if (Test-Path -LiteralPath $cand) {
                $dir = Normalize-FullPath $cand
                break
            }
        }
    }

    if ($dir -and -not $exe) {
        $x64 = Join-Path $dir "wallpaper64.exe"
        $x86 = Join-Path $dir "wallpaper32.exe"
        if ([Environment]::Is64BitOperatingSystem -and (Test-Path -LiteralPath $x64)) {
            $exe = $x64
        } elseif (Test-Path -LiteralPath $x86) {
            $exe = $x86
        } elseif (Test-Path -LiteralPath $x64) {
            $exe = $x64
        }
    }

    $running = [bool](Get-Process -Name "wallpaper64", "wallpaper32" -ErrorAction SilentlyContinue)
    return [PSCustomObject]@{
        Installed  = [bool]($dir -and $exe)
        Running    = $running
        Dir        = $dir
        Exe        = $exe
        ConfigPath = if ($dir) { Join-Path $dir "config.json" } else { "" }
        SteamLibs  = $steamLibs
    }
}

# Check whether Wallpaper Engine currently has a visible live wallpaper window
# parented under Progman or WorkerW (returns $false after -control closeWallpaper).
function Test-WeDesktopWindowActive {
    if (-not (Get-Process -Name "wallpaper64", "wallpaper32" -ErrorAction SilentlyContinue)) {
        return $false
    }
    # Fast path (~25ms): probe via already-compiled native we-steam-bridge.exe (avoids 1.4s Add-Type csc.exe compile)
    $fastBridge = Join-Path $env:LOCALAPPDATA "YASB\data\Wallpapers\we-steam-bridge.exe"
    if (Test-Path -LiteralPath $fastBridge) {
        try {
            $out = & $fastBridge probe-active 2>$null
            if ($out) {
                $p = $out | ConvertFrom-Json
                if ($p -and $p.ok) { return [bool]$p.active }
            }
        } catch {}
    }
    if (-not ("YasbWpeProbe" -as [type])) {
        Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
using System.Text;

public static class YasbWpeProbe {
    private delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern IntPtr FindWindowW(string lpClassName, string lpWindowName);

    [DllImport("user32.dll")]
    private static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);

    [DllImport("user32.dll")]
    private static extern bool EnumChildWindows(IntPtr hWndParent, EnumWindowsProc lpEnumFunc, IntPtr lParam);

    [DllImport("user32.dll")]
    private static extern bool IsWindowVisible(IntPtr hWnd);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int GetClassNameW(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int GetWindowTextW(IntPtr hWnd, StringBuilder lpString, int nMaxCount);

    private static bool IsWpeLiveChild(IntPtr ch) {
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

    public static bool HasActiveWallpaper() {
        bool found = false;
        EnumWindowsProc childCb = (ch, lp) => {
            if (IsWpeLiveChild(ch)) {
                found = true;
                return false;
            }
            return true;
        };

        IntPtr progman = FindWindowW("Progman", null);
        if (progman != IntPtr.Zero) {
            EnumChildWindows(progman, childCb, IntPtr.Zero);
            if (found) return true;
        }

        EnumWindows((hwnd, lp) => {
            var cls = new StringBuilder(64);
            GetClassNameW(hwnd, cls, cls.Capacity);
            if (cls.ToString() == "WorkerW") {
                EnumChildWindows(hwnd, childCb, IntPtr.Zero);
                if (found) return false;
            }
            return true;
        }, IntPtr.Zero);

        return found;
    }

    public static bool HasTrayWindow() {
        return FindWindowW("WPETrayWindow", null) != IntPtr.Zero;
    }
}
"@ -ErrorAction SilentlyContinue
    }
    try {
        return [YasbWpeProbe]::HasActiveWallpaper()
    } catch {
        return $false
    }
}

function Test-WeTrayWindow {
    $fastBridge = Join-Path $env:LOCALAPPDATA "YASB\data\Wallpapers\we-steam-bridge.exe"
    if (Test-Path -LiteralPath $fastBridge) {
        try {
            $out = & $fastBridge probe-active 2>$null
            if ($out) {
                $p = $out | ConvertFrom-Json
                if ($p -and $p.ok) { return [bool]$p.hasTray }
            }
        } catch {}
    }
    try {
        if ("YasbWpeProbe" -as [type]) {
            return [YasbWpeProbe]::HasTrayWindow()
        }
    } catch {}
    return $false
}

function Get-WeHdPreviewInfo([string]$ProjectDir) {
    if (-not $ProjectDir) { return $null }
    try {
        $norm = (Normalize-FullPath $ProjectDir).TrimEnd('\', '/').ToLowerInvariant()
        $md5 = [System.Security.Cryptography.MD5]::Create()
        try {
            $bytes = [System.Text.Encoding]::UTF8.GetBytes($norm)
            $hash = $md5.ComputeHash($bytes)
            $key = ([System.BitConverter]::ToString($hash).Replace("-", "").ToLowerInvariant()).Substring(0, 16)
        } finally {
            $md5.Dispose()
        }
        $cdir = Join-Path $env:LOCALAPPDATA "YASB\data\Wallpapers\we_hd_previews"
        $ext = Join-Path $cdir ($key + "_ext.jpg")
        $anim = Join-Path $cdir ($key + "_anim.webp")
        $clip = Join-Path $cdir ($key + "_clip.mp4")
        $none = Join-Path $cdir ($key + "_anim.none")
        $extItem = if (Test-Path -LiteralPath $ext) { Get-Item -LiteralPath $ext -ErrorAction SilentlyContinue } else { $null }
        $animItem = if (Test-Path -LiteralPath $anim) { Get-Item -LiteralPath $anim -ErrorAction SilentlyContinue } else { $null }
        $clipItem = if (Test-Path -LiteralPath $clip) { Get-Item -LiteralPath $clip -ErrorAction SilentlyContinue } else { $null }
        $hasExt = [bool]($extItem -and $extItem.Length -gt 5000)
        $hasAnim = [bool]($animItem -and $animItem.Length -gt 6000)
        $hasClip = [bool]($clipItem -and $clipItem.Length -gt 16384)
        $hasNone = Test-Path -LiteralPath $none
        if ($hasExt -or $hasAnim -or $hasClip -or $hasNone) {
            $epoch = [datetime]"1970-01-01T00:00:00Z"
            $revMs = [int64]0
            if ($hasExt) {
                $ms = [int64]($extItem.LastWriteTimeUtc - $epoch).TotalMilliseconds
                if ($ms -gt $revMs) { $revMs = $ms }
            }
            if ($hasAnim) {
                $ms = [int64]($animItem.LastWriteTimeUtc - $epoch).TotalMilliseconds
                if ($ms -gt $revMs) { $revMs = $ms }
            }
            if ($hasClip) {
                $ms = [int64]($clipItem.LastWriteTimeUtc - $epoch).TotalMilliseconds
                if ($ms -gt $revMs) { $revMs = $ms }
            }
            return @{
                Path          = if ($hasExt) { $ext } else { "" }
                AnimPath      = if ($hasAnim) { $anim } else { "" }
                ClipPath      = if ($hasClip) { $clip } else { "" }
                HasAnimMarker = $hasNone
                PreviewRev    = $revMs
                Quality       = if ($hasAnim) { "anim" } elseif ($hasClip) { "clip" } elseif ($hasExt) { "still" } else { "" }
            }
        }
    } catch {}
    return $null
}

function Resolve-PreviewPath([string]$Dir, [string]$DeclaredPreview, [switch]$SkipHd) {
    if (-not $SkipHd) {
        $hd = Get-WeHdPreviewInfo $Dir
        if ($hd -and $hd.Path) { return $hd.Path }
    }
    if ($DeclaredPreview) {
        $cand = Join-Path $Dir $DeclaredPreview
        if (Test-Path -LiteralPath $cand) { return (Normalize-FullPath $cand) }
    }
    foreach ($name in @("preview.jpg", "preview.png", "preview.gif", "preview.jpeg", "preview.webp")) {
        $cand = Join-Path $Dir $name
        if (Test-Path -LiteralPath $cand) { return (Normalize-FullPath $cand) }
    }
    $anyImg = Get-ChildItem -LiteralPath $Dir -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Extension -match '^\.(jpg|jpeg|png|webp|bmp|gif)$' } |
        Select-Object -First 1
    if ($anyImg) { return (Normalize-FullPath $anyImg.FullName) }
    return ""
}

function Resolve-RawPreviewPath([string]$Dir, [string]$DeclaredPreview) {
    if ($DeclaredPreview) {
        $cand = Join-Path $Dir $DeclaredPreview
        if (Test-Path -LiteralPath $cand) { return (Normalize-FullPath $cand) }
    }
    foreach ($name in @("preview.gif", "preview.jpg", "preview.png", "preview.jpeg", "preview.webp")) {
        $cand = Join-Path $Dir $name
        if (Test-Path -LiteralPath $cand) { return (Normalize-FullPath $cand) }
    }
    return ""
}

function Set-JsonProp($Obj, [string]$Name, $Val) {
    if ($Obj.PSObject.Properties[$Name]) {
        $Obj.$Name = $Val
    } else {
        $Obj | Add-Member -NotePropertyName $Name -NotePropertyValue $Val -Force
    }
}

function Test-WeProfileHasSelected($Entry) {
    if (-not $Entry -or -not $Entry.general -or -not $Entry.general.wallpaperconfig -or -not $Entry.general.wallpaperconfig.selectedwallpapers) {
        return $false
    }
    $sel = $Entry.general.wallpaperconfig.selectedwallpapers
    return [bool]($sel.PSObject.Properties | Where-Object { $_.Value -and $_.Value.file })
}

function Get-WeUserConfigEntry($Cfg) {
    if (-not $Cfg) { return $null }
    $curEntry = $null
    if ($env:USERNAME -and $Cfg.PSObject.Properties[$env:USERNAME]) {
        $curEntry = $Cfg.($env:USERNAME)
        # Wallpaper Engine keys config.json by Windows username: if the current
        # user's profile has a valid general.user section, always use it (even
        # when its selectedwallpapers is empty under static intent) rather than
        # falling through to another Windows user's stale profile.
        if ($curEntry -and $curEntry.general -and $curEntry.general.user) {
            return $curEntry
        }
    }
    foreach ($prop in $Cfg.PSObject.Properties) {
        if ($prop.Name -eq '?installdirectory') { continue }
        if ($prop.Value -and $prop.Value.general -and (Test-WeProfileHasSelected $prop.Value)) {
            return $prop.Value
        }
    }
    if ($curEntry -and $curEntry.general) {
        return $curEntry
    }
    foreach ($prop in $Cfg.PSObject.Properties) {
        if ($prop.Name -eq '?installdirectory') { continue }
        if ($prop.Value -and $prop.Value.general) {
            return $prop.Value
        }
    }
    return $null
}

function Get-WeUserConfigKey($Cfg) {
    if (-not $Cfg) { return "" }
    if ($env:USERNAME -and $Cfg.PSObject.Properties[$env:USERNAME]) {
        $cur = $Cfg.($env:USERNAME)
        if ($cur -and $cur.general -and $cur.general.user) { return [string]$env:USERNAME }
    }
    foreach ($prop in $Cfg.PSObject.Properties) {
        if ($prop.Name -eq '?installdirectory') { continue }
        if ($prop.Value -and $prop.Value.general -and (Test-WeProfileHasSelected $prop.Value)) {
            return [string]$prop.Name
        }
    }
    if ($env:USERNAME -and $Cfg.PSObject.Properties[$env:USERNAME] -and $Cfg.($env:USERNAME).general) {
        return [string]$env:USERNAME
    }
    foreach ($prop in $Cfg.PSObject.Properties) {
        if ($prop.Name -eq '?installdirectory') { continue }
        if ($prop.Value -and $prop.Value.general) { return [string]$prop.Name }
    }
    return ""
}

function Test-WeBrowseTransitionDisabled([string]$TransVal) {
    $t = if ($null -ne $TransVal) { $TransVal.Trim().ToLowerInvariant() } else { "" }
    return ($t -eq "" -or $t -eq "none" -or $t -eq "-1" -or $t -eq "-2")
}

function Get-WeBrowseFadeMsFromObj($BtObj) {
    if (-not $BtObj -or $null -eq $BtObj.transition) { return 0 }
    $tStr = ([string]$BtObj.transition).Trim()
    if (Test-WeBrowseTransitionDisabled $tStr) { return 0 }
    $rawFade = 1000
    if ($null -ne $BtObj.transitiontime) {
        $ttParsed = 0
        if ([int]::TryParse(([string]$BtObj.transitiontime).Trim(), [System.Globalization.NumberStyles]::Integer, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$ttParsed) -and $ttParsed -ge 0) {
            $rawFade = $ttParsed
        }
    }
    return [Math]::Min(3000, [Math]::Max(0, $rawFade))
}

function Test-HasYasbAppRules($UserObj) {
    if (-not $UserObj -or -not $UserObj.PSObject.Properties["apprules"] -or $null -eq $UserObj.apprules) {
        return $false
    }
    foreach ($cond in @("fullscreen", "maximized", "focused")) {
        $found = $false
        foreach ($r in @($UserObj.apprules)) {
            if ($r -and ([string]$r.executable -ieq "yasb.exe") -and ([string]$r.condition -ieq $cond) -and ([string]$r.action -ieq "run")) {
                $found = $true
                break
            }
        }
        if (-not $found) { return $false }
    }
    return $true
}

function Merge-YasbAppRules($UserObj) {
    $existing = New-Object System.Collections.Generic.List[object]
    if ($UserObj.PSObject.Properties["apprules"] -and $null -ne $UserObj.apprules) {
        foreach ($r in @($UserObj.apprules)) {
            if ($null -ne $r) { $existing.Add($r) }
        }
    }
    $changed = $false
    foreach ($cond in @("fullscreen", "maximized", "focused")) {
        $matched = $null
        foreach ($r in $existing) {
            if ($r -and ([string]$r.executable -ieq "yasb.exe") -and ([string]$r.condition -ieq $cond)) {
                $matched = $r
                break
            }
        }
        if ($null -ne $matched) {
            if ([string]$matched.action -ine "run") {
                Set-JsonProp $matched "action" "run"
                $changed = $true
            }
        } else {
            $existing.Add([PSCustomObject]@{
                executable = "yasb.exe"
                condition  = $cond
                action     = "run"
            })
            $changed = $true
        }
    }
    if ($changed) {
        [object[]]$arr = $existing.ToArray()
        Set-JsonProp $UserObj "apprules" $arr
    }
    return $changed
}

function Get-GlobalSettingsObj([string]$ConfigPath, $ParsedConfig = $null) {
    $defaults = @{
        fps                  = 60
        playbackmaximized    = "pause"
        playbackfullscreen   = "pause"
        playbackfocus        = "run"
        playbackonbattery    = "pause"
        playbackaudio        = "run"
        msaa                 = "none"
        postprocessing       = "enabled"
        resolution           = "full"
        reflection           = $true
        videoaudiooutput     = $true
        autostart            = $true
        adjustdwmcolormode   = "disabled"
        overridewallpaper    = $false
        slideshowkiller      = $false
        browseTransition     = "none"
        browseTransitionTime = 0
        hasYasbAppRules      = $false
        matterCompatible     = $true
        matterConflicts      = @()
    }
    if (-not $ParsedConfig -and (-not $ConfigPath -or -not (Test-Path -LiteralPath $ConfigPath))) { return $defaults }
    try {
        $cfg = if ($null -ne $ParsedConfig) { $ParsedConfig } else { ([System.IO.File]::ReadAllText($ConfigPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json) }
        $userEntry = Get-WeUserConfigEntry $cfg
        if ($userEntry -and $userEntry.general -and $userEntry.general.user) {
            $u = $userEntry.general.user
            foreach ($k in @(
                "fps", "playbackmaximized", "playbackfullscreen", "playbackfocus",
                "playbackonbattery", "playbackaudio", "msaa", "postprocessing",
                "resolution", "reflection", "videoaudiooutput", "autostart",
                "adjustdwmcolormode", "overridewallpaper", "slideshowkiller"
            )) {
                if ($u.PSObject.Properties[$k] -and $null -ne $u.$k) {
                    $defaults[$k] = $u.$k
                }
            }
            $bt = if ($u.PSObject.Properties["browsetransition"]) { $u.browsetransition } else { $null }
            if ($bt -and $null -ne $bt.transition -and ([string]$bt.transition).Trim() -ne "") {
                $defaults["browseTransition"] = ([string]$bt.transition).Trim()
            } else {
                $defaults["browseTransition"] = "none"
            }
            $defaults["browseTransitionTime"] = Get-WeBrowseFadeMsFromObj $bt
            $hasRules = Test-HasYasbAppRules $u
            $defaults["hasYasbAppRules"] = $hasRules

            $conflicts = New-Object System.Collections.Generic.List[string]
            if (-not (Test-WeBrowseTransitionDisabled $defaults["browseTransition"]) -and [int]$defaults["browseTransitionTime"] -gt 0) {
                $conflicts.Add("WE browse fade transition ($($defaults['browseTransitionTime'])ms)")
            }
            if ([bool]$defaults["overridewallpaper"]) {
                $conflicts.Add("Override Windows wallpaper image enabled")
            }
            if (([string]$defaults["adjustdwmcolormode"]).Trim().ToLowerInvariant() -notin @("", "disabled")) {
                $conflicts.Add("Adjust Windows color enabled")
            }
            if ([bool]$defaults["slideshowkiller"]) {
                $conflicts.Add("Remove Windows Slideshow fade enabled")
            }
            if (([string]$defaults["playbackfocus"]).Trim().ToLowerInvariant() -ne "run") {
                $conflicts.Add("Other app focused set to '$($defaults['playbackfocus'])'")
            }
            if (([string]$defaults["playbackmaximized"]).Trim().ToLowerInvariant() -like "stop*") {
                $conflicts.Add("App maximized set to Stop")
            }
            if (([string]$defaults["playbackfullscreen"]).Trim().ToLowerInvariant() -like "stop*") {
                $conflicts.Add("App fullscreen set to Stop")
            }
            if (-not $hasRules) {
                $conflicts.Add("Missing yasb.exe Keep Running app rules")
            }
            $defaults["matterConflicts"] = @($conflicts.ToArray())
            $defaults["matterCompatible"] = ($conflicts.Count -eq 0)
        }
    } catch {}
    return $defaults
}

function Save-WeConfigJson($Cfg, [string]$ConfigPath) {
    if (-not $Cfg -or -not $ConfigPath) { return $false }
    $tmpCfg = "$ConfigPath.$PID.tmp"
    try {
        if (Test-Path -LiteralPath $ConfigPath) {
            Copy-Item -LiteralPath $ConfigPath -Destination ($ConfigPath + ".yasb.bak") -Force
        }
        # Depth 100 preserves deeply nested wproperties/playlists (observed depth >= 8)
        $outJson = $Cfg | ConvertTo-Json -Depth 100
        if (-not $outJson -or $outJson.Length -lt 2) { return $false }
        [System.IO.File]::WriteAllText($tmpCfg, $outJson, [System.Text.UTF8Encoding]::new($false))
        Move-Item -LiteralPath $tmpCfg -Destination $ConfigPath -Force -ErrorAction Stop
        return $true
    } catch {
        return $false
    } finally {
        if (Test-Path -LiteralPath $tmpCfg) {
            Remove-Item -LiteralPath $tmpCfg -Force -ErrorAction SilentlyContinue
        }
    }
}

function Test-WeConfigHasSelectedWallpapers([string]$ConfigPath, $ParsedConfig = $null) {
    if (-not $ParsedConfig -and (-not $ConfigPath -or -not (Test-Path -LiteralPath $ConfigPath))) { return $false }
    try {
        $cfg = if ($null -ne $ParsedConfig) { $ParsedConfig } else { ([System.IO.File]::ReadAllText($ConfigPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json) }
        $userEntry = Get-WeUserConfigEntry $cfg
        return (Test-WeProfileHasSelected $userEntry)
    } catch {
        return $false
    }
}

function Set-WeAutostartValue([string]$ConfigPath, [bool]$Value, [switch]$ClearSelected) {
    if (-not $ConfigPath -or -not (Test-Path -LiteralPath $ConfigPath)) { return $false }
    try {
        $raw = [System.IO.File]::ReadAllText($ConfigPath, [System.Text.Encoding]::UTF8)
        $cfg = $raw | ConvertFrom-Json
        $userEntry = Get-WeUserConfigEntry $cfg
        if (-not $userEntry -or -not $userEntry.general -or -not $userEntry.general.user) { return $false }
        $u = $userEntry.general.user
        Set-JsonProp $u "autostart" $Value
        if ($ClearSelected) {
            if (-not $userEntry.general.PSObject.Properties["wallpaperconfig"] -or $null -eq $userEntry.general.wallpaperconfig) {
                Set-JsonProp $userEntry.general "wallpaperconfig" ([PSCustomObject]@{ selectedwallpapers = ([PSCustomObject]@{}) })
            } else {
                Set-JsonProp $userEntry.general.wallpaperconfig "selectedwallpapers" ([PSCustomObject]@{})
            }
        }
        return (Save-WeConfigJson $cfg $ConfigPath)
    } catch {
        return $false
    }
}

function Test-IsLastIntentWe {
    try {
        $intentFile = Join-Path $env:LOCALAPPDATA "YASB\data\Wallpapers\last_wallpaper_intent.json"
        if (Test-Path -LiteralPath $intentFile) {
            $intentObj = [System.IO.File]::ReadAllText($intentFile, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
            if ($intentObj -and $intentObj.kind -eq "we") { return $true }
        }
    } catch {}
    return $false
}

function Stop-WeProcess {
    # Graceful only: post WM_CLOSE to WPEEventWindow (WPETrayWindow ignores
    # WM_CLOSE and tray-only WE has MainWindowHandle == 0). WE exits cleanly,
    # flushes config.json, and resets HKCU\Software\WallpaperEngine\faultyShutdown
    # to 0 so the service does not relaunch it in -safe mode. Never force-kills.
    $procs = @(Get-Process -Name "wallpaper64", "wallpaper32" -ErrorAction SilentlyContinue)
    if ($procs.Count -eq 0) { return $true }

    # Fast path (~30ms): native we-steam-bridge.exe exit-we
    $fastBridge = Join-Path $env:LOCALAPPDATA "YASB\data\Wallpapers\we-steam-bridge.exe"
    if (Test-Path -LiteralPath $fastBridge) {
        try {
            $out = & $fastBridge exit-we --timeout 3500 2>$null
            if ($out) {
                $res = ($out -join "`n") | ConvertFrom-Json
                if ($res -and $res.ok -and [bool]$res.exited) { return $true }
            }
        } catch {}
        if (-not (Get-Process -Name "wallpaper64", "wallpaper32" -ErrorAction SilentlyContinue)) { return $true }
    }

    if (-not ("YasbWpeCloser" -as [type])) {
        Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;

public static class YasbWpeCloser {
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern IntPtr FindWindowW(string lpClassName, string lpWindowName);

    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool PostMessageW(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);

    public static bool PostEventWindowClose() {
        IntPtr h = FindWindowW("WPEEventWindow", null);
        if (h == IntPtr.Zero) return false;
        return PostMessageW(h, 0x0010U, IntPtr.Zero, IntPtr.Zero);
    }
}
"@ -ErrorAction SilentlyContinue
    }

    $sentClose = $false
    try {
        if ("YasbWpeCloser" -as [type]) {
            $sentClose = [bool][YasbWpeCloser]::PostEventWindowClose()
        }
    } catch {}
    if (-not $sentClose) {
        foreach ($proc in $procs) {
            try {
                if ($proc.CloseMainWindow()) { $sentClose = $true }
            } catch {}
        }
    }
    for ($i = 0; $i -lt 35; $i++) {
        if (-not (Get-Process -Name "wallpaper64", "wallpaper32" -ErrorAction SilentlyContinue)) {
            Start-Sleep -Milliseconds 120
            return $true
        }
        if ((-not $sentClose -or $i -eq 9 -or $i -eq 18) -and ("YasbWpeCloser" -as [type])) {
            try {
                if ([YasbWpeCloser]::PostEventWindowClose()) { $sentClose = $true }
            } catch {}
        }
        Start-Sleep -Milliseconds 100
    }
    return [bool](-not (Get-Process -Name "wallpaper64", "wallpaper32" -ErrorAction SilentlyContinue))
}

function Reset-WeFaultyShutdown {
    try {
        Set-ItemProperty -Path "HKCU:\Software\WallpaperEngine" -Name "faultyShutdown" -Value 0 -ErrorAction SilentlyContinue
    } catch {}
}

function Restart-WeProcess {
    # Last-resort stop for paths that must restart WE (explicit settings
    # save / autostart-on / -safe recovery): graceful WM_CLOSE first, and
    # only if WE ignored it, force-kill — then clear the faulty-shutdown
    # flag that a force-kill would otherwise leave behind. Boot/static
    # paths must never call this.
    if (Stop-WeProcess) { return $true }
    Get-Process -Name "wallpaper64", "wallpaper32" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    for ($i = 0; $i -lt 15; $i++) {
        if (-not (Get-Process -Name "wallpaper64", "wallpaper32" -ErrorAction SilentlyContinue)) { break }
        Start-Sleep -Milliseconds 150
    }
    Reset-WeFaultyShutdown
    return [bool](-not (Get-Process -Name "wallpaper64", "wallpaper32" -ErrorAction SilentlyContinue))
}

function Get-ActiveWeFromConfig([string]$ConfigPath, $ParsedConfig = $null) {
    $result = [PSCustomObject]@{
        ActiveDir         = ""
        ActiveProjectPath = ""
        ActivePreviewPath = ""
        ActiveTitle       = ""
        Monitors          = @{}
    }
    if (-not $ParsedConfig -and (-not $ConfigPath -or -not (Test-Path -LiteralPath $ConfigPath))) { return $result }

    try {
        $cfg = if ($null -ne $ParsedConfig) { $ParsedConfig } else { ([System.IO.File]::ReadAllText($ConfigPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json) }
        $userEntry = Get-WeUserConfigEntry $cfg
        $sel = if ($userEntry -and $userEntry.general -and $userEntry.general.wallpaperconfig) {
            $userEntry.general.wallpaperconfig.selectedwallpapers
        } else { $null }
        if (-not $userEntry) {
            foreach ($prop in $cfg.PSObject.Properties) {
                if ($prop.Name -eq '?installdirectory') { continue }
                $candSel = if ($prop.Value -and $prop.Value.general -and $prop.Value.general.wallpaperconfig) {
                    $prop.Value.general.wallpaperconfig.selectedwallpapers
                } else { $null }
                if ($candSel -and ($candSel.PSObject.Properties | Where-Object { $_.Value -and $_.Value.file })) {
                    $sel = $candSel
                    break
                }
            }
        }
        if (-not $sel) { return $result }

        $primaryFile = ""
        foreach ($m in $sel.PSObject.Properties) {
            if (-not $m.Value -or -not $m.Value.file) { continue }
            $f = Normalize-FullPath $m.Value.file
            $dir = if (Test-Path -LiteralPath $f -PathType Container) { $f } else { Split-Path -Parent $f }
            $result.Monitors[$m.Name] = $dir
            if ($m.Name -eq "Monitor0" -or -not $primaryFile) {
                $primaryFile = $f
            }
        }

        if ($primaryFile) {
            $dir = if (Test-Path -LiteralPath $primaryFile -PathType Container) { $primaryFile } else { Split-Path -Parent $primaryFile }
            if ($dir -and (Test-Path -LiteralPath $dir)) {
                $result.ActiveDir = $dir
                $pj = Join-Path $dir "project.json"
                if (Test-Path -LiteralPath $pj) {
                    $result.ActiveProjectPath = $pj
                    try {
                        $meta = [System.IO.File]::ReadAllText($pj, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
                        $result.ActiveTitle = if ($meta.title) { [string]$meta.title } else { Split-Path -Leaf $dir }
                        $result.ActivePreviewPath = Resolve-PreviewPath $dir ([string]$meta.preview)
                    } catch {
                        $result.ActiveTitle = Split-Path -Leaf $dir
                        $result.ActivePreviewPath = Resolve-PreviewPath $dir ""
                    }
                } else {
                    $result.ActiveTitle = Split-Path -Leaf $dir
                    $result.ActivePreviewPath = Resolve-PreviewPath $dir ""
                }
            }
        }
    } catch {}
    return $result
}

function Load-WeLocaleMap([string]$WeDir) {
    $map = @{}
    if (-not $WeDir) { return $map }
    $uiLoc = Join-Path $WeDir "locale\ui_en-us.json"
    if (Test-Path -LiteralPath $uiLoc) {
        try {
            $raw = [System.IO.File]::ReadAllText($uiLoc, [System.Text.Encoding]::UTF8)
            $obj = $raw | ConvertFrom-Json
            foreach ($p in $obj.PSObject.Properties) {
                $map[$p.Name] = [string]$p.Value
            }
        } catch {}
    }
    return $map
}

function Clean-PropertyLabel([string]$RawText, [string]$FallbackKey, $LocaleMap) {
    $t = if ($RawText) { $RawText.Trim() } else { "" }
    if ($t -and $LocaleMap -and $LocaleMap.ContainsKey($t)) {
        $t = [string]$LocaleMap[$t]
    }
    if ($t) {
        # Strip simple HTML markup used in some WE project.json descriptions/headers
        $t = [regex]::Replace($t, '<br\s*/?>', ' ', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
        $t = [regex]::Replace($t, '<[^>]+>', '')
        $t = $t -replace '&nbsp;', ' ' -replace '&amp;', '&' -replace '&lt;', '<' -replace '&gt;', '>' -replace '&quot;', '"'
        $t = ($t -replace '\s+', ' ').Trim()
    }
    if (-not $t) {
        $t = ($FallbackKey -replace '_', ' ').Trim()
        if ($t.Length -gt 0) {
            $t = $t.Substring(0, 1).ToUpperInvariant() + $t.Substring(1)
        }
    }
    return $t
}

function Normalize-BoolVal($Val, [bool]$Fallback = $false) {
    if ($null -eq $Val) { return $Fallback }
    if ($Val -is [bool]) { return $Val }
    if ($Val -is [int] -or $Val -is [long] -or $Val -is [double]) { return ([double]$Val -ne 0) }
    $s = ([string]$Val).Trim().ToLowerInvariant()
    if ($s -eq "true" -or $s -eq "1" -or $s -eq "yes") { return $true }
    if ($s -eq "false" -or $s -eq "0" -or $s -eq "no" -or $s -eq "") { return $false }
    return $Fallback
}

function Normalize-WeAlignmentVal($Val, [int]$Fallback = 0) {
    if ($null -eq $Val) { return $Fallback }
    if ($Val -is [int] -or $Val -is [long] -or $Val -is [double]) {
        $n = [int][Math]::Round([double]$Val)
        if ($n -ge 0 -and $n -le 4) { return $n }
        return $Fallback
    }
    $s = ([string]$Val).Trim().ToLowerInvariant()
    switch ($s) {
        "cover"   { return 0 }
        "0"       { return 0 }
        "fill"    { return 1 }
        "1"       { return 1 }
        "stretch" { return 2 }
        "2"       { return 2 }
        "center"  { return 3 }
        "3"       { return 3 }
        "free"    { return 4 }
        "4"       { return 4 }
    }
    return $Fallback
}

function Get-SavedWProperties([string]$ConfigPath, [string]$ProjectDir, [int]$MonitorIdx = 0) {
    $saved = @{}
    if (-not $ConfigPath -or -not (Test-Path -LiteralPath $ConfigPath) -or -not $ProjectDir) { return $saved }
    $normDir = (Normalize-FullPath $ProjectDir).TrimEnd('\')
    try {
        $raw = [System.IO.File]::ReadAllText($ConfigPath, [System.Text.Encoding]::UTF8)
        $cfg = $raw | ConvertFrom-Json
        $userEntry = Get-WeUserConfigEntry $cfg
        if (-not $userEntry -or -not $userEntry.wproperties) { return $saved }

        $monKey = "Monitor" + ([Math]::Max(0, $MonitorIdx))
        foreach ($entry in $userEntry.wproperties.PSObject.Properties) {
            $entryPath = Normalize-FullPath $entry.Name
            $entryParent = if ($entryPath) { (Split-Path -Parent $entryPath).TrimEnd('\') } else { "" }
            if ($entryParent -and $entryParent.Equals($normDir, [System.StringComparison]::OrdinalIgnoreCase)) {
                $monObj = $null
                if ($entry.Value.PSObject.Properties[$monKey]) {
                    $monObj = $entry.Value.$monKey
                } else {
                    $firstMon = $entry.Value.PSObject.Properties | Select-Object -First 1
                    if ($firstMon) { $monObj = $firstMon.Value }
                }
                if ($monObj) {
                    foreach ($p in $monObj.PSObject.Properties) {
                        $saved[$p.Name] = $p.Value
                    }
                }
                break
            }
        }
    } catch {}
    return $saved
}

function Read-WeProject([string]$ProjectDir, [string]$SourceKind, $WorkshopRoots = $null) {
    $pj = Join-Path $ProjectDir "project.json"
    if (-not (Test-Path -LiteralPath $pj)) { return $null }
    try {
        $raw = [System.IO.File]::ReadAllText($pj, [System.Text.Encoding]::UTF8)
        $meta = $raw | ConvertFrom-Json
    } catch {
        return $null
    }

    $title = ([string]$meta.title).Trim()
    if (-not $title) { $title = Split-Path -Leaf $ProjectDir }

    $rawType = ([string]$meta.type).Trim().ToLowerInvariant()
    if (-not $rawType) { $rawType = "scene" }

    $rawPreview = Resolve-RawPreviewPath $ProjectDir ([string]$meta.preview)
    $hdInfo = Get-WeHdPreviewInfo $ProjectDir
    $previewPath = if ($hdInfo -and $hdInfo.Path) { $hdInfo.Path } else { Resolve-PreviewPath $ProjectDir ([string]$meta.preview) -SkipHd }
    if (-not $previewPath) { return $null }
    $gifPreviewPath = if ($rawPreview -and $rawPreview.ToLowerInvariant().EndsWith(".gif")) { $rawPreview } else { "" }
    $animPreviewPath = if ($hdInfo -and $hdInfo.AnimPath) { $hdInfo.AnimPath } else { "" }
    $clipPreviewPath = if ($hdInfo -and $hdInfo.ClipPath) { $hdInfo.ClipPath } else { "" }
    $hasAnimMarker = [bool]($hdInfo -and $hdInfo.HasAnimMarker)

    $fileRel = if ($meta.file) { ([string]$meta.file).Trim() } else { "" }
    $isVideoProj = ($rawType -eq "video") -or ($fileRel -match '\.(mp4|webm|mkv|mov|avi|wmv)$')
    $videoPath = ""
    if ($isVideoProj) {
        if ($fileRel) {
            $vCand = Join-Path $ProjectDir ($fileRel -replace '/', '\')
            if (Test-Path -LiteralPath $vCand) { $videoPath = Normalize-FullPath $vCand }
        }
        if (-not $videoPath) {
            $bestVid = Get-ChildItem -LiteralPath $ProjectDir -File -ErrorAction SilentlyContinue |
                Where-Object { $_.Extension -match '^\.(mp4|webm|mkv|mov|avi|wmv)$' } |
                Sort-Object Length -Descending |
                Select-Object -First 1
            if ($bestVid) { $videoPath = Normalize-FullPath $bestVid.FullName }
        }
    } elseif ($clipPreviewPath) {
        $videoPath = $clipPreviewPath
    }

    $previewQuality = if ($hdInfo -and $hdInfo.Quality) { $hdInfo.Quality } elseif ($previewPath.ToLowerInvariant().EndsWith(".gif")) { "gif" } else { "original" }
    $needsClipPreview = ($SourceKind -ne "default") -and (-not $isVideoProj) -and ($clipPreviewPath -eq "") -and (-not $hasAnimMarker)
    $needsHdPreview = ($SourceKind -ne "default") -and ((-not ($hdInfo -and $hdInfo.Path)) -or (($animPreviewPath -eq "") -and (-not $hasAnimMarker)))

    $tags = @()
    if ($meta.tags) {
        foreach ($t in $meta.tags) {
            if ($t) { $tags += [string]$t }
        }
    }

    $propCount = 0
    if ($meta.general -and $meta.general.properties) {
        $propCount = @($meta.general.properties.PSObject.Properties).Count
    }
    $supportsAudio = $false
    if ($meta.general -and $null -ne $meta.general.supportsaudioprocessing) {
        $supportsAudio = Normalize-BoolVal $meta.general.supportsaudioprocessing $false
    }

    $wsId = if ($meta.workshopid) { [string]$meta.workshopid } else { "" }
    if (-not $wsId -and $SourceKind -eq "workshop") {
        $leaf = Split-Path -Leaf $ProjectDir
        if ($leaf -match '^\d{6,}$') { $wsId = $leaf }
    }

    $depId = if ($meta.dependency) { ([string]$meta.dependency).Trim() } else { "" }
    $missingDep = $false
    if ($depId -match '^\d{6,}$') {
        $depFound = $false
        $parentDir = Split-Path -Parent $ProjectDir
        if ($parentDir) {
            $sibPj = Join-Path (Join-Path $parentDir $depId) "project.json"
            if (Test-Path -LiteralPath $sibPj) { $depFound = $true }
        }
        if (-not $depFound -and $WorkshopRoots) {
            foreach ($wr in $WorkshopRoots) {
                if (-not $wr) { continue }
                $candPj = Join-Path (Join-Path $wr $depId) "project.json"
                if (Test-Path -LiteralPath $candPj) { $depFound = $true; break }
            }
        }
        if (-not $depFound) { $missingDep = $true }
    }

    $isGif = $previewPath.ToLowerInvariant().EndsWith(".gif")
    $mtime = 0
    try {
        $mtime = [int64]((Get-Item -LiteralPath $ProjectDir).LastWriteTimeUtc - [datetime]"1970-01-01").TotalSeconds
    } catch {}

    $previewRev = if ($hdInfo -and $hdInfo.PreviewRev) { [int64]$hdInfo.PreviewRev } else { [int64]0 }

    return [PSCustomObject]@{
        projectPath             = (Normalize-FullPath $pj)
        dir                     = (Normalize-FullPath $ProjectDir)
        title                   = $title
        type                    = $rawType
        source                  = $SourceKind
        builtin                 = ($SourceKind -eq "default")
        previewPath             = $previewPath
        animPreviewPath         = $animPreviewPath
        clipPreviewPath         = $clipPreviewPath
        videoPath               = $videoPath
        gifPreviewPath          = $gifPreviewPath
        previewQuality          = $previewQuality
        previewRev              = $previewRev
        needsHdPreview          = $needsHdPreview
        needsClipPreview        = $needsClipPreview
        previewIsGif            = ($animPreviewPath -ne "")
        workshopId              = $wsId
        dependency              = $depId
        missingDependency       = $missingDep
        tags                    = $tags
        modified                = $mtime
        propertyCount           = $propCount
        supportsAudioProcessing = $supportsAudio
    }
}

# ── -BuildBridge mode (compile/verify we-steam-bridge.exe without scanning) ──
if ($BuildBridge) {
    $bExe = Ensure-SteamBridgeExe
    Write-Output (ConvertTo-AsciiJson @{
        ok         = [bool]($bExe -and (Test-Path -LiteralPath $bExe))
        bridgePath = $bExe
    })
    return
}

$we = Find-WallpaperEngine

# ── -ScanMtimes mode (local Gallery folder file timestamps for Newest sort) ──
if ($ScanMtimes) {
    $mtimes = @{}
    $epoch = [datetime]"1970-01-01"
    foreach ($rawDir in ($ScanMtimes -split '\|')) {
        $dir = $rawDir.Trim()
        if (-not $dir -or -not (Test-Path -LiteralPath $dir)) { continue }
        $files = Get-ChildItem -LiteralPath $dir -File -Recurse -ErrorAction SilentlyContinue |
            Where-Object { $_.Extension -match '^\.(jpg|jpeg|png|webp|bmp|gif|avif|jfif)$' }
        foreach ($f in $files) {
            $k = (Normalize-FullPath $f.FullName).ToLowerInvariant()
            try {
                $mtimes[$k] = [int64](($f.LastWriteTimeUtc - $epoch).TotalSeconds)
            } catch {}
        }
    }
    Write-Output (ConvertTo-AsciiJson @{ ok = $true; mtimes = $mtimes })
    return
}

# ── -Control mode (play/pause/stop/mute/unmute/nextWallpaper/openUI) ─────────
if ($Control) {
    if (-not $we.Installed) {
        Write-Output (ConvertTo-AsciiJson @{ ok = $false; error = "Wallpaper Engine not installed" })
        return
    }
    $cmd = $Control.Trim().ToLowerInvariant()
    if ($cmd -eq "openui") {
        Start-Process -FilePath $we.Exe
        Write-Output (ConvertTo-AsciiJson @{ ok = $true; control = "openUI" })
        return
    }
    $allowed = @{
        "pause"         = "pause"
        "play"          = "play"
        "stop"          = "stop"
        "mute"          = "mute"
        "unmute"        = "unmute"
        "nextwallpaper" = "nextWallpaper"
        "hideicons"     = "hideIcons"
        "showicons"     = "showIcons"
    }
    if (-not $allowed.ContainsKey($cmd)) {
        Write-Output (ConvertTo-AsciiJson @{ ok = $false; error = "Unknown control command: $Control" })
        return
    }
    $realCmd = $allowed[$cmd]
    $rawArgs = "-control $realCmd"
    if ($Monitor -ge 0 -and ($realCmd -eq "nextWallpaper")) {
        $rawArgs += " -monitor $Monitor"
    }
    $ok = Invoke-WeExeRaw $we.Exe $rawArgs
    Write-Output (ConvertTo-AsciiJson @{ ok = $ok; control = $realCmd })
    return
}

# ── -SetAutostart mode ───────────────────────────────────────────────────────
# Sync WE's own autostart flag with YASB's last-applied intent. Turning it off
# (static choice) stops WE from reclaiming the desktop at the next boot; it
# also stops any currently shown WE wallpaper. Editing the config needs WE
# stopped first (it rewrites config.json on exit): static intent exits WE
# gracefully only, while turning autostart back on may restart WE as a last
# resort (see Restart-WeProcess) and relaunches it if it was running.
if ($SetAutostart -ne "") {
    if (-not $we.Installed -or -not (Test-Path -LiteralPath $we.ConfigPath)) {
        Write-Output (ConvertTo-AsciiJson @{ ok = $false; error = "Wallpaper Engine config.json not found" })
        return
    }
    $desired = ($SetAutostart -ieq "true" -or $SetAutostart -ieq "1")
    # Never stop WE or clear selectedwallpapers if the user switched back to a live wallpaper!
    if (-not $desired -and (Test-IsLastIntentWe)) {
        Write-Output (ConvertTo-AsciiJson @{ ok = $true; skipped = $true; reason = "intent_is_we" })
        return
    }
    $wasRunning = [bool](Get-Process -Name "wallpaper64", "wallpaper32" -ErrorAction SilentlyContinue)
    $current = Normalize-BoolVal ((Get-GlobalSettingsObj $we.ConfigPath).autostart) $true
    $hasSelectedBefore = Test-WeConfigHasSelectedWallpapers $we.ConfigPath

    if (-not $desired) {
        if (-not $wasRunning -and $current -eq $false -and -not $hasSelectedBefore) {
            Write-Output (ConvertTo-AsciiJson @{
                ok                    = $true
                changed               = $false
                autostart             = $false
                exited                = $true
                running               = $false
                clearedSelected       = $false
                hasSelectedWallpapers = $false
                settings              = (Get-GlobalSettingsObj $we.ConfigPath)
            })
            return
        }
        $exitedCleanly = $true
        if ($wasRunning) {
            if (Test-IsLastIntentWe) {
                Write-Output (ConvertTo-AsciiJson @{ ok = $true; skipped = $true; reason = "intent_is_we" })
                return
            }
            # Clean WPEEventWindow WM_CLOSE exit (faultyShutdown=0, no -safe relaunch).
            # Exiting BEFORE editing config.json ensures WE flushes first and never
            # overwrites our cleared selectedwallpapers on exit/shutdown.
            $exitedCleanly = Stop-WeProcess
            if (-not $exitedCleanly) {
                & $we.Exe -control stop 2>$null
                Start-Sleep -Milliseconds 200
                $exitedCleanly = Stop-WeProcess
            }
        }
        if (Test-IsLastIntentWe) {
            Write-Output (ConvertTo-AsciiJson @{ ok = $true; skipped = $true; reason = "intent_is_we" })
            return
        }
        # Re-read after WE exits (WE may have flushed selectedwallpapers on exit)
        $hasSelectedNow = Test-WeConfigHasSelectedWallpapers $we.ConfigPath
        $currentNow = Normalize-BoolVal ((Get-GlobalSettingsObj $we.ConfigPath).autostart) $true
        $needCfgWrite = ($currentNow -ne $false) -or $hasSelectedNow
        $cfgUpdated = $true
        if ($needCfgWrite) {
            $cfgUpdated = Set-WeAutostartValue $we.ConfigPath $false -ClearSelected
            if (-not $cfgUpdated) {
                Write-Output (ConvertTo-AsciiJson @{ ok = $false; error = "Failed to update Wallpaper Engine config.json" })
                return
            }
        }
        $stillRunning = [bool](Get-Process -Name "wallpaper64", "wallpaper32" -ErrorAction SilentlyContinue)
        $hasSelectedAfter = Test-WeConfigHasSelectedWallpapers $we.ConfigPath
        Write-Output (ConvertTo-AsciiJson @{
            ok                    = $true
            changed               = ($needCfgWrite -or ($wasRunning -and -not $stillRunning))
            autostart             = $false
            relaunched            = $false
            exited                = $exitedCleanly
            running               = $stillRunning
            clearedSelected       = ($hasSelectedNow -and -not $hasSelectedAfter)
            hasSelectedWallpapers = $hasSelectedAfter
            settings              = (Get-GlobalSettingsObj $we.ConfigPath)
        })
        return
    }

    if ($current -eq $desired) {
        Write-Output (ConvertTo-AsciiJson @{
            ok                    = $true
            changed               = $false
            autostart             = $desired
            running               = $wasRunning
            hasSelectedWallpapers = $hasSelectedBefore
            settings              = (Get-GlobalSettingsObj $we.ConfigPath)
        })
        return
    }
    $wasActive = if ($wasRunning) { Test-WeDesktopWindowActive } else { $false }
    $exitedCleanly = $true
    if ($wasRunning) {
        $exitedCleanly = Restart-WeProcess
    }
    if (-not (Set-WeAutostartValue $we.ConfigPath $desired)) {
        Write-Output (ConvertTo-AsciiJson @{ ok = $false; error = "Failed to update Wallpaper Engine config.json" })
        return
    }
    $relaunched = $false
    if ($wasRunning) {
        Start-Process -FilePath $we.Exe -ArgumentList "-silent" -WindowStyle Hidden
        for ($i = 0; $i -lt 25; $i++) {
            Start-Sleep -Milliseconds 200
            if (Test-WeTrayWindow) { break }
        }
        if (-not $wasActive) {
            Start-Sleep -Milliseconds 350
            [void](Invoke-WeExeRaw $we.Exe "-control stop")
        }
        $relaunched = $true
    }
    Write-Output (ConvertTo-AsciiJson @{
        ok                    = $true
        changed               = $true
        autostart             = $desired
        relaunched            = $relaunched
        exited                = $exitedCleanly
        running               = [bool](Get-Process -Name "wallpaper64", "wallpaper32" -ErrorAction SilentlyContinue)
        hasSelectedWallpapers = (Test-WeConfigHasSelectedWallpapers $we.ConfigPath)
        settings              = (Get-GlobalSettingsObj $we.ConfigPath)
    })
    return
}

# ── -SetStatic mode ──────────────────────────────────────────────────────────
# Set a static wallpaper straight via SPI_SETDESKWALLPAPER: no transition
# window and no blank phase (boot enforcement only). Fast path: if the
# registry already points at this file, Windows is already showing it once
# WE stops — skip the SPI call (and its Add-Type compile) entirely.
if ($SetStatic -ne "" -and -not $Close) {
    $target = Normalize-FullPath $SetStatic
    if (-not $target -or -not (Test-Path -LiteralPath $target -PathType Leaf)) {
        Write-Output (ConvertTo-AsciiJson @{ ok = $false; error = "static wallpaper file not found" })
        return
    }
    $regWallpaper = (Get-ItemProperty "HKCU:\Control Panel\Desktop" -ErrorAction SilentlyContinue).Wallpaper
    if ($regWallpaper -and (Normalize-FullPath $regWallpaper).Equals($target, [System.StringComparison]::OrdinalIgnoreCase)) {
        Write-Output (ConvertTo-AsciiJson @{ ok = $true; already = $true; path = $target })
        return
    }
    $fastBridge = Join-Path $env:LOCALAPPDATA "YASB\data\Wallpapers\we-steam-bridge.exe"
    if (Test-Path -LiteralPath $fastBridge) {
        $out = & $fastBridge set-static $target --settle 140 2>$null
        if ($out) {
            Write-Output $out
            return
        }
    }
    if (-not ("YasbStaticWallpaper" -as [type])) {
        Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;

public static class YasbStaticWallpaper {
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    public static extern bool SystemParametersInfoW(uint uiAction, uint uiParam, string pvParam, uint fWinIni);
}
"@
    }
    $okSet = [YasbStaticWallpaper]::SystemParametersInfoW(20, 0, $target, 0x01 -bor 0x02)
    Write-Output (ConvertTo-AsciiJson @{ ok = [bool]$okSet; path = $target })
    return
}

# ── -GetGlobalSettings mode ──────────────────────────────────────────────────
if ($GetGlobalSettings) {
    $settings = Get-GlobalSettingsObj $we.ConfigPath
    Write-Output (ConvertTo-AsciiJson @{
        ok       = $we.Installed
        running  = $we.Running
        settings = $settings
    })
    return
}

# ── -SetGlobalSettings mode ──────────────────────────────────────────────────
if ($SetGlobalSettings) {
    if (-not $we.Installed -or -not (Test-Path -LiteralPath $we.ConfigPath)) {
        Write-Output (ConvertTo-AsciiJson @{ ok = $false; error = "Wallpaper Engine config.json not found" })
        return
    }
    $decodedSettings = Decode-JsonArg $SetGlobalSettings
    try {
        $patch = $decodedSettings | ConvertFrom-Json
    } catch {
        Write-Output (ConvertTo-AsciiJson @{ ok = $false; error = "Invalid settings JSON" })
        return
    }

    $wasRunning = [bool](Get-Process -Name "wallpaper64", "wallpaper32" -ErrorAction SilentlyContinue)
    $wasActive = Test-WeDesktopWindowActive

    # Stop WE first so it flushes its own config.json and doesn't overwrite
    # our edit on exit: graceful WM_CLOSE first, force only as last resort
    # (with faulty-shutdown reset). Abort rather than edit under a live WE.
    if ($wasRunning -and -not (Restart-WeProcess)) {
        Write-Output (ConvertTo-AsciiJson @{ ok = $false; error = "Wallpaper Engine did not exit; settings not saved" })
        return
    }

    try {
        $backupPath = $we.ConfigPath + ".yasb.bak"
        Copy-Item -LiteralPath $we.ConfigPath -Destination $backupPath -Force

        $raw = [System.IO.File]::ReadAllText($we.ConfigPath, [System.Text.Encoding]::UTF8)
        $cfg = $raw | ConvertFrom-Json
        $userEntry = Get-WeUserConfigEntry $cfg
        if (-not $userEntry -or -not $userEntry.general -or -not $userEntry.general.user) {
            throw "User settings section missing in config.json"
        }

        $allowedKeys = @(
            "fps", "playbackmaximized", "playbackfullscreen", "playbackfocus",
            "playbackonbattery", "playbackaudio", "msaa", "postprocessing",
            "resolution", "reflection", "videoaudiooutput", "autostart",
            "adjustdwmcolormode", "overridewallpaper", "slideshowkiller"
        )
        $u = $userEntry.general.user
        foreach ($prop in $patch.PSObject.Properties) {
            if ($allowedKeys -contains $prop.Name) {
                $val = $prop.Value
                if ($prop.Name -eq "fps") {
                    $val = [Math]::Max(10, [Math]::Min(240, [int]$val))
                }
                Set-JsonProp $u $prop.Name $val
            }
        }
        if ($patch.PSObject.Properties["browseTransition"] -or $patch.PSObject.Properties["browseTransitionTime"]) {
            $btObj = if ($u.PSObject.Properties["browsetransition"] -and $null -ne $u.browsetransition) {
                $u.browsetransition
            } else {
                $newBt = [PSCustomObject]@{ transition = "none"; transitiontime = 0 }
                Set-JsonProp $u "browsetransition" $newBt
                $newBt
            }
            if ($patch.PSObject.Properties["browseTransition"] -and $null -ne $patch.browseTransition) {
                Set-JsonProp $btObj "transition" ([string]$patch.browseTransition)
            }
            if ($patch.PSObject.Properties["browseTransitionTime"] -and $null -ne $patch.browseTransitionTime) {
                $ttClamped = [Math]::Max(0, [Math]::Min(3000, [int]$patch.browseTransitionTime))
                Set-JsonProp $btObj "transitiontime" $ttClamped
            }
        }
        if ($patch.PSObject.Properties["ensureYasbAppRules"] -and [bool]$patch.ensureYasbAppRules) {
            [void](Merge-YasbAppRules $u)
        }

        if (-not (Save-WeConfigJson $cfg $we.ConfigPath)) {
            throw "Failed to write Wallpaper Engine config.json"
        }
    } catch {
        Write-Output (ConvertTo-AsciiJson @{ ok = $false; error = $_.Exception.Message })
        return
    }

    # Relaunch Wallpaper Engine cleanly if it was running before
    if ($wasRunning) {
        Start-Process -FilePath $we.Exe -ArgumentList "-silent" -WindowStyle Hidden
        for ($i = 0; $i -lt 25; $i++) {
            Start-Sleep -Milliseconds 200
            if (Test-WeTrayWindow) { break }
        }
        if (-not $wasActive) {
            Start-Sleep -Milliseconds 350
            [void](Invoke-WeExeRaw $we.Exe "-control stop")
        }
    }

    Write-Output (ConvertTo-AsciiJson @{
        ok        = $true
        restarted = $wasRunning
        settings  = (Get-GlobalSettingsObj $we.ConfigPath)
    })
    return
}

# ── -OptimizeForMatter mode ──────────────────────────────────────────────────
# Applies non-interfering Wallpaper Engine compatibility settings for Matter
# without changing the user's FPS, graphics quality, audio, playlists, or other
# app rules. Idempotent: does not restart WE if already optimized.
if ($OptimizeForMatter) {
    if (-not $we.Installed -or -not (Test-Path -LiteralPath $we.ConfigPath)) {
        Write-Output (ConvertTo-AsciiJson @{
            ok        = $false
            installed = $we.Installed
            error     = "Wallpaper Engine config.json not found"
        })
        return
    }

    # Pre-check if any change is needed before stopping WE
    $needsChange = $false
    try {
        $preRaw = [System.IO.File]::ReadAllText($we.ConfigPath, [System.Text.Encoding]::UTF8)
        $preCfg = $preRaw | ConvertFrom-Json
        $preEnt = Get-WeUserConfigEntry $preCfg
        if ($preEnt -and $preEnt.general -and $preEnt.general.user) {
            $pu = $preEnt.general.user
            $pbt = if ($pu.PSObject.Properties["browsetransition"]) { $pu.browsetransition } else { $null }
            $pt = if ($pbt -and $null -ne $pbt.transition) { ([string]$pbt.transition).Trim().ToLowerInvariant() } else { "" }
            $ptt = if ($pbt -and $null -ne $pbt.transitiontime) { [string]$pbt.transitiontime } else { "" }
            if ($pt -notin @("none", "-2", "-1") -or $ptt -ne "0") { $needsChange = $true }
            if ($pu.PSObject.Properties["overridewallpaper"] -and [bool]$pu.overridewallpaper) { $needsChange = $true }
            if ($pu.PSObject.Properties["adjustdwmcolormode"] -and ([string]$pu.adjustdwmcolormode).Trim().ToLowerInvariant() -notin @("", "disabled")) { $needsChange = $true }
            if ($pu.PSObject.Properties["slideshowkiller"] -and [bool]$pu.slideshowkiller) { $needsChange = $true }
            if (-not $pu.PSObject.Properties["playbackfocus"] -or ([string]$pu.playbackfocus).Trim().ToLowerInvariant() -ne "run") { $needsChange = $true }
            if ($pu.PSObject.Properties["playbackmaximized"] -and ([string]$pu.playbackmaximized).Trim().ToLowerInvariant() -like "stop*") { $needsChange = $true }
            if ($pu.PSObject.Properties["playbackfullscreen"] -and ([string]$pu.playbackfullscreen).Trim().ToLowerInvariant() -like "stop*") { $needsChange = $true }
            if (-not (Test-HasYasbAppRules $pu)) { $needsChange = $true }
        }
    } catch {
        $needsChange = $true
    }

    if (-not $needsChange) {
        Write-Output (ConvertTo-AsciiJson @{
            ok        = $true
            installed = $true
            optimized = $true
            changed   = $false
            restarted = $false
            applied   = @()
            settings  = (Get-GlobalSettingsObj $we.ConfigPath)
        })
        return
    }

    $wasRunning = [bool](Get-Process -Name "wallpaper64", "wallpaper32" -ErrorAction SilentlyContinue)
    $wasActive = Test-WeDesktopWindowActive

    if ($wasRunning -and -not (Restart-WeProcess)) {
        Write-Output (ConvertTo-AsciiJson @{
            ok        = $false
            installed = $true
            error     = "Wallpaper Engine did not exit; settings not saved"
        })
        return
    }

    $applied = New-Object System.Collections.Generic.List[string]
    try {
        $backupPath = $we.ConfigPath + ".yasb.bak"
        Copy-Item -LiteralPath $we.ConfigPath -Destination $backupPath -Force

        $raw = [System.IO.File]::ReadAllText($we.ConfigPath, [System.Text.Encoding]::UTF8)
        $cfg = $raw | ConvertFrom-Json
        $userEntry = Get-WeUserConfigEntry $cfg
        if (-not $userEntry -or -not $userEntry.general -or -not $userEntry.general.user) {
            throw "User settings section missing in config.json"
        }
        $u = $userEntry.general.user

        # 1. Disable WE's built-in browse fade so Matter transitions never stall or double-fade
        $btObj = if ($u.PSObject.Properties["browsetransition"] -and $null -ne $u.browsetransition) {
            $u.browsetransition
        } else {
            $newBt = [PSCustomObject]@{ transition = "none"; transitiontime = 0 }
            Set-JsonProp $u "browsetransition" $newBt
            $newBt
        }
        $curTrans = if ($null -ne $btObj.transition) { ([string]$btObj.transition).Trim().ToLowerInvariant() } else { "" }
        $curTime = if ($null -ne $btObj.transitiontime) { [string]$btObj.transitiontime } else { "" }
        if ($curTrans -notin @("none", "-2", "-1") -or $curTime -ne "0") {
            Set-JsonProp $btObj "transition" "none"
            Set-JsonProp $btObj "transitiontime" 0
            $applied.Add("browsetransition=none(0ms)")
        }

        # 2. Prevent WE from overwriting Windows' static wallpaper
        if (-not $u.PSObject.Properties["overridewallpaper"] -or [bool]$u.overridewallpaper) {
            Set-JsonProp $u "overridewallpaper" $false
            $applied.Add("overridewallpaper=false")
        }

        # 3. Prevent WE from overwriting Windows DWM accent colors (fighting Matugen)
        if (-not $u.PSObject.Properties["adjustdwmcolormode"] -or ([string]$u.adjustdwmcolormode).Trim().ToLowerInvariant() -ne "disabled") {
            Set-JsonProp $u "adjustdwmcolormode" "disabled"
            $applied.Add("adjustdwmcolormode=disabled")
        }

        # 4. Prevent WE from hooking Windows static wallpaper fade/slideshow
        if ($u.PSObject.Properties["slideshowkiller"] -and [bool]$u.slideshowkiller) {
            Set-JsonProp $u "slideshowkiller" $false
            $applied.Add("slideshowkiller=false")
        }

        # 5. Keep wallpapers running when other windows / Matter bar are focused; avoid Stop unloading
        if (-not $u.PSObject.Properties["playbackfocus"] -or ([string]$u.playbackfocus).Trim().ToLowerInvariant() -ne "run") {
            Set-JsonProp $u "playbackfocus" "run"
            $applied.Add("playbackfocus=run")
        }
        if ($u.PSObject.Properties["playbackmaximized"] -and ([string]$u.playbackmaximized).Trim().ToLowerInvariant() -like "stop*") {
            Set-JsonProp $u "playbackmaximized" "pause"
            $applied.Add("playbackmaximized=pause")
        }
        if ($u.PSObject.Properties["playbackfullscreen"] -and ([string]$u.playbackfullscreen).Trim().ToLowerInvariant() -like "stop*") {
            Set-JsonProp $u "playbackfullscreen" "pause"
            $applied.Add("playbackfullscreen=pause")
        }

        # 6. Exempt yasb.exe so Matter's fullscreen Desktop Picker, Manager, and TransitionOverlay never pause/stop WE
        if (Merge-YasbAppRules $u) {
            $applied.Add("apprules+=yasb.exe(run)")
        }

        if ($applied.Count -gt 0) {
            if (-not (Save-WeConfigJson $cfg $we.ConfigPath)) {
                throw "Failed to write Wallpaper Engine config.json"
            }
        }
    } catch {
        Write-Output (ConvertTo-AsciiJson @{
            ok        = $false
            installed = $true
            error     = $_.Exception.Message
        })
        return
    }

    if ($wasRunning) {
        Start-Process -FilePath $we.Exe -ArgumentList "-silent" -WindowStyle Hidden
        for ($i = 0; $i -lt 25; $i++) {
            Start-Sleep -Milliseconds 200
            if (Test-WeTrayWindow) { break }
        }
        if (-not $wasActive) {
            Start-Sleep -Milliseconds 350
            [void](Invoke-WeExeRaw $we.Exe "-control stop")
        }
    }

    Write-Output (ConvertTo-AsciiJson @{
        ok        = $true
        installed = $true
        optimized = $true
        changed   = ($applied.Count -gt 0)
        restarted = $wasRunning
        applied   = @($applied.ToArray())
        settings  = (Get-GlobalSettingsObj $we.ConfigPath)
    })
    return
}

# ── -GetProperties mode ──────────────────────────────────────────────────────
if ($GetProperties) {
    $pjPath = Normalize-FullPath $GetProperties
    if (-not (Test-Path -LiteralPath $pjPath)) {
        Write-Output (ConvertTo-AsciiJson @{ ok = $false; error = "project.json not found" })
        return
    }
    $projDir = Split-Path -Parent $pjPath
    try {
        $raw = [System.IO.File]::ReadAllText($pjPath, [System.Text.Encoding]::UTF8)
        $meta = $raw | ConvertFrom-Json
    } catch {
        Write-Output (ConvertTo-AsciiJson @{ ok = $false; error = "Failed to parse project.json" })
        return
    }

    $localeMap = Load-WeLocaleMap $we.Dir
    $monIdx = if ($Monitor -ge 0) { $Monitor } else { 0 }
    $saved = Get-SavedWProperties $we.ConfigPath $projDir $monIdx

    $rawType = ([string]$meta.type).Trim().ToLowerInvariant()
    if (-not $rawType) { $rawType = "scene" }
    $supportsAudio = $false
    if ($meta.general -and $null -ne $meta.general.supportsaudioprocessing) {
        $supportsAudio = Normalize-BoolVal $meta.general.supportsaudioprocessing $false
    }

    # Parse custom project.json properties
    $propsList = New-Object System.Collections.Generic.List[object]
    $seenKeys = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

    if ($meta.general -and $meta.general.properties) {
        $idxCounter = 100
        foreach ($p in $meta.general.properties.PSObject.Properties) {
            $key = $p.Name
            $def = $p.Value
            if (-not $def) { continue }
            $ptype = ([string]$def.type).Trim().ToLowerInvariant()
            if (-not $ptype) { continue }
            # Skip uneditable complex engine-only types
            if ($ptype -notin @("color", "bool", "slider", "combo", "textinput", "text", "file")) { continue }

            [void]$seenKeys.Add($key)
            $order = if ($null -ne $def.order) { [int]$def.order } else { $idxCounter++ }
            $label = Clean-PropertyLabel ([string]$def.text) $key $localeMap
            $hasSaved = $saved.ContainsKey($key)

            $defVal = $def.value
            $curVal = if ($hasSaved) { $saved[$key] } else { $defVal }

            $itemObj = @{
                key          = $key
                type         = $ptype
                label        = $label
                order        = $order
                builtin      = $false
                condition    = if ($def.condition) { [string]$def.condition } else { "" }
                defaultValue = $defVal
                value        = $curVal
            }

            if ($ptype -eq "bool") {
                $itemObj["defaultValue"] = Normalize-BoolVal $defVal $false
                $itemObj["value"] = Normalize-BoolVal $curVal $itemObj["defaultValue"]
            } elseif ($ptype -eq "slider") {
                $minV = if ($null -ne $def.min) { [double]$def.min } else { 0.0 }
                $maxV = if ($null -ne $def.max) { [double]$def.max } else { 100.0 }
                $dNum = try { [double]$defVal } catch { $minV }
                $cNum = try { [double]$curVal } catch { $dNum }
                $prec = if ($null -ne $def.precision) { [int]$def.precision } elseif ($maxV -le 5) { 2 } else { 0 }
                $step = if ($null -ne $def.step) { [double]$def.step } elseif ($prec -gt 0) { [Math]::Pow(10, -$prec) } else { 1.0 }
                $itemObj["min"] = $minV
                $itemObj["max"] = $maxV
                $itemObj["step"] = $step
                $itemObj["precision"] = $prec
                $itemObj["defaultValue"] = $dNum
                $itemObj["value"] = $cNum
            } elseif ($ptype -eq "combo") {
                $opts = @()
                if ($def.options) {
                    foreach ($o in $def.options) {
                        if ($null -eq $o) { continue }
                        $opts += @{
                            label = Clean-PropertyLabel ([string]$o.label) ([string]$o.value) $localeMap
                            value = [string]$o.value
                        }
                    }
                }
                $itemObj["options"] = $opts
                $itemObj["defaultValue"] = [string]$defVal
                $itemObj["value"] = [string]$curVal
            } elseif ($ptype -eq "color") {
                $itemObj["defaultValue"] = if ($defVal) { [string]$defVal } else { "0 0 0" }
                $itemObj["value"] = if ($curVal) { [string]$curVal } else { $itemObj["defaultValue"] }
            } else {
                $itemObj["defaultValue"] = if ($null -ne $defVal) { [string]$defVal } else { "" }
                $itemObj["value"] = if ($null -ne $curVal) { [string]$curVal } else { "" }
            }

            $propsList.Add([PSCustomObject]$itemObj)
        }
    }

    $sortedProps = @($propsList | Sort-Object order, label)

    # Built-in standard Wallpaper Engine controls (playback rate, volume, alignment, audio processing)
    $builtinList = New-Object System.Collections.Generic.List[object]

    if (-not $seenKeys.Contains("volume")) {
        $volVal = 100
        if ($saved.ContainsKey("volume")) { try { $volVal = [int]$saved["volume"] } catch { $volVal = 100 } }
        $builtinList.Add([PSCustomObject]@{
            key          = "volume"
            type         = "slider"
            label        = "Volume"
            order        = 1
            builtin      = $true
            min          = 0
            max          = 100
            step         = 1
            precision    = 0
            defaultValue = 100
            value        = $volVal
        })
    }

    if ($rawType -in @("video", "scene") -and -not $seenKeys.Contains("rate")) {
        $rateVal = 100
        if ($saved.ContainsKey("rate")) { try { $rateVal = [int]$saved["rate"] } catch { $rateVal = 100 } }
        $builtinList.Add([PSCustomObject]@{
            key          = "rate"
            type         = "slider"
            label        = "Playback rate (%)"
            order        = 2
            builtin      = $true
            min          = 10
            max          = 200
            step         = 5
            precision    = 0
            defaultValue = 100
            value        = $rateVal
        })
    }

    if ($supportsAudio -and -not $seenKeys.Contains("audioprocessing")) {
        $apVal = if ($saved.ContainsKey("audioprocessing")) { Normalize-BoolVal $saved["audioprocessing"] $true } else { $true }
        $builtinList.Add([PSCustomObject]@{
            key          = "audioprocessing"
            type         = "bool"
            label        = "Audio recording"
            order        = 3
            builtin      = $true
            defaultValue = $true
            value        = $apVal
        })
    }

    if ($rawType -in @("video", "scene") -and -not $seenKeys.Contains("alignment")) {
        $alVal = if ($saved.ContainsKey("alignment")) { Normalize-WeAlignmentVal $saved["alignment"] 0 } else { 0 }
        $builtinList.Add([PSCustomObject]@{
            key          = "alignment"
            type         = "combo"
            label        = "Alignment"
            order        = 4
            builtin      = $true
            defaultValue = 0
            value        = $alVal
            options      = @(
                @{ label = "Cover";   value = 0 },
                @{ label = "Fill";    value = 1 },
                @{ label = "Center";  value = 3 },
                @{ label = "Stretch"; value = 2 },
                @{ label = "Free";    value = 4 }
            )
        })

        if (-not $seenKeys.Contains("alignmentposition")) {
            $posVal = 50
            if ($saved.ContainsKey("alignmentposition")) { try { $posVal = [int][Math]::Round([double]$saved["alignmentposition"]) } catch { $posVal = 50 } }
            $builtinList.Add([PSCustomObject]@{
                key          = "alignmentposition"
                type         = "slider"
                label        = "Position"
                order        = 5
                builtin      = $true
                condition    = "alignment.value < 2"
                min          = 0
                max          = 100
                step         = 1
                precision    = 0
                defaultValue = 50
                value        = $posVal
            })
        }

        if (-not $seenKeys.Contains("alignmentx")) {
            $axVal = 50
            if ($saved.ContainsKey("alignmentx")) { try { $axVal = [int][Math]::Round([double]$saved["alignmentx"]) } catch { $axVal = 50 } }
            $builtinList.Add([PSCustomObject]@{
                key          = "alignmentx"
                type         = "slider"
                label        = "Horizontal"
                order        = 6
                builtin      = $true
                condition    = "alignment.value == 3 || alignment.value == 4"
                min          = 0
                max          = 100
                step         = 1
                precision    = 0
                defaultValue = 50
                value        = $axVal
            })
        }

        if (-not $seenKeys.Contains("alignmenty")) {
            $ayVal = 50
            if ($saved.ContainsKey("alignmenty")) { try { $ayVal = [int][Math]::Round([double]$saved["alignmenty"]) } catch { $ayVal = 50 } }
            $builtinList.Add([PSCustomObject]@{
                key          = "alignmenty"
                type         = "slider"
                label        = "Vertical"
                order        = 7
                builtin      = $true
                condition    = "alignment.value == 3 || alignment.value == 4"
                min          = 0
                max          = 100
                step         = 1
                precision    = 0
                defaultValue = 50
                value        = $ayVal
            })
        }

        if (-not $seenKeys.Contains("alignmentz")) {
            $azVal = 100
            if ($saved.ContainsKey("alignmentz")) { try { $azVal = [int][Math]::Round([double]$saved["alignmentz"]) } catch { $azVal = 100 } }
            $builtinList.Add([PSCustomObject]@{
                key          = "alignmentz"
                type         = "slider"
                label        = "Zoom"
                order        = 8
                builtin      = $true
                condition    = "alignment.value == 4"
                min          = 0
                max          = 200
                step         = 1
                precision    = 0
                defaultValue = 100
                value        = $azVal
            })
        }

        if (-not $seenKeys.Contains("alignmentfliph")) {
            $flipVal = if ($saved.ContainsKey("alignmentfliph")) { Normalize-BoolVal $saved["alignmentfliph"] $false } else { $false }
            $builtinList.Add([PSCustomObject]@{
                key          = "alignmentfliph"
                type         = "bool"
                label        = "Flip horizontally"
                order        = 9
                builtin      = $true
                defaultValue = $false
                value        = $flipVal
            })
        }
    }

    $activeInfo = Get-ActiveWeFromConfig $we.ConfigPath
    $isActive = (Test-WeDesktopWindowActive) -and $activeInfo.ActiveDir -and $activeInfo.ActiveDir.Equals($projDir, [System.StringComparison]::OrdinalIgnoreCase)

    Write-Output (ConvertTo-AsciiJson @{
        ok          = $true
        projectPath = $pjPath
        dir         = $projDir
        title       = if ($meta.title) { [string]$meta.title } else { Split-Path -Leaf $projDir }
        type        = $rawType
        isActive    = $isActive
        properties  = $sortedProps
        builtin     = $builtinList.ToArray()
    })
    return
}

# ── -ApplyProperties mode ────────────────────────────────────────────────────
if ($ApplyProperties) {
    if (-not $we.Installed) {
        Write-Output (ConvertTo-AsciiJson @{ ok = $false; error = "Wallpaper Engine not installed" })
        return
    }
    if (-not $we.Running) {
        Write-Output (ConvertTo-AsciiJson @{ ok = $false; error = "Wallpaper Engine is not running" })
        return
    }
    if (-not (Test-WeDesktopWindowActive)) {
        Write-Output (ConvertTo-AsciiJson @{ ok = $true; skipped = $true; reason = "not_active" })
        return
    }

    $cleanJson = Decode-JsonArg $ApplyProperties
    # Validate and re-serialize strict double-quoted JSON before passing to wallpaper64.exe
    try {
        $parsedProps = $cleanJson | ConvertFrom-Json
        if ($parsedProps -and $parsedProps.PSObject.Properties["alignment"]) {
            $parsedProps.alignment = Normalize-WeAlignmentVal $parsedProps.alignment 0
        }
        $cleanJson = ConvertTo-AsciiJson $parsedProps 6
    } catch {
        Write-Output (ConvertTo-AsciiJson @{ ok = $false; error = "Invalid properties JSON" })
        return
    }

    $targetMonitors = $null
    if ($Project -ne "") {
        $projNorm = Normalize-FullPath $Project
        $targetDir = if ($projNorm -and ((Test-Path -LiteralPath $projNorm -PathType Leaf) -or $projNorm -like "*.json")) {
            (Split-Path -Parent $projNorm).TrimEnd('\', '/').ToLowerInvariant()
        } elseif ($projNorm) {
            $projNorm.TrimEnd('\', '/').ToLowerInvariant()
        } else { "" }
        if (-not $targetDir) {
            Write-Output (ConvertTo-AsciiJson @{ ok = $true; skipped = $true; reason = "target_not_active" })
            return
        }
        $activeInfo = Get-ActiveWeFromConfig $we.ConfigPath
        $dirMatches = {
            param([string]$cand)
            if (-not $cand) { return $false }
            $c = $cand.TrimEnd('\', '/').ToLowerInvariant()
            return ($c -eq $targetDir -or $c.StartsWith("$targetDir\"))
        }
        if ($Monitor -ge 0) {
            $mKey = "Monitor$Monitor"
            $matched = if ($activeInfo.Monitors -and $activeInfo.Monitors.ContainsKey($mKey)) {
                & $dirMatches ([string]$activeInfo.Monitors[$mKey])
            } else {
                & $dirMatches ([string]$activeInfo.ActiveDir)
            }
            if (-not $matched) {
                Write-Output (ConvertTo-AsciiJson @{ ok = $true; skipped = $true; reason = "target_not_active" })
                return
            }
        } else {
            $matchedMons = New-Object System.Collections.Generic.List[int]
            $totalMons = 0
            if ($activeInfo.Monitors -and $activeInfo.Monitors.Count -gt 0) {
                foreach ($kv in $activeInfo.Monitors.GetEnumerator()) {
                    if ($kv.Key -match '^Monitor(\d+)$') {
                        $totalMons++
                        if (& $dirMatches ([string]$kv.Value)) {
                            $matchedMons.Add([int]$Matches[1])
                        }
                    }
                }
            }
            if ($totalMons -gt 0) {
                if ($matchedMons.Count -eq 0) {
                    Write-Output (ConvertTo-AsciiJson @{ ok = $true; skipped = $true; reason = "target_not_active" })
                    return
                }
                if ($matchedMons.Count -lt $totalMons) {
                    $targetMonitors = @($matchedMons | Sort-Object)
                }
            } elseif (-not (& $dirMatches ([string]$activeInfo.ActiveDir))) {
                Write-Output (ConvertTo-AsciiJson @{ ok = $true; skipped = $true; reason = "target_not_active" })
                return
            }
        }
    }

    # Wallpaper Engine scans GetCommandLineW literally between RAW~( and )~END (no backslash-escaping!)
    $ok = $true
    if ($null -ne $targetMonitors -and $targetMonitors.Count -gt 0) {
        foreach ($mIdx in $targetMonitors) {
            $rawArgs = "-control applyProperties -properties RAW~($cleanJson)~END -monitor $mIdx"
            if (-not (Invoke-WeExeRaw $we.Exe $rawArgs)) { $ok = $false }
        }
    } else {
        $rawArgs = "-control applyProperties -properties RAW~($cleanJson)~END"
        if ($Monitor -ge 0) {
            $rawArgs += " -monitor $Monitor"
        }
        $ok = Invoke-WeExeRaw $we.Exe $rawArgs
    }
    Write-Output (ConvertTo-AsciiJson @{
        ok      = $ok
        applied = $cleanJson
    })
    return
}

# ── -Close mode ──────────────────────────────────────────────────────────────
if ($Close) {
    $closed = $false
    $stillActive = $false
    if ($we.Installed -and $we.Running) {
        if ($Monitor -ge 0) {
            $closed = $true
            & $we.Exe -control closeWallpaper -monitor "$Monitor" 2>$null
        } elseif (Test-WeDesktopWindowActive) {
            $closed = $true
            # Use -control stop when clearing all monitors so WE does not reclaim
            # the desktop when Windows broadcasts WM_SETTINGCHANGE (SPI_SETDESKWALLPAPER).
            # A still-loading WE at boot ignores early stop calls as "reentrant", so
            # retry cleanly up to ~3.6s (never force-kill here).
            for ($attempt = 1; $attempt -le 8; $attempt++) {
                if ($attempt -eq 4) {
                    & $we.Exe -control closeWallpaper 2>$null
                } else {
                    & $we.Exe -control stop 2>$null
                }
                $pollMs = if ($attempt -eq 1) { 100 } elseif ($attempt -eq 2) { 180 } else { 280 }
                Start-Sleep -Milliseconds $pollMs
                if (-not (Test-WeDesktopWindowActive)) { break }
            }
            $stillActive = [bool](Test-WeDesktopWindowActive)
        }
    }
    # If caller supplied -SetStatic alongside -Close, re-assert the static wallpaper
    # AFTER WE's live window is gone so WE can never leave a stale backdrop behind!
    $staticOk = $false
    $staticFallback = $false
    $staticSkipped = $false
    $appliedStaticPath = ""
    $closeDesktopLayout = $null
    if (-not $stillActive -and $SetStatic -ne "") {
        if ($Gen -gt 0 -and $GenFile -ne "" -and (Test-Path -LiteralPath $GenFile)) {
            try {
                $curGen = [int64](([System.IO.File]::ReadAllText($GenFile, [System.Text.Encoding]::UTF8)).Trim())
                if ($curGen -ne $Gen) { $staticSkipped = $true }
            } catch {}
        }
        $stTarget = if ($staticSkipped) { "" } else { Normalize-FullPath $SetStatic }
        if ($stTarget -and (Test-Path -LiteralPath $stTarget -PathType Leaf)) {
            $fastBridge = Ensure-SteamBridgeExe
            if ($fastBridge -and (Test-Path -LiteralPath $fastBridge)) {
                $stArgs = @()
                if ($we.Exe) { $stArgs += @("--we-exe", $we.Exe) }
                if ($Gen -gt 0 -and $GenFile -ne "") { $stArgs += @("--gen-file", $GenFile, "--gen", "$Gen") }
                $stArgs += @("set-static", $stTarget)
                $stRaw = & $fastBridge @stArgs 2>$null
                if ($stRaw) {
                    try {
                        $stObj = ($stRaw -join "`n") | ConvertFrom-Json
                        if ($stObj) {
                            $staticOk = [bool]$stObj.ok
                            $staticFallback = [bool]$stObj.fallback
                            if ($stObj.superseded) { $staticSkipped = $true }
                            if ($stObj.appliedPath) { $appliedStaticPath = [string]$stObj.appliedPath }
                            if ($stObj.desktopLayout) { $closeDesktopLayout = $stObj.desktopLayout }
                        }
                    } catch {
                        $staticFallback = $true
                    }
                } else {
                    $staticFallback = $true
                }
            } else {
                if (-not ("YasbStaticWallpaper" -as [type])) {
                    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;

public static class YasbStaticWallpaper {
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    public static extern bool SystemParametersInfoW(uint uiAction, uint uiParam, string pvParam, uint fWinIni);
}
"@
                }
                $staticOk = [bool][YasbStaticWallpaper]::SystemParametersInfoW(20, 0, $stTarget, 0x01 -bor 0x02)
                if ($staticOk) {
                    $appliedStaticPath = $stTarget
                    Start-Sleep -Milliseconds 680
                } else {
                    $staticFallback = $true
                }
            }
        }
    } elseif ($closed -and -not $stillActive) {
        Start-Sleep -Milliseconds 100
    }
    $closeOut = @{
        ok             = $true
        installed      = $we.Installed
        running        = [bool](Get-Process -Name "wallpaper64", "wallpaper32" -ErrorAction SilentlyContinue)
        closed         = $closed
        stillActive    = $stillActive
        staticOk       = $staticOk
        staticFallback = $staticFallback
        staticSkipped  = $staticSkipped
        appliedPath    = $appliedStaticPath
    }
    if ($null -ne $closeDesktopLayout) {
        $closeOut["desktopLayout"] = $closeDesktopLayout
    }
    Write-Output (ConvertTo-AsciiJson $closeOut)
    return
}

# ── -Apply mode ──────────────────────────────────────────────────────────────
if ($Apply) {
    if (-not $we.Installed) {
        Write-Output (ConvertTo-AsciiJson @{ ok = $false; error = "Wallpaper Engine not installed" })
        return
    }
    $target = Normalize-FullPath $Apply
    if (-not (Test-Path -LiteralPath $target)) {
        Write-Output (ConvertTo-AsciiJson @{ ok = $false; error = "Wallpaper project not found" })
        return
    }

    # Only check slow Get-CimInstance for windowless -safe mode if WE is running WITHOUT a tray window!
    if ($we.Running -and -not (Test-WeTrayWindow)) {
        try {
            $weProcNow = Get-CimInstance Win32_Process -Filter "Name='wallpaper64.exe' OR Name='wallpaper32.exe'" -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($weProcNow -and $weProcNow.CommandLine -match "-safe") {
                if ((Restart-WeProcess)) {
                    Reset-WeFaultyShutdown
                    Start-Process -FilePath $we.Exe -ArgumentList "-silent" -WindowStyle Hidden
                    for ($i = 0; $i -lt 30; $i++) {
                        Start-Sleep -Milliseconds 200
                        if (Test-WeTrayWindow) { break }
                    }
                    Start-Sleep -Milliseconds 500
                }
            }
        } catch {}
    }

    # Ensure Wallpaper Engine is running before sending -control openWallpaper
    $autostartFlippedOn = $false
    if (-not $we.Running) {
        try {
            $curAuto = Normalize-BoolVal ((Get-GlobalSettingsObj $we.ConfigPath).autostart) $true
            if (-not $curAuto) {
                if (Set-WeAutostartValue $we.ConfigPath $true) {
                    $autostartFlippedOn = $true
                }
            }
        } catch {}
        Start-Process -FilePath $we.Exe -ArgumentList "-silent" -WindowStyle Hidden
        for ($i = 0; $i -lt 30; $i++) {
            Start-Sleep -Milliseconds 200
            if (Test-WeTrayWindow) { break }
        }
        Start-Sleep -Milliseconds 500
    }

    # Probe live WE window + physical monitor count BEFORE openWallpaper so wait-we-settle
    # holds TransitionOverlay until WE finishes its full internal WPEUIFadeWindow crossfade!
    $bridgeExe = Ensure-SteamBridgeExe
    $wasActive = $false
    $beforeHwnd = [int64]0
    $actualMonCount = 0
    $applyDesktopLayout = $null
    if ($bridgeExe -and (Test-Path -LiteralPath $bridgeExe)) {
        try {
            $probeRaw = & $bridgeExe probe-active 2>$null
            if ($probeRaw) {
                $probeObj = ($probeRaw -join "`n") | ConvertFrom-Json
                if ($probeObj -and $probeObj.ok) {
                    $wasActive = [bool]$probeObj.active
                    if ($null -ne $probeObj.hwnd) { $beforeHwnd = [int64]$probeObj.hwnd }
                    if ($probeObj.desktopLayout) {
                        $applyDesktopLayout = $probeObj.desktopLayout
                        if ($probeObj.desktopLayout.monitors) {
                            $actualMonCount = @($probeObj.desktopLayout.monitors).Count
                        }
                    }
                }
            }
        } catch {}
    }
    $effScreenCount = if ($actualMonCount -gt 0) { $actualMonCount } else { $ScreenCount }

    # Snapshot current active directory & WE browse transition duration BEFORE openWallpaper
    $targetDir = (Split-Path -Parent $target).TrimEnd('\', '/').ToLowerInvariant()
    $prevActiveInfo = Get-ActiveWeFromConfig $we.ConfigPath
    $prevDir = if ($prevActiveInfo -and $prevActiveInfo.ActiveDir) { $prevActiveInfo.ActiveDir.TrimEnd('\', '/').ToLowerInvariant() } else { "" }
    $weFadeMs = 0
    try {
        if ($we.ConfigPath -and (Test-Path -LiteralPath $we.ConfigPath)) {
            $cfgObj = [System.IO.File]::ReadAllText($we.ConfigPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
            $uEnt = Get-WeUserConfigEntry $cfgObj
            $bt = if ($uEnt -and $uEnt.general -and $uEnt.general.user) { $uEnt.general.user.browsetransition } else { $null }
            # Fallback: if Get-WeUserConfigEntry picked an incomplete profile (e.g. `lutfa` vs `lutfan`),
            # read browsetransition from the profile that actually owns selectedwallpapers.
            if (-not $bt -or $null -eq $bt.transition -or [string]$bt.transition -eq "") {
                foreach ($prop in $cfgObj.PSObject.Properties) {
                    if ($prop.Name -eq '?installdirectory') { continue }
                    $cand = $prop.Value
                    $candSel = if ($cand -and $cand.general -and $cand.general.wallpaperconfig) { $cand.general.wallpaperconfig.selectedwallpapers } else { $null }
                    $candBt = if ($cand -and $cand.general -and $cand.general.user) { $cand.general.user.browsetransition } else { $null }
                    if ($candSel -and ($candSel.PSObject.Properties | Where-Object { $_.Value -and $_.Value.file }) -and $candBt) {
                        $bt = $candBt
                        break
                    }
                }
            }
            $weFadeMs = Get-WeBrowseFadeMsFromObj $bt
        }
    } catch {}

    # Send openWallpaper DIRECTLY without waking the old wallpaper via `-control play` first
    # (sending `-control play` first loads the previous scene and causes WE to drop `openWallpaper` as reentrant!).
    $sendOpen = {
        if ($Monitor -ge 0) {
            & $we.Exe -control openWallpaper -file $target -monitor "$Monitor" 2>$null
        } elseif ($effScreenCount -gt 1) {
            for ($m = 0; $m -lt $effScreenCount; $m++) {
                & $we.Exe -control openWallpaper -file $target -monitor "$m" 2>$null
            }
        } else {
            & $we.Exe -control openWallpaper -file $target 2>$null
        }
    }
    & $sendOpen

    $testDirMatch = {
        param($info)
        if (-not $info) { return $false }
        $cands = New-Object System.Collections.Generic.List[string]
        if ($info.ActiveDir) { $cands.Add($info.ActiveDir.TrimEnd('\', '/').ToLowerInvariant()) }
        if ($info.Monitors) {
            foreach ($v in $info.Monitors.Values) {
                if ($v) { $cands.Add(([string]$v).TrimEnd('\', '/').ToLowerInvariant()) }
            }
        }
        $pref = "$targetDir\"
        foreach ($c in $cands) {
            if ($c -eq $targetDir -or $c.StartsWith($pref)) { return $true }
        }
        return $false
    }

    # Wait up to ~4.5s for WE to accept openWallpaper (config.json points to $targetDir) AND display its live window,
    # retrying cleanly if WE dropped an early command as reentrant, and sending `-control play` ONLY if WE updated config
    # while still stopped!
    $sameTarget = & $testDirMatch $prevActiveInfo
    $accepted = $sameTarget
    $retries = 0
    $played = $false
    $isWinActive = $false
    for ($wait = 0; $wait -lt 36; $wait++) {
        Start-Sleep -Milliseconds 125
        if (-not $accepted) {
            $nowInfo = Get-ActiveWeFromConfig $we.ConfigPath
            if (& $testDirMatch $nowInfo) {
                $accepted = $true
            } elseif (-not $played -and $wait -eq 10 -and -not (Test-WeDesktopWindowActive)) {
                # WE ignored openWallpaper while stopped: wake it cleanly, let it settle, then re-send openWallpaper
                $played = $true
                & $we.Exe -control play 2>$null
                Start-Sleep -Milliseconds 650
                & $sendOpen
            } elseif ($retries -lt 2 -and ($wait -eq 12 -or $wait -eq 22)) {
                $retries++
                & $sendOpen
            }
        }
        if ($accepted) {
            $isWinActive = Test-WeDesktopWindowActive
            if ($isWinActive) {
                break
            }
            if (-not $played -and $wait -ge 7) {
                $played = $true
                & $we.Exe -control play 2>$null
            } elseif ($played -and $retries -lt 2 -and ($wait -eq 12 -or $wait -eq 22)) {
                $retries++
                & $sendOpen
            }
        }
    }

    # Resolve target project metadata (type + file + preview) BEFORE settling so mute runs first
    $dir = Split-Path -Parent $target
    $metaType = ""
    $metaFile = ""
    $metaDecl = ""
    try {
        $meta = [System.IO.File]::ReadAllText($target, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        if ($meta.type) { $metaType = ([string]$meta.type).Trim().ToLowerInvariant() }
        if ($meta.file) { $metaFile = ([string]$meta.file).Trim().ToLowerInvariant() }
        if ($meta.preview) { $metaDecl = [string]$meta.preview }
    } catch {}
    $isVideo = ($metaType -eq "video") -or ($metaFile -match '\.(mp4|webm|mkv|mov|avi|wmv)$')
    $extraMs = if ($metaType -eq "web" -or $metaType -eq "application") { 250 } else { 0 }

    # Send mute BEFORE settle to avoid audio pops, but defer pause until AFTER frame 1 renders!
    if ($Muted) {
        & $we.Exe -control mute 2>$null
    }

    # Wait until WE finishes its FULL internal crossfade AND renders its first real non-placeholder live frame
    # BEHIND our opaque TransitionOverlay (eliminates static->static wipes & blank CEF pops!).
    $settleFrameReady = $false
    $settleSuperseded = $false
    if ($bridgeExe -and (Test-Path -LiteralPath $bridgeExe)) {
        try {
            $settleArgs = @(
                "wait-we-settle",
                "--fade-ms", "$weFadeMs",
                "--was-active", $(if ($wasActive) { "1" } else { "0" }),
                "--before-hwnd", "$beforeHwnd",
                "--extra-ms", "$extraMs",
                "--same-target", $(if ($sameTarget) { "1" } else { "0" })
            )
            if ($metaType) { $settleArgs += @("--type", $metaType) }
            if ($OldFrame -and (Test-Path -LiteralPath $OldFrame)) { $settleArgs += @("--old-frame", $OldFrame) }
            if ($GenFile -and $Gen -gt 0) { $settleArgs += @("--gen-file", $GenFile, "--gen", "$Gen") }
            $settleRaw = & $bridgeExe @settleArgs 2>$null
            if ($settleRaw) {
                $settleObj = ($settleRaw -join "`n") | ConvertFrom-Json
                if ($settleObj) {
                    $settleFrameReady = [bool]$settleObj.frameReady
                    $settleSuperseded = [bool]$settleObj.superseded
                }
            }
        } catch {
            $fallbackMs = if ($weFadeMs -gt 0) { $weFadeMs + 750 + $extraMs } else { 680 + $extraMs }
            Start-Sleep -Milliseconds $fallbackMs
        }
    } else {
        $fallbackMs = if ($weFadeMs -gt 0) { $weFadeMs + 750 + $extraMs } else { 680 + $extraMs }
        Start-Sleep -Milliseconds $fallbackMs
    }

    if ($Paused -and -not $settleSuperseded) {
        & $we.Exe -control pause 2>$null
    }

    # Capture HD live still when missing and frameReady succeeded (never for video: we-hd-preview.py
    # extracts authoritative stills directly from the video file without desktop-capture races!)
    $liveSnapPath = ""
    $hdForApply = Get-WeHdPreviewInfo $dir
    if (-not $isVideo -and -not $settleSuperseded -and $settleFrameReady -and (-not $hdForApply -or -not $hdForApply.Path) -and $bridgeExe -and (Test-Path -LiteralPath $bridgeExe)) {
        try {
            $cdir = Join-Path $env:LOCALAPPDATA "YASB\data\Wallpapers\we_hd_previews"
            if (-not (Test-Path -LiteralPath $cdir)) { New-Item -ItemType Directory -Path $cdir -Force | Out-Null }
            $normKeyDir = $dir.TrimEnd('\', '/').ToLowerInvariant()
            $md5 = [System.Security.Cryptography.MD5]::Create()
            $hashBytes = $md5.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($normKeyDir))
            $md5.Dispose()
            $key16 = ([System.BitConverter]::ToString($hashBytes, 0, 8) -replace '-', '').ToLowerInvariant()
            $dstSnap = Join-Path $cdir "${key16}_ext.jpg"
            $capArgs = @("--max-dim", "1920", "--reject-static")
            if ($OldFrame -and (Test-Path -LiteralPath $OldFrame)) { $capArgs += @("--old-frame", $OldFrame) }
            $capArgs += @("capture-desktop-we", $dstSnap)
            $capRaw = & $bridgeExe @capArgs 2>$null
            if ($capRaw) {
                $capObj = ($capRaw -join "`n") | ConvertFrom-Json
                if ($capObj -and $capObj.ok -and $capObj.std -ge 18.0 -and $capObj.mean -ge 10.0 -and $capObj.edge -ge 4.0 -and (Test-Path -LiteralPath $dstSnap)) {
                    $liveSnapPath = $dstSnap
                }
            }
        } catch {}
    }

    # Resolve HD preview first for Matugen
    $previewToUse = if ($liveSnapPath -and (Test-Path -LiteralPath $liveSnapPath)) {
        $liveSnapPath
    } elseif ($hdForApply -and $hdForApply.Path) {
        $hdForApply.Path
    } elseif ($Preview -and (Test-Path -LiteralPath $Preview)) {
        Normalize-FullPath $Preview
    } else {
        Resolve-PreviewPath $dir $metaDecl
    }

    $matugenRan = $false
    if (-not $settleSuperseded -and $RunMatugen -and $previewToUse -and (Test-Path -LiteralPath $previewToUse)) {
        $matugenScript = Join-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) "themes\matugen.ps1"
        if (Test-Path -LiteralPath $matugenScript) {
            & $matugenScript -Image $previewToUse
            $matugenRan = $true
        }
    }

    $applyOut = @{
        ok                = (-not $settleSuperseded)
        superseded        = $settleSuperseded
        frameReady        = $settleFrameReady
        activeProjectPath = $target
        previewPath       = $previewToUse
        liveSnapPath      = $liveSnapPath
        matugenRan        = $matugenRan
    }
    if ($autostartFlippedOn) {
        $applyOut["autostart"] = $true
    }
    if ($null -ne $applyDesktopLayout) {
        $applyOut["desktopLayout"] = $applyDesktopLayout
    }
    Write-Output (ConvertTo-AsciiJson $applyOut)
    return
}

function Get-SubscribedWorkshopInfo([string]$WeDir, $SteamLibs) {
    $cachePath = if ($WeDir) { Join-Path $WeDir "bin\workshopcache.json" } else { "" }
    $hasCache = [bool]($cachePath -and (Test-Path -LiteralPath $cachePath))
    $cacheUser64 = ""
    $rawCache = $null

    # Extract only the 64-bit user ID quickly; defer heavy JSON parse of workshopcache.json
    # unless Steam's authoritative 431960_subscriptions.vdf is unavailable.
    if ($hasCache) {
        try {
            $rawCache = [System.IO.File]::ReadAllText($cachePath, [System.Text.Encoding]::UTF8)
            $um = [regex]::Match($rawCache, '"user"\s*:\s*"?(\d{17})"?')
            if ($um.Success) { $cacheUser64 = $um.Groups[1].Value }
        } catch {
            $hasCache = $false
            $rawCache = $null
        }
    }

    # Locate Steam userdata\<accountId>\ugc\431960_subscriptions.vdf
    $accountId = ""
    if ($cacheUser64 -match '^\d{17}$') {
        try {
            $diff = [int64]$cacheUser64 - [int64]76561197960265728
            if ($diff -gt 0) { $accountId = [string]$diff }
        } catch {}
    }

    $subsPath = ""
    $bestSubsTime = [datetime]::MinValue
    foreach ($lib in $SteamLibs) {
        if (-not $accountId) {
            $lu = Join-Path $lib "config\loginusers.vdf"
            if (Test-Path -LiteralPath $lu) {
                try {
                    $luRaw = [System.IO.File]::ReadAllText($lu, [System.Text.Encoding]::UTF8)
                    $m = [regex]::Match($luRaw, '"(\d{17})"\s*\{[^}]*"MostRecent"\s+"1"')
                    if (-not $m.Success) { $m = [regex]::Match($luRaw, '"(\d{17})"\s*\{') }
                    if ($m.Success) {
                        $diff = [int64]$m.Groups[1].Value - [int64]76561197960265728
                        if ($diff -gt 0) { $accountId = [string]$diff }
                    }
                } catch {}
            }
        }
        if ($accountId) {
            $cand = Join-Path $lib "userdata\$accountId\ugc\431960_subscriptions.vdf"
            if (Test-Path -LiteralPath $cand) {
                $subsPath = Normalize-FullPath $cand
                $bestSubsTime = (Get-Item -LiteralPath $cand).LastWriteTimeUtc
                break
            }
        }
        $ud = Join-Path $lib "userdata"
        if (Test-Path -LiteralPath $ud) {
            $found = Get-ChildItem -LiteralPath $ud -Directory -ErrorAction SilentlyContinue | ForEach-Object {
                $c = Join-Path $_.FullName "ugc\431960_subscriptions.vdf"
                if (Test-Path -LiteralPath $c) { Get-Item -LiteralPath $c }
            } | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1
            if ($found -and $found.LastWriteTimeUtc -gt $bestSubsTime) {
                $subsPath = Normalize-FullPath $found.FullName
                $bestSubsTime = $found.LastWriteTimeUtc
            }
        }
    }

    $hasSubs = [bool]($subsPath -and (Test-Path -LiteralPath $subsPath))
    $subsIds = @{}
    if ($hasSubs) {
        try {
            $rawSubs = [System.IO.File]::ReadAllText($subsPath, [System.Text.Encoding]::UTF8)
            foreach ($m in [regex]::Matches($rawSubs, '"(?:publishedfileid|fileid)"\s+"(\d{6,})"')) {
                $id = $m.Groups[1].Value
                if ($id -ne "431960") { $subsIds[$id] = $true }
            }
            foreach ($m in [regex]::Matches($rawSubs, '"(\d{6,})"\s*\{')) {
                $id = $m.Groups[1].Value
                if ($id -ne "431960") { $subsIds[$id] = $true }
            }
        } catch {
            $hasSubs = $false
        }
    }

    # Always prefer Steam's authoritative subscriptions.vdf over WE's stale workshopcache.json
    $hasFilter = $false
    $activeSet = @{}
    if ($hasSubs) {
        $hasFilter = $true
        $activeSet = $subsIds
    } elseif ($hasCache -and $rawCache) {
        $cacheIds = @{}
        try {
            $obj = $rawCache | ConvertFrom-Json
            if ($obj -and ($null -ne $obj.wallpapers)) {
                $wpJson = $obj.wallpapers | ConvertTo-Json -Depth 6 -Compress
                if ($wpJson) {
                    foreach ($m in [regex]::Matches($wpJson, '(?<!\d)(\d{7,12})(?!\d)')) {
                        $cacheIds[$m.Groups[1].Value] = $true
                    }
                }
            }
            $hasFilter = $true
            $activeSet = $cacheIds
        } catch {
            $hasCache = $false
        }
    }

    return [PSCustomObject]@{
        HasFilter         = $hasFilter
        Ids               = $activeSet
        WorkshopCachePath = if ($hasCache) { Normalize-FullPath $cachePath } else { "" }
        SubscriptionsPath = if ($hasSubs) { $subsPath } else { "" }
    }
}

function Get-DesktopWallpaperLayout([string]$BridgeExe) {
    if ($BridgeExe -and (Test-Path -LiteralPath $BridgeExe)) {
        try {
            $raw = & $BridgeExe desktop-layout 2>$null
            if ($raw) {
                $obj = $raw | ConvertFrom-Json
                if ($obj -and $obj.ok -and $obj.desktopLayout) {
                    return $obj.desktopLayout
                }
            }
        } catch {}
    }
    $fitMode = "fill"
    $maxVd = 0
    $maxMon = 0
    $pano = 2.22
    $bgHex = "#000000"
    try {
        $dp = Get-ItemProperty "HKCU:\Control Panel\Desktop" -ErrorAction SilentlyContinue
        if ($dp) {
            $tile = ([string]$dp.TileWallpaper).Trim()
            $style = ([string]$dp.WallpaperStyle).Trim()
            if ($tile -eq "1") { $fitMode = "tile" }
            elseif ($style -eq "0") { $fitMode = "center" }
            elseif ($style -eq "2") { $fitMode = "stretch" }
            elseif ($style -eq "6") { $fitMode = "fit" }
            elseif ($style -eq "22") { $fitMode = "span" }
            else { $fitMode = "fill" }
            if ($null -ne $dp.MaxVirtualDesktopDimension) { $maxVd = [int]$dp.MaxVirtualDesktopDimension }
            if ($null -ne $dp.MaxMonitorDimension) { $maxMon = [int]$dp.MaxMonitorDimension }
            if ($null -ne $dp.PanoramaThreshold -and [int]$dp.PanoramaThreshold -gt 0) { $pano = [double]$dp.PanoramaThreshold / 1000.0 }
        }
    } catch {}
    try {
        $bgRaw = [string]((Get-ItemProperty "HKCU:\Control Panel\Colors" -ErrorAction SilentlyContinue).Background)
        $parts = $bgRaw.Trim() -split '\s+'
        if ($parts.Length -ge 3) {
            $r = [Math]::Max(0, [Math]::Min(255, [int]$parts[0]))
            $g = [Math]::Max(0, [Math]::Min(255, [int]$parts[1]))
            $b = [Math]::Max(0, [Math]::Min(255, [int]$parts[2]))
            $bgHex = ("#{0:X2}{1:X2}{2:X2}" -f $r, $g, $b)
        }
    } catch {}
    return @{
        fitMode           = $fitMode
        bgColor           = $bgHex
        maxVirtualDesktop = $maxVd
        maxMonitor        = $maxMon
        panoramaThreshold = $pano
        monitors          = @()
        virtualRect       = $null
    }
}

# ── Default / -Scan mode ─────────────────────────────────────────────────────
$bridgeExe = Ensure-SteamBridgeExe
$probeObj = $null
if ($bridgeExe -and (Test-Path -LiteralPath $bridgeExe)) {
    try {
        $probeRaw = & $bridgeExe probe-active 2>$null
        if ($probeRaw) {
            $p = $probeRaw | ConvertFrom-Json
            if ($p -and $p.ok) { $probeObj = $p }
        }
    } catch {}
}
$desktopLayout = if ($probeObj -and $probeObj.desktopLayout) { $probeObj.desktopLayout } else { Get-DesktopWallpaperLayout $bridgeExe }
$steamRunning = [bool](Get-Process -Name "steam" -ErrorAction SilentlyContinue)
$staticRegWp = ""
try {
    $rawRegWp = [string]((Get-ItemProperty "HKCU:\Control Panel\Desktop" -ErrorAction SilentlyContinue).Wallpaper)
    if ($rawRegWp -and (Test-Path -LiteralPath $rawRegWp -PathType Leaf)) {
        $staticRegWp = Normalize-FullPath $rawRegWp
    }
} catch {}

if (-not $we.Installed) {
    Write-Output (ConvertTo-AsciiJson @{
        installed           = $false
        running             = $false
        active              = $false
        steamRunning        = $steamRunning
        weDir               = ""
        exePath             = ""
        configPath          = ""
        steamBridgePath     = $bridgeExe
        staticWallpaperPath = $staticRegWp
        desktopLayout       = $desktopLayout
        workshopCachePath   = ""
        subscriptionsPath   = ""
        activeDir           = ""
        activeProjectPath   = ""
        activePreviewPath   = ""
        activeTitle         = ""
        workshopCount       = 0
        defaultCount        = 0
        globalSettings      = @{}
        items               = @()
    })
    return
}

$activeWindow = if ($probeObj) { [bool]$probeObj.active } else { Test-WeDesktopWindowActive }
$parsedWeCfg = $null
if ($we.ConfigPath -and (Test-Path -LiteralPath $we.ConfigPath)) {
    try {
        $parsedWeCfg = [System.IO.File]::ReadAllText($we.ConfigPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
    } catch {}
}
$activeInfo = Get-ActiveWeFromConfig $we.ConfigPath $parsedWeCfg
$subInfo = Get-SubscribedWorkshopInfo $we.Dir $we.SteamLibs
$globalSettings = Get-GlobalSettingsObj $we.ConfigPath $parsedWeCfg

$items = New-Object System.Collections.Generic.List[object]
$seenDirs = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

# 1. Steam Workshop 431960 across WE's own steamapps and all Steam libraries
$workshopRoots = New-Object System.Collections.Generic.List[string]
$seenRoots = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

$weSteamapps = Split-Path -Parent (Split-Path -Parent $we.Dir)
if ($weSteamapps) {
    $ws = Normalize-FullPath (Join-Path $weSteamapps "workshop\content\431960")
    if ((Test-Path -LiteralPath $ws) -and $seenRoots.Add($ws)) { $workshopRoots.Add($ws) }
}
foreach ($lib in $we.SteamLibs) {
    $ws = Normalize-FullPath (Join-Path $lib "steamapps\workshop\content\431960")
    if ((Test-Path -LiteralPath $ws) -and $seenRoots.Add($ws)) { $workshopRoots.Add($ws) }
}

$workshopCount = 0
$nowUtc = [datetime]::UtcNow
foreach ($root in $workshopRoots) {
    $dirs = Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue | Sort-Object LastWriteTimeUtc -Descending
    foreach ($d in $dirs) {
        # Never hide freshly downloaded items (<5 min old) if Steam hasn't flushed 431960_subscriptions.vdf yet!
        $isFresh = ($nowUtc - $d.LastWriteTimeUtc).TotalSeconds -lt 300
        if ($subInfo.HasFilter -and -not $isFresh -and -not $subInfo.Ids.ContainsKey($d.Name)) {
            continue
        }
        $norm = Normalize-FullPath $d.FullName
        if (-not $seenDirs.Add($norm)) { continue }
        $proj = Read-WeProject $norm "workshop" $workshopRoots
        if ($proj) {
            $items.Add($proj)
            $workshopCount++
        }
    }
}

# 2. User projects (projects\myprojects)
$myProjectsDir = Join-Path $we.Dir "projects\myprojects"
if (Test-Path -LiteralPath $myProjectsDir) {
    $dirs = Get-ChildItem -LiteralPath $myProjectsDir -Directory -ErrorAction SilentlyContinue | Sort-Object LastWriteTimeUtc -Descending
    foreach ($d in $dirs) {
        $norm = Normalize-FullPath $d.FullName
        if (-not $seenDirs.Add($norm)) { continue }
        $proj = Read-WeProject $norm "myprojects" $workshopRoots
        if ($proj) {
            $items.Add($proj)
            $workshopCount++
        }
    }
}

# 3. Built-in default projects (projects\defaultprojects)
$defaultCount = 0
$defaultDir = Join-Path $we.Dir "projects\defaultprojects"
if (Test-Path -LiteralPath $defaultDir) {
    $dirs = Get-ChildItem -LiteralPath $defaultDir -Directory -ErrorAction SilentlyContinue | Sort-Object Name
    foreach ($d in $dirs) {
        $norm = Normalize-FullPath $d.FullName
        if (-not $seenDirs.Add($norm)) { continue }
        $proj = Read-WeProject $norm "default"
        if ($proj) {
            $items.Add($proj)
            $defaultCount++
        }
    }
}

$weConfigUserKey = Get-WeUserConfigKey $parsedWeCfg
$hasSelectedWallpapers = Test-WeConfigHasSelectedWallpapers $we.ConfigPath $parsedWeCfg

Write-Output (ConvertTo-AsciiJson @{
    installed             = $true
    running               = $we.Running
    active                = $activeWindow
    steamRunning          = $steamRunning
    weDir                 = $we.Dir
    exePath               = $we.Exe
    configPath            = $we.ConfigPath
    configUser            = $weConfigUserKey
    hasSelectedWallpapers = $hasSelectedWallpapers
    steamBridgePath       = $bridgeExe
    staticWallpaperPath   = $staticRegWp
    desktopLayout         = $desktopLayout
    workshopCachePath     = $subInfo.WorkshopCachePath
    subscriptionsPath     = $subInfo.SubscriptionsPath
    activeDir             = if ($activeWindow) { $activeInfo.ActiveDir } else { "" }
    activeProjectPath     = if ($activeWindow) { $activeInfo.ActiveProjectPath } else { "" }
    activePreviewPath     = if ($activeWindow) { $activeInfo.ActivePreviewPath } else { "" }
    activeTitle           = if ($activeWindow) { $activeInfo.ActiveTitle } else { "" }
    workshopCount         = $workshopCount
    defaultCount          = $defaultCount
    globalSettings        = $globalSettings
    items                 = $items.ToArray()
})
