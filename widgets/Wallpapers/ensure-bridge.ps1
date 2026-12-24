# Compiles widgets/Wallpapers/media-bridge.cs on demand to %LOCALAPPDATA%\YASB\data\MediaBrowser\media-bridge.exe
# and outputs {"ok":true,"bridgePath":"..."} as UTF-8 JSON.
$ErrorActionPreference = "SilentlyContinue"
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)

$srcPath = Join-Path $PSScriptRoot "media-bridge.cs"
if (-not (Test-Path -LiteralPath $srcPath)) {
    Write-Output '{"ok":false,"error":"media-bridge.cs not found"}'
    exit 0
}

$outDir = Join-Path $env:LOCALAPPDATA "YASB\data\MediaBrowser"
if (-not (Test-Path -LiteralPath $outDir)) {
    New-Item -ItemType Directory -Force -Path $outDir | Out-Null
}
$exePath = Join-Path $outDir "media-bridge.exe"

$needsBuild = $true
if (Test-Path -LiteralPath $exePath) {
    try {
        $srcTime = (Get-Item -LiteralPath $srcPath).LastWriteTimeUtc
        $exeTime = (Get-Item -LiteralPath $exePath).LastWriteTimeUtc
        if ($exeTime -ge $srcTime -and (Get-Item -LiteralPath $exePath).Length -gt 8192) {
            $needsBuild = $false
        }
    } catch {}
}

$buildErr = ""
if ($needsBuild) {
    $cscCandidates = @(
        "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe",
        "C:\Windows\Microsoft.NET\Framework\v4.0.30319\csc.exe"
    )
    $csc = $cscCandidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if ($csc) {
        $fwDir = Split-Path -Parent $csc
        $extDll = Join-Path $fwDir "System.Web.Extensions.dll"
        $wfDll = Join-Path $fwDir "System.Windows.Forms.dll"
        $drDll = Join-Path $fwDir "System.Drawing.dll"
        $tmpExe = Join-Path $outDir "media-bridge.$PID.tmp.exe"
        $argsList = "/nologo /platform:x64 /optimize+ `"/r:$extDll`" `"/r:$wfDll`" `"/r:$drDll`" `"/out:$tmpExe`" `"$srcPath`""
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $csc
        $psi.Arguments = $argsList
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $p = $null
        try {
            $p = [System.Diagnostics.Process]::Start($psi)
            if ($p) {
                $stdout = $p.StandardOutput.ReadToEnd()
                $stderr = $p.StandardError.ReadToEnd()
                if ($p.WaitForExit(20000) -and $p.ExitCode -eq 0 -and (Test-Path -LiteralPath $tmpExe)) {
                    try {
                        Move-Item -LiteralPath $tmpExe -Destination $exePath -Force -ErrorAction Stop
                    } catch {
                        $oldExe = Join-Path $outDir "media-bridge.old.exe"
                        Remove-Item -LiteralPath $oldExe -Force -ErrorAction SilentlyContinue
                        Rename-Item -LiteralPath $exePath -NewName "media-bridge.old.exe" -Force -ErrorAction SilentlyContinue
                        Move-Item -LiteralPath $tmpExe -Destination $exePath -Force -ErrorAction SilentlyContinue
                    }
                } else {
                    $buildErr = ($stdout + " " + $stderr).Trim()
                    if (Test-Path -LiteralPath $tmpExe) {
                        Remove-Item -LiteralPath $tmpExe -Force -ErrorAction SilentlyContinue
                    }
                }
            }
        } catch {
            $buildErr = $_.Exception.Message
        } finally {
            if ($p) { $p.Dispose() }
        }
    } else {
        $buildErr = "csc.exe not found"
    }
}

if (Test-Path -LiteralPath $exePath) {
    $escaped = $exePath.Replace('\', '\\').Replace('"', '\"')
    Write-Output "{`"ok`":true,`"bridgePath`":`"$escaped`"}"
} else {
    $errEsc = ($buildErr -replace '\\', '\\' -replace '"', '\"' -replace '[\r\n]+', ' ')
    Write-Output "{`"ok`":false,`"error`":`"$errEsc`"}"
}
