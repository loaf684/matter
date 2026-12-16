# Generates the Material You palette for the given wallpaper via matugen and
# writes it atomically to themes/matugen-colors.json, consumed by themes/unified.qml.
#
# Usage:
#   matugen.ps1 "C:\path\to\wallpaper.jpg"   # generate for explicit wallpaper (static or WE preview)
#   matugen.ps1 -SyncCurrent                 # sync with active Wallpaper Engine preview or Windows wallpaper
#
# Silent no-op if matugen is not installed or yields nothing, so the theme
# falls back cleanly to its built-in accent color.
param(
    [string]$Image = "",
    [switch]$SyncCurrent
)

$ErrorActionPreference = "SilentlyContinue"

function Normalize-ImagePath([string]$Path) {
    if (-not $Path) { return "" }
    $p = $Path.Trim() -replace '^[/\\]\?[/\\]', ''
    $p = $p -replace '/', '\'
    try { $p = [System.IO.Path]::GetFullPath($p) } catch {}
    return $p.ToLowerInvariant()
}

function Get-ActiveWallpaperEnginePreview {
    $proc = Get-Process -Name "wallpaper64", "wallpaper32" -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $proc -or -not $proc.Path) { return "" }

    # Verify Wallpaper Engine actually has a live desktop window (not closed via closeWallpaper)
    if (-not ("YasbMatugenWpeProbe" -as [type])) {
        Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
using System.Text;

public static class YasbMatugenWpeProbe {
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
            if (IsWpeLiveChild(ch)) { found = true; return false; }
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
}
"@ -ErrorAction SilentlyContinue
    }
    try {
        if (-not [YasbMatugenWpeProbe]::HasActiveWallpaper()) { return "" }
    } catch {
        return ""
    }

    $weDir = Split-Path -Parent $proc.Path
    $cfgPath = Join-Path $weDir "config.json"
    if (-not (Test-Path -LiteralPath $cfgPath)) { return "" }

    try {
        $cfg = [System.IO.File]::ReadAllText($cfgPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        $sel = $null
        if ($env:USERNAME -and $cfg.PSObject.Properties[$env:USERNAME]) {
            $sel = $cfg.($env:USERNAME).general.wallpaperconfig.selectedwallpapers
        }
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
        if (-not $sel) { return "" }

        $file = ""
        foreach ($m in $sel.PSObject.Properties) {
            if (-not $m.Value -or -not $m.Value.file) { continue }
            $f = ($m.Value.file -replace '/', '\')
            if ($m.Name -eq "Monitor0" -or -not $file) { $file = $f }
        }
        if (-not $file) { return "" }

        $dir = if (Test-Path -LiteralPath $file -PathType Container) { $file } else { Split-Path -Parent $file }
        if (-not $dir -or -not (Test-Path -LiteralPath $dir)) { return "" }

        $pj = Join-Path $dir "project.json"
        if (Test-Path -LiteralPath $pj) {
            $meta = [System.IO.File]::ReadAllText($pj, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
            if ($meta.preview) {
                $cand = Join-Path $dir ([string]$meta.preview)
                if (Test-Path -LiteralPath $cand) { return $cand }
            }
        }
        foreach ($name in @("preview.jpg", "preview.png", "preview.gif", "preview.jpeg", "preview.webp")) {
            $cand = Join-Path $dir $name
            if (Test-Path -LiteralPath $cand) { return $cand }
        }
    } catch {}
    return ""
}

$out = Join-Path $PSScriptRoot "matugen-colors.json"

if ($SyncCurrent -or -not $Image) {
    # Prefer actively rendered Wallpaper Engine live wallpaper when present
    $wePreview = Get-ActiveWallpaperEnginePreview
    if ($wePreview -and (Test-Path -LiteralPath $wePreview)) {
        $Image = $wePreview
    } else {
        $regWall = (Get-ItemProperty -Path "HKCU:\Control Panel\Desktop" -Name "WallPaper" -ErrorAction SilentlyContinue).WallPaper
        if ($regWall -and (Test-Path -LiteralPath $regWall)) {
            $Image = $regWall
        } elseif (-not $Image) {
            $transcoded = Join-Path $env:APPDATA "Microsoft\Windows\Themes\TranscodedWallpaper"
            if (Test-Path -LiteralPath $transcoded) { $Image = $transcoded }
        }
    }
}

if (-not $Image -or -not (Test-Path -LiteralPath $Image)) { return }

if ($SyncCurrent -and (Test-Path -LiteralPath $out)) {
    try {
        $existing = Get-Content -LiteralPath $out -Raw | ConvertFrom-Json
        $existingImg = Normalize-ImagePath $existing.image
        $targetImg = Normalize-ImagePath $Image
        if ($existingImg -and $existingImg -eq $targetImg -and $existing.colors.primary.dark.color) {
            return
        }
    } catch {}
}

$matugen = Get-Command matugen.exe -ErrorAction SilentlyContinue
if (-not $matugen) { $matugen = Get-Command matugen -ErrorAction SilentlyContinue }
if (-not $matugen) { return }

$json = & $matugen.Source image $Image --prefer=saturation -j hex -q 2>$null
if ($LASTEXITCODE -ne 0 -or -not $json) { return }

$tmp = "$out.tmp"
[System.IO.File]::WriteAllText($tmp, ($json -join "`n"), (New-Object System.Text.UTF8Encoding($false)))
Move-Item -LiteralPath $tmp -Destination $out -Force
