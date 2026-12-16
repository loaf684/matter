# Wallpaper Engine bridge for YASB Wallpapers widget.
# Detects Wallpaper Engine installation & Workshop/My/Default projects,
# detects whether a live WE wallpaper is actively rendered on the desktop,
# applies WE wallpapers (optionally running Matugen on their preview image),
# and closes active WE wallpapers cleanly when switching back to static images.
#
# Modes:
#   -Scan                      Print JSON catalog + installation/active status
#   -Apply <project.json>      Open wallpaper in WE (-Monitor -1 for all, >=0 for specific)
#                              Optional -Preview <path> and -RunMatugen
#   -Close [-Monitor <int>]    Close active WE wallpaper(s) without exiting WE
param(
    [switch]$Scan,
    [string]$Apply = "",
    [int]$Monitor = -1,
    [int]$ScreenCount = 1,
    [string]$Preview = "",
    [switch]$RunMatugen,
    [switch]$Close
)

$ErrorActionPreference = "SilentlyContinue"
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)

# Escape non-ASCII chars as \uXXXX so JSON stdout survives any Windows codepage intact.
function ConvertTo-AsciiJson($Obj, [int]$Depth = 6) {
    $json = $Obj | ConvertTo-Json -Depth $Depth -Compress
    if (-not $json) { return "{}" }
    $sb = New-Object System.Text.StringBuilder($json.Length)
    foreach ($ch in $json.ToCharArray()) {
        $code = [int]$ch
        if ($code -gt 127) {
            [void]$sb.AppendFormat("\u{0:x4}", $code)
        } else {
            [void]$sb.Append($ch)
        }
    }
    return $sb.ToString()
}

