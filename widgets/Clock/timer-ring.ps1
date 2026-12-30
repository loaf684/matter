# Timer alarm sound: loops a Windows alarm wav until dismissed.
# Played through an explicit wav file (not a system event sound), so it sounds
# even with a silent/no sound scheme. -Stop kills the ringing copy via the PID
# file it writes on start; without a stop the loop ends by itself after 12 plays.
param(
    [switch]$Stop
)

$pidPath = Join-Path $env:TEMP "yasb-timer-ring.pid"

if ($Stop) {
    # The ringing copy writes the PID file first thing, but give it a moment
    # in case -Stop lands while PowerShell is still starting up
    for ($i = 0; $i -lt 25 -and -not (Test-Path $pidPath); $i++) {
        Start-Sleep -Milliseconds 100
    }
    if (Test-Path $pidPath) {
        $targetRaw = (Get-Content $pidPath -ErrorAction SilentlyContinue | Select-Object -First 1)
        $targetPid = 0
        if ($targetRaw -and [int]::TryParse($targetRaw.Trim(), [ref]$targetPid) -and $targetPid -gt 0) {
            $proc = Get-Process -Id $targetPid -ErrorAction SilentlyContinue
            if ($proc -and $proc.Name -eq 'powershell') {
                $cmdLine = (Get-CimInstance Win32_Process -Filter "ProcessId=$targetPid" -ErrorAction SilentlyContinue).CommandLine
                if (-not $cmdLine -or $cmdLine -like '*timer-ring.ps1*') {
                    Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
                }
            }
        }
        Remove-Item $pidPath -Force -ErrorAction SilentlyContinue
    }
    return
}

# One ringer at a time: if a live timer-ring copy already holds the PID file, leave it be
if (Test-Path $pidPath) {
    $existingRaw = (Get-Content $pidPath -ErrorAction SilentlyContinue | Select-Object -First 1)
    $existingPid = 0
    if ($existingRaw -and [int]::TryParse($existingRaw.Trim(), [ref]$existingPid) -and $existingPid -gt 0) {
        $existingProc = Get-Process -Id $existingPid -ErrorAction SilentlyContinue
        if ($existingProc -and $existingProc.Name -eq 'powershell') {
            $existingCmd = (Get-CimInstance Win32_Process -Filter "ProcessId=$existingPid" -ErrorAction SilentlyContinue).CommandLine
            if (-not $existingCmd -or $existingCmd -like '*timer-ring.ps1*') {
                return
            }
        }
    }
}

$PID | Set-Content $pidPath
$player = $null
try {
    $wav = Join-Path $env:WINDIR "Media\Alarm02.wav"
    if (-not (Test-Path -LiteralPath $wav)) { return }
    $player = New-Object System.Media.SoundPlayer
    $player.SoundLocation = $wav
    $player.Load()
    for ($i = 0; $i -lt 12; $i++) {
        $player.PlaySync()
        Start-Sleep -Milliseconds 500
    }
} finally {
    if ($player) { $player.Dispose() }
    Remove-Item $pidPath -Force -ErrorAction SilentlyContinue
}
