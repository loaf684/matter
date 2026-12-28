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

# Best-effort prune leftover rotated old binaries from prior in-place upgrades
Get-ChildItem -LiteralPath $outDir -Filter "media-bridge.old.*.exe" -ErrorAction SilentlyContinue | ForEach-Object {
    Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue
}
$legacyOld = Join-Path $outDir "media-bridge.old.exe"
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

$buildErr = ""
$buildOk = (-not $needsBuild)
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
        $outBuf = New-Object System.Text.StringBuilder
        $errBuf = New-Object System.Text.StringBuilder
        try {
            $p = New-Object System.Diagnostics.Process
            $p.StartInfo = $psi
            $outEvent = Register-ObjectEvent -InputObject $p -EventName OutputDataReceived -Action {
                if ($null -ne $EventArgs.Data) { [void]$Event.MessageData.AppendLine($EventArgs.Data) }
            } -MessageData $outBuf
            $errEvent = Register-ObjectEvent -InputObject $p -EventName ErrorDataReceived -Action {
                if ($null -ne $EventArgs.Data) { [void]$Event.MessageData.AppendLine($EventArgs.Data) }
            } -MessageData $errBuf
            if ($p.Start()) {
                $p.BeginOutputReadLine()
                $p.BeginErrorReadLine()
                $exited = $p.WaitForExit(20000)
                if ($exited) { $p.WaitForExit() }
                if (-not $exited) {
                    try { $p.Kill() } catch {}
                    $buildErr = "csc.exe timed out"
                } elseif ($p.ExitCode -eq 0 -and (Test-Path -LiteralPath $tmpExe)) {
                    $replaced = $false
                    try {
                        Move-Item -LiteralPath $tmpExe -Destination $exePath -Force -ErrorAction Stop
                        $replaced = $true
                    } catch {
                        $oldName = "media-bridge.old.$PID.exe"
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
                    $buildErr = ($outBuf.ToString() + " " + $errBuf.ToString()).Trim()
                    if (-not $buildErr) { $buildErr = "csc.exe exited with code $($p.ExitCode)" }
                }
            } else {
                $buildErr = "Failed to start csc.exe"
            }
        } catch {
            $buildErr = $_.Exception.Message
        } finally {
            if ($outEvent) { Unregister-Event -SourceIdentifier $outEvent.Name -ErrorAction SilentlyContinue; Remove-Job -Id $outEvent.Id -Force -ErrorAction SilentlyContinue }
            if ($errEvent) { Unregister-Event -SourceIdentifier $errEvent.Name -ErrorAction SilentlyContinue; Remove-Job -Id $errEvent.Id -Force -ErrorAction SilentlyContinue }
            if ($p) { $p.Dispose() }
            if (Test-Path -LiteralPath $tmpExe) {
                Remove-Item -LiteralPath $tmpExe -Force -ErrorAction SilentlyContinue
            }
        }
    } else {
        $buildErr = "csc.exe not found"
    }
}

if ($buildOk -and (Test-Path -LiteralPath $exePath)) {
    $escaped = $exePath.Replace('\', '\\').Replace('"', '\"')
    Write-Output "{`"ok`":true,`"bridgePath`":`"$escaped`"}"
} else {
    $errEsc = ($buildErr -replace '\\', '\\' -replace '"', '\"' -replace '[\r\n]+', ' ')
    Write-Output "{`"ok`":false,`"error`":`"$errEsc`"}"
}
