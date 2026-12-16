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
        $target = Get-Content $pidPath -ErrorAction SilentlyContinue
        $proc = if ($target) { Get-Process -Id ([int]$target) -ErrorAction SilentlyContinue }
        if ($proc -and $proc.Name -eq 'powershell') {
            Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
        }
        Remove-Item $pidPath -Force -ErrorAction SilentlyContinue
    }
    return
}

# One ringer at a time: if a live copy already holds the PID file, leave it be
if (Test-Path $pidPath) {
    $existing = Get-Content $pidPath -ErrorAction SilentlyContinue
    if ($existing -and (Get-Process -Id ([int]$existing) -ErrorAction SilentlyContinue)) {
        return
    }
}

$PID | Set-Content $pidPath
try {
    Add-Type -AssemblyName System.Windows.Forms
    $player = New-Object System.Media.SoundPlayer
    $player.SoundLocation = Join-Path $env:WINDIR "Media\Alarm02.wav"
    $player.Load()
    for ($i = 0; $i -lt 12; $i++) {
        $player.PlaySync()
        Start-Sleep -Milliseconds 500
    }
} finally {
    Remove-Item $pidPath -Force -ErrorAction SilentlyContinue
}
