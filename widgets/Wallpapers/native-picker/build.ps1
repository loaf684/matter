# Compiles widgets/Wallpapers/native-picker/*.cpp on demand to %LOCALAPPDATA%\YASB\data\Wallpapers\matter-picker.exe
# and outputs {"ok":true,"exePath":"...","rebuilt":true/false} as single-line UTF-8 JSON.
param(
    [switch]$Force
)

$ErrorActionPreference = "SilentlyContinue"
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)

$srcDir = $PSScriptRoot
$outDir = Join-Path $env:LOCALAPPDATA "YASB\data\Wallpapers"
if (-not (Test-Path -LiteralPath $outDir)) {
    New-Item -ItemType Directory -Force -Path $outDir | Out-Null
}
$exePath = Join-Path $outDir "matter-picker.exe"
$hashFile = "$exePath.sha256"

# Best-effort prune leftover rotated old binaries from prior in-place upgrades
Get-ChildItem -LiteralPath $outDir -Filter "matter-picker.old.*.exe" -ErrorAction SilentlyContinue | ForEach-Object {
    Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue
}

$srcFiles = @(
    "json_mini.h",
    "model.h",
    "gpu_renderer.h",
    "gpu_renderer.cpp",
    "video_player.h",
    "video_player.cpp",
    "image_cache.h",
    "image_cache.cpp",
    "layouts.h",
    "layouts.cpp",
    "hud_overlay.h",
    "hud_overlay.cpp",
    "ipc_server.h",
    "ipc_server.cpp",
    "we_recorder.h",
    "we_recorder.cpp",
    "we_fast_control.h",
    "we_fast_control.cpp",
    "main.cpp"
)

foreach ($f in $srcFiles) {
    $fp = Join-Path $srcDir $f
    if (-not (Test-Path -LiteralPath $fp)) {
        Write-Output (@{ ok = $false; error = "Missing source file: $f" } | ConvertTo-Json -Compress)
        exit 0
    }
}

# Compute deterministic SHA-256 over all source & header files
$srcHash = ""
try {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $ms = New-Object System.IO.MemoryStream
        foreach ($f in $srcFiles) {
            $nameBytes = [System.Text.Encoding]::UTF8.GetBytes($f + "`n")
            $ms.Write($nameBytes, 0, $nameBytes.Length)
            $bytes = [System.IO.File]::ReadAllBytes((Join-Path $srcDir $f))
            $ms.Write($bytes, 0, $bytes.Length)
        }
        $srcHash = [System.BitConverter]::ToString($sha.ComputeHash($ms.ToArray())).Replace("-", "").ToLowerInvariant()
        $ms.Dispose()
    } finally {
        $sha.Dispose()
    }
} catch {}

$needsBuild = $Force.IsPresent
if (-not $needsBuild -and (Test-Path -LiteralPath $exePath)) {
    try {
        $exeLen = (Get-Item -LiteralPath $exePath).Length
        $savedHash = ""
        if (Test-Path -LiteralPath $hashFile) {
            $savedHash = ([System.IO.File]::ReadAllText($hashFile)).Trim().ToLowerInvariant()
        }
        if ($exeLen -gt 65536 -and $srcHash -ne "" -and $savedHash -eq $srcHash) {
            Write-Output (@{ ok = $true; exePath = $exePath; rebuilt = $false } | ConvertTo-Json -Compress)
            exit 0
        }
    } catch {}
}

function Find-VcVars64 {
    $vswhere = Join-Path ${env:ProgramFiles(x86)} "Microsoft Visual Studio\Installer\vswhere.exe"
    if (Test-Path -LiteralPath $vswhere) {
        try {
            $inst = (& $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath 2>$null | Select-Object -First 1)
            if ($inst) {
                $cand = Join-Path $inst.Trim() "VC\Auxiliary\Build\vcvars64.bat"
                if (Test-Path -LiteralPath $cand) { return $cand }
            }
        } catch {}
    }
    $fallbacks = @(
        "C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvars64.bat",
        "C:\Program Files\Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvars64.bat",
        "C:\Program Files\Microsoft Visual Studio\2022\Community\VC\Auxiliary\Build\vcvars64.bat",
        "C:\Program Files\Microsoft Visual Studio\2022\Professional\VC\Auxiliary\Build\vcvars64.bat",
        "C:\Program Files\Microsoft Visual Studio\2022\Enterprise\VC\Auxiliary\Build\vcvars64.bat",
        "C:\Program Files\Microsoft Visual Studio\2026\Community\VC\Auxiliary\Build\vcvars64.bat",
        "C:\Program Files\Microsoft Visual Studio\2026\BuildTools\VC\Auxiliary\Build\vcvars64.bat"
    )
    foreach ($c in $fallbacks) {
        if (Test-Path -LiteralPath $c) { return $c }
    }
    return $null
}

$vcvars = Find-VcVars64
if (-not $vcvars) {
    # If a valid prebuilt binary already exists, allow using it rather than failing hard
    if ((Test-Path -LiteralPath $exePath) -and ((Get-Item -LiteralPath $exePath).Length -gt 65536)) {
        Write-Output (@{ ok = $true; exePath = $exePath; rebuilt = $false; warning = "MSVC not found; using existing binary" } | ConvertTo-Json -Compress)
        exit 0
    }
    Write-Output (@{ ok = $false; error = "Visual Studio C++ Build Tools (vcvars64.bat) not found" } | ConvertTo-Json -Compress)
    exit 0
}

