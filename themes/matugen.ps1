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
    [string]$OverrideKey = "",
    [switch]$SyncCurrent,
    [switch]$Force
)

$ErrorActionPreference = "SilentlyContinue"
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)

function Normalize-ImagePath([string]$Path) {
    if (-not $Path) { return "" }
    $p = $Path.Trim() -replace '^[/\\]{1,2}\?[/\\]', ''
    $p = $p -replace '/', '\'
    try { $p = [System.IO.Path]::GetFullPath($p) } catch {}
    return $p.ToLowerInvariant()
}

function Get-ActiveWallpaperEnginePreview {
    $proc = Get-Process -Name "wallpaper64", "wallpaper32" -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $proc -or -not $proc.Path) { return "" }

    # Verify Wallpaper Engine actually has a live desktop window (not closed via closeWallpaper)
    # Fast path (~25ms) via precompiled we-steam-bridge.exe before falling back to Add-Type
    $hasActive = $null
    $fastBridge = Join-Path $env:LOCALAPPDATA "YASB\data\Wallpapers\we-steam-bridge.exe"
    if (Test-Path -LiteralPath $fastBridge) {
        try {
            $probeOut = & $fastBridge probe-active 2>$null
            if ($probeOut) {
                $probeObj = $probeOut | ConvertFrom-Json
                if ($probeObj -and $probeObj.ok) { $hasActive = [bool]$probeObj.active }
            }
        } catch {}
    }
    if ($null -eq $hasActive) {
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
            $hasActive = [YasbMatugenWpeProbe]::HasActiveWallpaper()
        } catch {
            $hasActive = $false
        }
    }
    if (-not $hasActive) { return "" }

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

function Get-CanonicalOverrideKeys([string]$ImgPath, [string]$ExplicitKey) {
    $keys = New-Object System.Collections.Generic.List[string]
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $addKey = {
        param([string]$k)
        if (-not $k) { return }
        $t = $k.Trim().ToLowerInvariant()
        if ($t -and $seen.Add($t)) { $keys.Add($t) }
    }
    if ($ExplicitKey) {
        $ek = $ExplicitKey.Trim()
        if ($ek -match '^(wh|wews):') {
            & $addKey $ek
        } else {
            & $addKey (Normalize-ImagePath $ek)
        }
        if ($ek -match '(?:^|[\\/])wallhaven-([a-z0-9]{6})\.[a-z0-9]+$') {
            & $addKey ("wh:" + $Matches[1])
        }
        if ($ek -match '[\\/]431960[\\/](\d{6,})[\\/]') {
            & $addKey ("wews:" + $Matches[1])
        }
    }
    if ($ImgPath) {
        $norm = Normalize-ImagePath $ImgPath
        & $addKey $norm
        if ($norm -match '(?:^|[\\/])wallhaven-([a-z0-9]{6})\.[a-z0-9]+$') {
            & $addKey ("wh:" + $Matches[1])
        }
        if ($norm -match '[\\/]431960[\\/](\d{6,})[\\/]') {
            & $addKey ("wews:" + $Matches[1])
        }
        try {
            $parentDir = Split-Path -Parent $ImgPath
            if ($parentDir) {
                $pj = Join-Path $parentDir "project.json"
                if (Test-Path -LiteralPath $pj) {
                    & $addKey (Normalize-ImagePath $pj)
                }
            }
        } catch {}
    }
    return $keys
}

function Get-ContrastOnHex([string]$HexColor) {
    try {
        $h = $HexColor.Trim().TrimStart('#')
        if ($h.Length -ne 6) { return "#FFFFFF" }
        $r = [Convert]::ToInt32($h.Substring(0, 2), 16) / 255.0
        $g = [Convert]::ToInt32($h.Substring(2, 2), 16) / 255.0
        $b = [Convert]::ToInt32($h.Substring(4, 2), 16) / 255.0
        $luma = 0.2126 * $r + 0.7152 * $g + 0.0722 * $b
        if ($luma -gt 0.56) { return "#11131A" }
    } catch {}
    return "#FFFFFF"
}

$out = Join-Path $PSScriptRoot "matugen-colors.json"
$univPath = Join-Path $env:LOCALAPPDATA "YASB\data\Matter\universal_settings.json"
$overridesPath = Join-Path $env:LOCALAPPDATA "YASB\data\Matter\matugen_overrides.json"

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