function Normalize-FullPath([string]$Path) {
    if (-not $Path) { return "" }
    $p = $Path.Trim() -replace '/', '\'
    try { $p = [System.IO.Path]::GetFullPath($p) } catch {}
    return $p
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

function Resolve-PreviewPath([string]$Dir, [string]$DeclaredPreview) {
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

function Get-ActiveWeFromConfig([string]$ConfigPath) {
    $result = [PSCustomObject]@{
        ActiveDir         = ""
        ActiveProjectPath = ""
        ActivePreviewPath = ""
        ActiveTitle       = ""
        Monitors          = @{}
    }
    if (-not $ConfigPath -or -not (Test-Path -LiteralPath $ConfigPath)) { return $result }

    try {
        $raw = [System.IO.File]::ReadAllText($ConfigPath, [System.Text.Encoding]::UTF8)
        $cfg = $raw | ConvertFrom-Json
        $userEntry = $null
        if ($env:USERNAME -and $cfg.PSObject.Properties[$env:USERNAME]) {
            $userEntry = $cfg.($env:USERNAME)
        }
        $sel = $userEntry.general.wallpaperconfig.selectedwallpapers
        if (-not $sel -or -not ($sel.PSObject.Properties | Where-Object { $_.Value -and $_.Value.file })) {
            foreach ($prop in $cfg.PSObject.Properties) {
                if ($prop.Name -eq '?installdirectory') { continue }
                $candSel = $prop.Value.general.wallpaperconfig.selectedwallpapers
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

function Read-WeProject([string]$ProjectDir, [string]$SourceKind) {
    $pj = Join-Path $ProjectDir "project.json"
    if (-not (Test-Path -LiteralPath $pj)) { return $null }
    try {
        $raw = [System.IO.File]::ReadAllText($pj, [System.Text.Encoding]::UTF8)
        $meta = $raw | ConvertFrom-Json
    } catch {
        return $null
    }

    $previewPath = Resolve-PreviewPath $ProjectDir ([string]$meta.preview)
    if (-not $previewPath) { return $null }

    $title = ([string]$meta.title).Trim()
    if (-not $title) { $title = Split-Path -Leaf $ProjectDir }

    $rawType = ([string]$meta.type).Trim().ToLowerInvariant()
    if (-not $rawType) { $rawType = "scene" }

    $tags = @()
    if ($meta.tags) {
        foreach ($t in $meta.tags) {
            if ($t) { $tags += [string]$t }
        }
    }

    $isGif = $previewPath.ToLowerInvariant().EndsWith(".gif")
    $mtime = 0
    try {
        $mtime = [int64]((Get-Item -LiteralPath $ProjectDir).LastWriteTimeUtc - [datetime]"1970-01-01").TotalSeconds
    } catch {}

    return [PSCustomObject]@{
        projectPath  = (Normalize-FullPath $pj)
        dir          = (Normalize-FullPath $ProjectDir)
        title        = $title
        type         = $rawType
        source       = $SourceKind
        builtin      = ($SourceKind -eq "default")
        previewPath  = $previewPath
        previewIsGif = $isGif
        workshopId   = if ($meta.workshopid) { [string]$meta.workshopid } else { "" }
        tags         = $tags
        modified     = $mtime
    }
}

$we = Find-WallpaperEngine

if ($Close) {
    if ($we.Installed -and $we.Running) {
        if ($Monitor -ge 0) {
            & $we.Exe -control closeWallpaper -monitor "$Monitor" 2>$null
        } else {
            # Use -control stop when clearing all monitors so WE does not reclaim
            # the desktop when Windows broadcasts WM_SETTINGCHANGE (SPI_SETDESKWALLPAPER).
            & $we.Exe -control stop 2>$null
        }
    }
    Write-Output (ConvertTo-AsciiJson @{ ok = $true; closed = ($we.Installed -and $we.Running) })
    return
}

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

    # Ensure Wallpaper Engine is running before sending -control openWallpaper
    if (-not $we.Running) {
        Start-Process -FilePath $we.Exe -WindowStyle Hidden
        # Load YasbWpeProbe for tray detection
        [void](Test-WeDesktopWindowActive)
        for ($i = 0; $i -lt 30; $i++) {
            Start-Sleep -Milliseconds 200
            try {
                if ([YasbWpeProbe]::HasTrayWindow()) { break }
            } catch {}
        }
        Start-Sleep -Milliseconds 350
    }

    # If Wallpaper Engine was previously stopped (-control stop), it ignores
    # openWallpaper until -control play wakes it first.
    $wasActive = Test-WeDesktopWindowActive
    if (-not $wasActive) {
        & $we.Exe -control play 2>$null
        Start-Sleep -Milliseconds 350
    }

    if ($Monitor -ge 0) {
        & $we.Exe -control openWallpaper -file $target -monitor "$Monitor" 2>$null
    } elseif ($ScreenCount -gt 1) {
        for ($m = 0; $m -lt $ScreenCount; $m++) {
            & $we.Exe -control openWallpaper -file $target -monitor "$m" 2>$null
        }
    } else {
        & $we.Exe -control openWallpaper -file $target 2>$null
    }
    Start-Sleep -Milliseconds 300
    & $we.Exe -control play 2>$null

    # Resolve preview for Matugen
    $previewToUse = if ($Preview -and (Test-Path -LiteralPath $Preview)) {
        Normalize-FullPath $Preview
    } else {
        $dir = Split-Path -Parent $target
        $decl = ""
        try {
            $meta = [System.IO.File]::ReadAllText($target, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
            $decl = [string]$meta.preview
        } catch {}
        Resolve-PreviewPath $dir $decl
    }

    $matugenRan = $false
    if ($RunMatugen -and $previewToUse -and (Test-Path -LiteralPath $previewToUse)) {
        $matugenScript = Join-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) "themes\matugen.ps1"
        if (Test-Path -LiteralPath $matugenScript) {
            & $matugenScript -Image $previewToUse
            $matugenRan = $true
        }
    }

    Write-Output (ConvertTo-AsciiJson @{
        ok                = $true
        activeProjectPath = $target
        previewPath       = $previewToUse
        matugenRan        = $matugenRan
    })
    return
}

function Get-SubscribedWorkshopInfo([string]$WeDir, $SteamLibs) {
    $cachePath = if ($WeDir) { Join-Path $WeDir "bin\workshopcache.json" } else { "" }
    $hasCache = [bool]($cachePath -and (Test-Path -LiteralPath $cachePath))
    $cacheTime = [datetime]::MinValue
    $cacheUser64 = ""
    $cacheIds = @{}

    if ($hasCache) {
        try {
            $cacheTime = (Get-Item -LiteralPath $cachePath).LastWriteTimeUtc
            $rawCache = [System.IO.File]::ReadAllText($cachePath, [System.Text.Encoding]::UTF8)
            $obj = $rawCache | ConvertFrom-Json
            if ($obj -and $obj.user) {
                $cacheUser64 = [string]$obj.user
            }
            if ($obj -and ($null -ne $obj.wallpapers)) {
                # Schema-proof extraction: match any 7-12 digit Workshop ID appearing inside
                # the wallpapers payload (whether array or map, under any field name or path).
                # Since IDs are checked against actual directories in workshop\content\431960,
                # unrelated numeric fields (timestamps/sizes) cannot false-match folder names.
                $wpJson = $obj.wallpapers | ConvertTo-Json -Depth 6 -Compress
                if ($wpJson) {
                    foreach ($m in [regex]::Matches($wpJson, '(?<!\d)(\d{7,12})(?!\d)')) {
                        $cacheIds[$m.Groups[1].Value] = $true
                    }
                }
            }
        } catch {
            $hasCache = $false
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

    # Prefer whichever subscription source was updated most recently (Steam VDF vs WE cache)
    $hasFilter = $false
    $activeSet = @{}
    if ($hasCache -and $hasSubs) {
        $hasFilter = $true
        $activeSet = if ($cacheTime -ge $bestSubsTime) { $cacheIds } else { $subsIds }
    } elseif ($hasSubs) {
        $hasFilter = $true
        $activeSet = $subsIds
    } elseif ($hasCache) {
        $hasFilter = $true
        $activeSet = $cacheIds
    }

    return [PSCustomObject]@{
        HasFilter         = $hasFilter
        Ids               = $activeSet
        WorkshopCachePath = if ($hasCache) { Normalize-FullPath $cachePath } else { "" }
        SubscriptionsPath = if ($hasSubs) { $subsPath } else { "" }
    }
}

# Default / -Scan mode
if (-not $we.Installed) {
    Write-Output (ConvertTo-AsciiJson @{
        installed         = $false
        running           = $false
        active            = $false
        exePath           = ""
        configPath        = ""
        workshopCachePath = ""
        subscriptionsPath = ""
        activeDir         = ""
        activeProjectPath = ""
        activePreviewPath = ""
        activeTitle       = ""
        workshopCount     = 0
        defaultCount      = 0
        items             = @()
    })
    return
}

$activeWindow = Test-WeDesktopWindowActive
$activeInfo = Get-ActiveWeFromConfig $we.ConfigPath
$subInfo = Get-SubscribedWorkshopInfo $we.Dir $we.SteamLibs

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
foreach ($root in $workshopRoots) {
    $dirs = Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue | Sort-Object LastWriteTimeUtc -Descending
    foreach ($d in $dirs) {
        if ($subInfo.HasFilter -and -not $subInfo.Ids.ContainsKey($d.Name)) {
            continue
        }
        $norm = Normalize-FullPath $d.FullName
        if (-not $seenDirs.Add($norm)) { continue }
        $proj = Read-WeProject $norm "workshop"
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
        $proj = Read-WeProject $norm "myprojects"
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

Write-Output (ConvertTo-AsciiJson @{
    installed         = $true
    running           = $we.Running
    active            = $activeWindow
    exePath           = $we.Exe
    configPath        = $we.ConfigPath
    workshopCachePath = $subInfo.WorkshopCachePath
    subscriptionsPath = $subInfo.SubscriptionsPath
    activeDir         = if ($activeWindow) { $activeInfo.ActiveDir } else { "" }
    activeProjectPath = if ($activeWindow) { $activeInfo.ActiveProjectPath } else { "" }
    activePreviewPath = if ($activeWindow) { $activeInfo.ActivePreviewPath } else { "" }
    activeTitle       = if ($activeWindow) { $activeInfo.ActiveTitle } else { "" }
    workshopCount     = $workshopCount
    defaultCount      = $defaultCount
    items             = $items.ToArray()
})