$objDir = Join-Path $outDir "native_picker_obj"
if (-not (Test-Path -LiteralPath $objDir)) {
    New-Item -ItemType Directory -Force -Path $objDir | Out-Null
}
$tmpExe = Join-Path $outDir "matter-picker.$PID.tmp.exe"
Remove-Item -LiteralPath $tmpExe -Force -ErrorAction SilentlyContinue

$cppFiles = @(
    "gpu_renderer.cpp",
    "video_player.cpp",
    "image_cache.cpp",
    "layouts.cpp",
    "hud_overlay.cpp",
    "ipc_server.cpp",
    "we_recorder.cpp",
    "we_fast_control.cpp",
    "main.cpp"
) | ForEach-Object { "`"$(Join-Path $srcDir $_)`"" }

$libs = @(
    "user32.lib",
    "gdi32.lib",
    "advapi32.lib",
    "shell32.lib",
    "ole32.lib",
    "oleaut32.lib",
    "dwmapi.lib",
    "d3d11.lib",
    "dxgi.lib",
    "dcomp.lib",
    "d2d1.lib",
    "dwrite.lib",
    "d3dcompiler.lib",
    "windowscodecs.lib",
    "mfplat.lib",
    "mfreadwrite.lib",
    "mfuuid.lib",
    "mf.lib",
    "winhttp.lib",
    "ws2_32.lib",
    "bcrypt.lib",
    "runtimeobject.lib",
    "propsys.lib"
)

$batPath = Join-Path $objDir "build_$PID.cmd"
$clCmd = "cl.exe /nologo /std:c++20 /O2 /EHsc /W4 /MP /MT /DUNICODE /D_UNICODE /DNOMINMAX /DWIN32_LEAN_AND_MEAN /I`"$srcDir`" /Fo`"$objDir\\`" /Fe`"$tmpExe`" " + ($cppFiles -join " ") + " /link /SUBSYSTEM:CONSOLE /OPT:REF /OPT:ICF " + ($libs -join " ")

$batLines = @(
    "@echo off",
    "call `"$vcvars`" >nul 2>&1",
    "if errorlevel 1 exit /b 99",
    $clCmd
)
[System.IO.File]::WriteAllText($batPath, ($batLines -join "`r`n") + "`r`n", [System.Text.Encoding]::ASCII)

$buildOk = $false
$buildErr = ""
try {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = "cmd.exe"
    $psi.Arguments = "/c `"$batPath`""
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true

    $p = New-Object System.Diagnostics.Process
    $p.StartInfo = $psi
    $outBuf = New-Object System.Text.StringBuilder
    $errBuf = New-Object System.Text.StringBuilder
    $outEv = Register-ObjectEvent -InputObject $p -EventName OutputDataReceived -Action {
        if ($null -ne $EventArgs.Data) { [void]$Event.MessageData.AppendLine($EventArgs.Data) }
    } -MessageData $outBuf
    $errEv = Register-ObjectEvent -InputObject $p -EventName ErrorDataReceived -Action {
        if ($null -ne $EventArgs.Data) { [void]$Event.MessageData.AppendLine($EventArgs.Data) }
    } -MessageData $errBuf

    try {
        if ($p.Start()) {
            $p.BeginOutputReadLine()
            $p.BeginErrorReadLine()
            $exited = $p.WaitForExit(120000)
            if ($exited) { $p.WaitForExit() }
            if (-not $exited) {
                try { $p.Kill() } catch {}
                $buildErr = "cl.exe timed out after 120s"
            } elseif ($p.ExitCode -eq 0 -and (Test-Path -LiteralPath $tmpExe)) {
                $replaced = $false
                try {
                    Move-Item -LiteralPath $tmpExe -Destination $exePath -Force -ErrorAction Stop
                    $replaced = $true
                } catch {
                    $oldName = "matter-picker.old.$PID.exe"
                    $oldExe = Join-Path $outDir $oldName
                    Remove-Item -LiteralPath $oldExe -Force -ErrorAction SilentlyContinue
                    try {
                        Rename-Item -LiteralPath $exePath -NewName $oldName -Force -ErrorAction Stop
                        Move-Item -LiteralPath $tmpExe -Destination $exePath -Force -ErrorAction Stop
                        $replaced = $true
                    } catch {
                        $buildErr = $_.Exception.Message
                    }
                }
                if ($replaced) {
                    $buildOk = $true
                    if ($srcHash -ne "") {
                        try { [System.IO.File]::WriteAllText($hashFile, $srcHash, [System.Text.UTF8Encoding]::new($false)) } catch {}
                    }
                }
            } else {
                $combined = ($outBuf.ToString() + "`n" + $errBuf.ToString()).Trim()
                $buildErr = if ($combined) { $combined } else { "cl.exe exited with code $($p.ExitCode)" }
            }
        } else {
            $buildErr = "Failed to start cmd.exe for build"
        }
    } finally {
        if ($outEv) { Unregister-Event -SourceIdentifier $outEv.Name -ErrorAction SilentlyContinue; Remove-Job -Id $outEv.Id -Force -ErrorAction SilentlyContinue }
        if ($errEv) { Unregister-Event -SourceIdentifier $errEv.Name -ErrorAction SilentlyContinue; Remove-Job -Id $errEv.Id -Force -ErrorAction SilentlyContinue }
        $p.Dispose()
    }
} finally {
    Remove-Item -LiteralPath $batPath -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $tmpExe -Force -ErrorAction SilentlyContinue
}

if ($buildOk) {
    Write-Output (@{ ok = $true; exePath = $exePath; rebuilt = $true } | ConvertTo-Json -Compress)
} else {
    Write-Output (@{ ok = $false; error = $buildErr } | ConvertTo-Json -Compress)
}
