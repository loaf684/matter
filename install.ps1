<#
.SYNOPSIS
    One-command installer for the `matter` YASB 3 desktop bar theme.
.DESCRIPTION
    Downloads (or updates) `matter`, installs required Google Fonts per-user
    (Google Sans Flex + Material Symbols Rounded Outline & Filled, no admin needed),
    configures YASB_CONFIG_HOME, checks YASB 3 & Matugen, builds native Wallpapers
    bridges, configures non-interfering Wallpaper Engine settings when detected,
    and restarts YASB.
.EXAMPLE
    irm https://raw.githubusercontent.com/loaf684/matter/main/install.ps1 | iex
.EXAMPLE
    .\install.ps1
#>
[CmdletBinding()]
param(
    [string]$InstallDir = "",
    [switch]$SkipFonts,
    [switch]$SkipPythonDeps,
    [switch]$SkipWallpaperEngineConfig,
    [switch]$NoRestart
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$RepoUrl = "https://github.com/loaf684/matter.git"
$ZipUrl  = "https://github.com/loaf684/matter/archive/refs/heads/main.zip"

function Write-Step($msg) { Write-Host "`n==> $msg" -ForegroundColor Cyan }
function Write-Ok($msg)   { Write-Host "  [OK] $msg" -ForegroundColor Green }
function Write-Warn($msg) { Write-Host "  [!]  $msg" -ForegroundColor Yellow }
function Write-Info($msg) { Write-Host "       $msg" -ForegroundColor Gray }

Write-Host ""
Write-Host "  matter - YASB 3 Frosted-Glass Top Bar Installer" -ForegroundColor White
Write-Host "  https://github.com/loaf684/matter" -ForegroundColor DarkGray

# 1. Resolve target install directory
Write-Step "Locating matter installation directory"

$runningLocal = $false
if ($PSScriptRoot -and (Test-Path (Join-Path $PSScriptRoot "config.yaml")) -and (Test-Path (Join-Path $PSScriptRoot "themes\unified.qml"))) {
    $runningLocal = $true
}

if ([string]::IsNullOrWhiteSpace($InstallDir)) {
    if ($runningLocal) {
        $InstallDir = $PSScriptRoot
    } else {
        $InstallDir = Join-Path $env:USERPROFILE ".config\matter"
    }
}
$InstallDir = [System.IO.Path]::GetFullPath($InstallDir)

if ($runningLocal -and ($InstallDir -ieq [System.IO.Path]::GetFullPath($PSScriptRoot))) {
    Write-Ok "Using current cloned repository: $InstallDir"
} else {
    $parentDir = Split-Path -Parent $InstallDir
    if (-not (Test-Path $parentDir)) {
        New-Item -ItemType Directory -Force -Path $parentDir | Out-Null
    }

    $gitCmd = Get-Command git -ErrorAction SilentlyContinue
    if (Test-Path (Join-Path $InstallDir ".git")) {
        if ($gitCmd) {
            Write-Info "Updating existing clone in $InstallDir..."
            & git -C $InstallDir pull --ff-only
            if ($LASTEXITCODE -ne 0) {
                Write-Warn "git pull returned code $LASTEXITCODE; continuing with existing files."
            } else {
                Write-Ok "Updated $InstallDir"
            }
        } else {
            Write-Ok "Existing repo found at $InstallDir"
        }
    } else {
        if (Test-Path $InstallDir) {
            $backup = "${InstallDir}.backup-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
            Write-Warn "Existing folder found at $InstallDir - backing up to $backup"
            Move-Item -Path $InstallDir -Destination $backup
        }

        if ($gitCmd) {
            Write-Info "Cloning $RepoUrl -> $InstallDir..."
            & git clone --depth 1 $RepoUrl $InstallDir
            if ($LASTEXITCODE -ne 0) { throw "git clone failed (exit code $LASTEXITCODE)." }
            Write-Ok "Cloned matter to $InstallDir"
        } else {
            Write-Info "Git not found - downloading archive from GitHub..."
            $tmpDir = Join-Path $env:TEMP ("matter-install-" + [Guid]::NewGuid().ToString("N"))
            $zipFile = Join-Path $tmpDir "matter.zip"
            New-Item -ItemType Directory -Force -Path $tmpDir | Out-Null
            try {
                Invoke-WebRequest -Uri $ZipUrl -OutFile $zipFile -UseBasicParsing -TimeoutSec 60
                Expand-Archive -Path $zipFile -DestinationPath $tmpDir -Force
                $extracted = Get-ChildItem -Path $tmpDir -Directory | Where-Object { $_.Name -like "matter-*" } | Select-Object -First 1
                if (-not $extracted) { throw "Failed to locate extracted matter folder." }
                Move-Item -Path $extracted.FullName -Destination $InstallDir
                Write-Ok "Downloaded matter to $InstallDir"
            } finally {
                Remove-Item -Recurse -Force $tmpDir -ErrorAction SilentlyContinue
            }
        }
    }
}

# 2. Download and install required fonts per-user (no admin required)
if (-not $SkipFonts) {
    Write-Step "Installing required fonts (Google Sans Flex & Material Symbols Rounded)"

    $userFontsDir = Join-Path $env:LOCALAPPDATA "Microsoft\Windows\Fonts"
    if (-not (Test-Path $userFontsDir)) {
        New-Item -ItemType Directory -Force -Path $userFontsDir | Out-Null
    }
    $hkcuFontsKey = "HKCU:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts"
    if (-not (Test-Path $hkcuFontsKey)) {
        New-Item -Path $hkcuFontsKey -Force | Out-Null
    }
    $hkcuProps = Get-ItemProperty -Path $hkcuFontsKey -ErrorAction SilentlyContinue
    $hklmProps = Get-ItemProperty -Path "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts" -ErrorAction SilentlyContinue

    function Test-FontInstalled([string]$regName, [string]$fileName) {
        if ($hkcuProps -and ($hkcuProps.PSObject.Properties.Name -contains $regName)) { return $true }
        if ($hklmProps -and ($hklmProps.PSObject.Properties.Name -contains $regName)) { return $true }
        if (Test-Path (Join-Path $userFontsDir $fileName)) { return $true }
        return $false
    }

    function Get-GoogleFontManifest([string]$familyQuery) {
        $raw = (Invoke-WebRequest -Uri "https://fonts.google.com/download/list?family=$familyQuery" -UseBasicParsing -TimeoutSec 20).Content
        $clean = $raw -replace "^\)\]\}'\s*", ""
        return ($clean | ConvertFrom-Json).manifest.fileRefs
    }

    $nativeFontApi = $false
    try {
        if (-not ("MatterFontNative" -as [type])) {
            Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class MatterFontNative {
    [DllImport("gdi32.dll", CharSet = CharSet.Unicode)]
    public static extern int AddFontResourceW(string lpFileName);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern IntPtr SendMessageTimeoutW(IntPtr hWnd, uint Msg, UIntPtr wParam, IntPtr lParam, uint fuFlags, uint uTimeout, out UIntPtr lpdwResult);
}
"@ -ErrorAction Stop
        }
        $nativeFontApi = [bool]("MatterFontNative" -as [type])
    } catch {}

    $installedCount = 0
    $skippedCount   = 0

    $targets = @()
    try {
        $gsfRefs = Get-GoogleFontManifest "Google+Sans+Flex"
        $gsfVar = $gsfRefs | Where-Object { $_.filename -like "GoogleSansFlex-VariableFont*.ttf" } | Select-Object -First 1
        if ($gsfVar) {
            $targets += [pscustomobject]@{
                FileName = [System.IO.Path]::GetFileName($gsfVar.filename)
                RegName  = "Google Sans Flex Regular (TrueType)"
                Url      = $gsfVar.url
            }
        }
    } catch {
        Write-Warn "Could not query Google Sans Flex manifest: $($_.Exception.Message)"
    }

    try {
        $msrRefs = Get-GoogleFontManifest "Material+Symbols+Rounded"
        $msrWant = @{
            "static/MaterialSymbolsRounded-Regular.ttf"         = "Material Symbols Rounded Regular (TrueType)"
            "static/MaterialSymbolsRounded-Medium.ttf"          = "Material Symbols Rounded Medium (TrueType)"
            "static/MaterialSymbolsRounded-SemiBold.ttf"        = "Material Symbols Rounded SemiBold (TrueType)"
            "static/MaterialSymbolsRounded-Bold.ttf"            = "Material Symbols Rounded Bold (TrueType)"
            "static/MaterialSymbolsRounded_Filled-Regular.ttf"  = "Material Symbols Rounded Filled Regular (TrueType)"
            "static/MaterialSymbolsRounded_Filled-Medium.ttf"   = "Material Symbols Rounded Filled Medium (TrueType)"
            "static/MaterialSymbolsRounded_Filled-SemiBold.ttf" = "Material Symbols Rounded Filled SemiBold (TrueType)"
            "static/MaterialSymbolsRounded_Filled-Bold.ttf"     = "Material Symbols Rounded Filled Bold (TrueType)"
        }
        foreach ($ref in $msrRefs) {
            if ($msrWant.ContainsKey($ref.filename)) {
                $targets += [pscustomobject]@{
                    FileName = [System.IO.Path]::GetFileName($ref.filename)
                    RegName  = $msrWant[$ref.filename]
                    Url      = $ref.url
                }
            }
        }
    } catch {
        Write-Warn "Could not query Material Symbols Rounded manifest: $($_.Exception.Message)"
    }

    foreach ($t in $targets) {
        if (Test-FontInstalled $t.RegName $t.FileName) {
            $skippedCount++
            continue
        }
        $dest = Join-Path $userFontsDir $t.FileName
        Write-Info "Downloading $($t.FileName)..."
        try {
            Invoke-WebRequest -Uri $t.Url -OutFile $dest -UseBasicParsing -TimeoutSec 30
            New-ItemProperty -Path $hkcuFontsKey -Name $t.RegName -Value $dest -PropertyType String -Force | Out-Null
            if ($nativeFontApi) {
                [void][MatterFontNative]::AddFontResourceW($dest)
            }
            $installedCount++
        } catch {
            Write-Warn "Failed to install $($t.FileName): $($_.Exception.Message)"
        }
    }

    if ($installedCount -gt 0 -and $nativeFontApi) {
        $out = [UIntPtr]::Zero
        [void][MatterFontNative]::SendMessageTimeoutW([IntPtr]0xFFFF, 0x001D, [UIntPtr]::Zero, [IntPtr]::Zero, 2, 1000, [ref]$out)
    }

    if ($targets.Count -eq 0) {
        Write-Warn "Could not reach the Google Fonts manifest; fonts were not checked or installed."
    } elseif ($installedCount -gt 0) {
        Write-Ok "Installed $installedCount font file(s) ($skippedCount already present)"
    } else {
        Write-Ok "All required fonts are already installed ($skippedCount checked)"
    }
}

# 3. Point YASB_CONFIG_HOME to the installed matter directory
Write-Step "Configuring YASB_CONFIG_HOME"

$prevConfigHome = [Environment]::GetEnvironmentVariable("YASB_CONFIG_HOME", "User")
if ($prevConfigHome -and ($prevConfigHome -ine $InstallDir)) {
    Write-Info "Previous YASB_CONFIG_HOME was: $prevConfigHome"
}
[Environment]::SetEnvironmentVariable("YASB_CONFIG_HOME", $InstallDir, "User")
$env:YASB_CONFIG_HOME = $InstallDir
Write-Ok "Set YASB_CONFIG_HOME = $InstallDir"

# 4. Check YASB 3 & optional Matugen
Write-Step "Checking YASB 3 & optional tools"

$yasbExe = $null
$yasbCmd = Get-Command yasb -ErrorAction SilentlyContinue
if ($yasbCmd) {
    $yasbExe = $yasbCmd.Source
} else {
    foreach ($candidate in @(
        (Join-Path $env:ProgramFiles "YASB\yasb.exe"),
        (Join-Path $env:LOCALAPPDATA "Programs\YASB\yasb.exe")
    )) {
        if (Test-Path $candidate) { $yasbExe = $candidate; break }
    }
}

$matugenCmd = Get-Command matugen -ErrorAction SilentlyContinue
if ($matugenCmd) {
    Write-Ok "Matugen found: $($matugenCmd.Source) (dynamic wallpaper accents enabled)"
} else {
    Write-Warn "Matugen not found (optional - bar falls back cleanly to #5EA0FF accent)."
    Write-Info "Install anytime via: cargo install matugen  OR  scoop install matugen"
}

if (-not $SkipPythonDeps) {
    $pyCmd = Get-Command python -ErrorAction SilentlyContinue
    if ($pyCmd) {
        $pyProbeOk = $false
        $pyProbeOut = @()
        $prevEap = $ErrorActionPreference
        try {
            $ErrorActionPreference = "Continue"
            $pyProbeOut = @(& $pyCmd.Source -B -c "import importlib.util as u; req=[('cv2','opencv-python'),('PIL','pillow'),('numpy','numpy'),('onnxruntime','onnxruntime-directml'),('websocket','websocket-client')]; print('\n'.join(p for m,p in req if u.find_spec(m) is None))" 2>$null)
            $pyProbeOk = ($LASTEXITCODE -eq 0)
        } catch {
            $pyProbeOk = $false
        } finally {
            $ErrorActionPreference = $prevEap
        }

        if (-not $pyProbeOk) {
            Write-Warn "Python 3 is not installed or is a non-functional Windows Store stub (optional - install Python 3 for GPU subject-aware cutouts & HD WE previews)."
        } else {
            $missing = @($pyProbeOut | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
            if ($missing.Count -eq 0) {
                Write-Ok "Python AI/preview dependencies ready (OpenCV, Pillow, NumPy, ONNX Runtime, websocket-client)"
            } else {
                Write-Info "Installing Python dependencies for GPU subject-aware transitions & HD WE previews ($($missing -join ', '))..."
                $prevPipEap = $ErrorActionPreference
                try {
                    $ErrorActionPreference = "Continue"
                    & $pyCmd.Source -m pip install --quiet @missing
                    if ($LASTEXITCODE -eq 0) {
                        Write-Ok "Installed Python dependencies ($($missing -join ', '))"
                    } else {
                        Write-Warn "pip install exited with code $LASTEXITCODE; subject-aware will fall back gracefully."
                    }
                } catch {
                    Write-Warn "Could not install Python dependencies: $($_.Exception.Message)"
                } finally {
                    $ErrorActionPreference = $prevPipEap
                }
            }
        }
    } else {
        Write-Warn "Python 3 not found (optional - install Python 3 for GPU subject-aware cutouts & HD WE previews)."
    }
}

# 5. Stop YASB before updating native helpers (if restarting), build Wallpapers bridges, and tune Wallpaper Engine
if ($yasbExe) {
    Write-Ok "YASB found: $yasbExe"
    if (-not $NoRestart) {
        $running = Get-Process -Name "yasb" -ErrorAction SilentlyContinue
        if ($running) {
            Write-Step "Stopping YASB before updating helpers"
            $yasbcCmd = Get-Command yasbc -ErrorAction SilentlyContinue
            if ($yasbcCmd) {
                $prevStopEap = $ErrorActionPreference
                try {
                    $ErrorActionPreference = "Continue"
                    & $yasbcCmd.Source stop 2>$null | Out-Null
                } catch {} finally {
                    $ErrorActionPreference = $prevStopEap
                }
                Start-Sleep -Milliseconds 900
            }
            Get-Process -Name "yasb" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
            Start-Sleep -Milliseconds 600
        }
    }
}

Write-Step "Preparing Wallpapers native helpers & Wallpaper Engine settings"

$weScript = Join-Path $InstallDir "widgets\Wallpapers\wallpaper-engine.ps1"
$mediaBridgeScript = Join-Path $InstallDir "widgets\Wallpapers\ensure-bridge.ps1"
$nativePickerBuildScript = Join-Path $InstallDir "widgets\Wallpapers\native-picker\build.ps1"

if (Test-Path -LiteralPath $weScript) {
    $prevEap = $ErrorActionPreference
    try {
        $ErrorActionPreference = "Continue"
        $bridgeOut = (& powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File $weScript -BuildBridge 2>$null) -join "`n"
        if ($bridgeOut) {
            $bridgeObj = $bridgeOut | ConvertFrom-Json
            if ($bridgeObj -and $bridgeObj.ok) {
                Write-Ok "Wallpapers Steam/WE bridge ready: $($bridgeObj.bridgePath)"
            } else {
                Write-Warn "Could not pre-compile we-steam-bridge.exe (will compile on first launch)."
            }
        }
    } catch {
        Write-Warn "Could not pre-compile we-steam-bridge.exe: $($_.Exception.Message)"
    } finally {
        $ErrorActionPreference = $prevEap
    }
}

if (Test-Path -LiteralPath $mediaBridgeScript) {
    $prevEap = $ErrorActionPreference
    try {
        $ErrorActionPreference = "Continue"
        $mbOut = (& powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File $mediaBridgeScript 2>$null) -join "`n"
        if ($mbOut) {
            $mbObj = $mbOut | ConvertFrom-Json
            if ($mbObj -and $mbObj.ok) {
                Write-Ok "Media browser bridge ready: $($mbObj.bridgePath)"
            } else {
                Write-Warn "Could not pre-compile media-bridge.exe (will compile on first launch)."
            }
        }
    } catch {
        Write-Warn "Could not pre-compile media-bridge.exe: $($_.Exception.Message)"
    } finally {
        $ErrorActionPreference = $prevEap
    }
}

if (Test-Path -LiteralPath $nativePickerBuildScript) {
    $prevEap = $ErrorActionPreference
    try {
        $ErrorActionPreference = "Continue"
        $npOut = (& powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File $nativePickerBuildScript 2>$null) -join "`n"
        if ($npOut) {
            $npObj = $npOut | ConvertFrom-Json
            if ($npObj -and $npObj.ok) {
                Write-Ok "Native D3D11 Wallpaper Picker ready: $($npObj.exePath)"
            } else {
                Write-Warn "Could not pre-compile matter-picker.exe (will use QML fallback until Visual Studio C++ Build Tools are installed)."
            }
        }
    } catch {
        Write-Warn "Could not pre-compile matter-picker.exe: $($_.Exception.Message)"
    } finally {
        $ErrorActionPreference = $prevEap
    }
}

if (-not $SkipWallpaperEngineConfig -and (Test-Path -LiteralPath $weScript)) {
    $prevEap = $ErrorActionPreference
    try {
        $ErrorActionPreference = "Continue"
        $weOptOut = (& powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File $weScript -OptimizeForMatter 2>$null) -join "`n"
        if ($weOptOut) {
            $weOpt = $weOptOut | ConvertFrom-Json
            if ($weOpt -and $weOpt.ok) {
                if ($weOpt.changed) {
                    $appliedList = if ($weOpt.applied) { ($weOpt.applied -join ", ") } else { "updated" }
                    Write-Ok "Configured Wallpaper Engine for Matter ($appliedList)"
                } else {
                    Write-Ok "Wallpaper Engine settings are already optimized for Matter"
                }
            } elseif ($weOpt -and (-not $weOpt.installed)) {
                Write-Info "Wallpaper Engine not detected (optional - install via Steam for live wallpapers)."
            } else {
                $weErr = if ($weOpt -and $weOpt.error) { $weOpt.error } else { "unknown error" }
                Write-Warn "Could not tune Wallpaper Engine settings: $weErr"
            }
        }
    } catch {
        Write-Warn "Could not tune Wallpaper Engine settings: $($_.Exception.Message)"
    } finally {
        $ErrorActionPreference = $prevEap
    }
}

if ($yasbExe) {
    if (-not $NoRestart) {
        Write-Step "Launching YASB with matter config"
        Start-Process -FilePath $yasbExe
        Write-Ok "YASB launched!"
    }
} else {
    Write-Warn "YASB 3 was not found on this PC."
    Write-Info "Download YASB 3.0.0 Dev from: https://github.com/amnweb/yasb/releases"
    Write-Info "Once installed, launch YASB and it will automatically load matter."
}

Write-Host ""
Write-Host "  Done! Quick tips:" -ForegroundColor Green
Write-Host "   - Desktop Picker     : hover right screen edge (1s) or press Ctrl+Alt+W" -ForegroundColor Gray
Write-Host "   - Wallpapers manager : press Ctrl+Alt+M" -ForegroundColor Gray
Write-Host "   - Matter settings    : press Ctrl+Alt+S" -ForegroundColor Gray
Write-Host "   - Sleep screen       : Control Center -> Sleep Screen or press Ctrl+Alt+D" -ForegroundColor Gray
Write-Host "   - Pin karaoke lyrics : middle-click Lyrics on the bar or click Pin in popup" -ForegroundColor Gray
Write-Host "   - Weather bar mode   : middle-click Weather to cycle Full / Temp / Icon" -ForegroundColor Gray
Write-Host "   - Clock timer        : right-click Clock for countdown timer" -ForegroundColor Gray
Write-Host ""