if ($SyncCurrent -and -not $Force -and (Test-Path -LiteralPath $out)) {
    try {
        $existing = [System.IO.File]::ReadAllText($out, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        $existingImg = Normalize-ImagePath $existing.image
        $targetImg = Normalize-ImagePath $Image
        $imgMtime = (Get-Item -LiteralPath $Image).LastWriteTimeUtc
        $outMtime = (Get-Item -LiteralPath $out).LastWriteTimeUtc
        $univStale = (Test-Path -LiteralPath $univPath) -and ((Get-Item -LiteralPath $univPath).LastWriteTimeUtc -gt $outMtime)
        $ovStale = (Test-Path -LiteralPath $overridesPath) -and ((Get-Item -LiteralPath $overridesPath).LastWriteTimeUtc -gt $outMtime)
        if ($existingImg -and $existingImg -eq $targetImg -and $existing.colors.primary.dark.color -and $imgMtime -le $outMtime -and -not $univStale -and -not $ovStale) {
            return
        }
    } catch {}
}

$matugen = Get-Command matugen.exe -ErrorAction SilentlyContinue
if (-not $matugen) { $matugen = Get-Command matugen -ErrorAction SilentlyContinue }
if (-not $matugen) { return }

# Read optional Matugen scheme type & contrast from Universal Settings
$schemeType = "scheme-tonal-spot"
$contrast = 0.0
if (Test-Path -LiteralPath $univPath) {
    try {
        $u = [System.IO.File]::ReadAllText($univPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        if ($u.matugenScheme -and ($u.matugenScheme -match '^scheme-[a-z-]+$')) {
            $schemeType = [string]$u.matugenScheme
        }
        if ($null -ne $u.matugenContrast) {
            $contrast = [Math]::Max(-1.0, [Math]::Min(1.0, [double]$u.matugenContrast))
        }
    } catch {}
}

# Check per-wallpaper Matugen palette overrides (matugen_overrides.json)
$matchedOverrideKey = ""
$overrideAccent = ""
if (Test-Path -LiteralPath $overridesPath) {
    try {
        $ovObj = [System.IO.File]::ReadAllText($overridesPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        if ($ovObj) {
            $ovLookup = @{}
            foreach ($p in $ovObj.PSObject.Properties) {
                if ($p.Name) { $ovLookup[$p.Name.ToLowerInvariant()] = $p.Value }
            }
            $candKeys = Get-CanonicalOverrideKeys $Image $OverrideKey
            foreach ($ck in $candKeys) {
                if ($ovLookup.ContainsKey($ck)) {
                    $ov = $ovLookup[$ck]
                    $matchedOverrideKey = $ck
                    if ($ov.scheme -and ([string]$ov.scheme -match '^scheme-[a-z-]+$')) {
                        $schemeType = [string]$ov.scheme
                    }
                    if ($null -ne $ov.contrast -and ([string]$ov.contrast -ne "")) {
                        $contrast = [Math]::Max(-1.0, [Math]::Min(1.0, [double]$ov.contrast))
                    }
                    if ($ov.accent -and ([string]$ov.accent -match '^#[0-9A-Fa-f]{6}$')) {
                        $overrideAccent = ([string]$ov.accent).ToUpperInvariant()
                    }
                    break
                }
            }
        }
    } catch {}
}

$matArgs = @("image", $Image, "--type", $schemeType, "--prefer=saturation", "-j", "hex", "-q")
if ([Math]::Abs($contrast) -ge 0.01) {
    $matArgs += @("--contrast", $contrast.ToString("0.00", [Globalization.CultureInfo]::InvariantCulture))
}
$json = & $matugen.Source @matArgs 2>$null
if ($LASTEXITCODE -ne 0 -or -not $json) {
    $json = & $matugen.Source image $Image --prefer=saturation -j hex -q 2>$null
}
if ($LASTEXITCODE -ne 0 -or -not $json) { return }

$rawJson = ($json -join "`n")
try {
    $parsed = $rawJson | ConvertFrom-Json
    if ($parsed) {
        $parsed | Add-Member -NotePropertyName "applied_scheme" -NotePropertyValue $schemeType -Force
        $parsed | Add-Member -NotePropertyName "applied_contrast" -NotePropertyValue ([Math]::Round($contrast, 2)) -Force
        if ($matchedOverrideKey) {
            $parsed | Add-Member -NotePropertyName "override_key" -NotePropertyValue $matchedOverrideKey -Force
        }
        if ($overrideAccent) {
            $parsed | Add-Member -NotePropertyName "override_accent" -NotePropertyValue $overrideAccent -Force
            $onAcc = Get-ContrastOnHex $overrideAccent
            if ($parsed.colors -and $parsed.colors.primary) {
                if ($parsed.colors.primary.dark) { $parsed.colors.primary.dark.color = $overrideAccent }
                if ($parsed.colors.primary.light) { $parsed.colors.primary.light.color = $overrideAccent }
            }
            if ($parsed.colors -and $parsed.colors.on_primary) {
                if ($parsed.colors.on_primary.dark) { $parsed.colors.on_primary.dark.color = $onAcc }
                if ($parsed.colors.on_primary.light) { $parsed.colors.on_primary.light.color = $onAcc }
            }
        }
        $rawJson = $parsed | ConvertTo-Json -Depth 12
    }
} catch {}

$tmp = "$out.$PID.tmp"
[System.IO.File]::WriteAllText($tmp, $rawJson, (New-Object System.Text.UTF8Encoding($false)))
Move-Item -LiteralPath $tmp -Destination $out -Force
