# Night Light state lives in two CloudStore blobs (protobuf-style records):
#   bluelightreductionstate (Current): ON is the field "10 00" inserted after the
#     inner header 43 42 01 00, and the inner length byte grows by 2.
#   bluelightreduction.settings (Current): intensity is a varint after "cf 28":
#     raw = 13000 - intensity * 106, intensity 0..100.
# Both blobs carry timestamps (unix-seconds varint, then FILETIME varint) which
# are refreshed on write when the new encoding keeps the same byte length.
param(
    [switch]$Query,
    [int]$Enabled = -1,
    [int]$Intensity = -1
)

$statePath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\CloudStore\Store\DefaultAccount\Current\default$windows.data.bluelightreduction.bluelightreductionstate\windows.data.bluelightreduction.bluelightreductionstate'
$settingsPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\CloudStore\Store\DefaultAccount\Current\default$windows.data.bluelightreduction.settings\windows.data.bluelightreduction.settings'
$cloudStatePath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\CloudStore\Store\DefaultAccount\Cloud\default$windows.data.bluelightreduction.bluelightreductionstate\windows.data.bluelightreduction.bluelightreductionstate'
$cloudSettingsPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\CloudStore\Store\DefaultAccount\Cloud\default$windows.data.bluelightreduction.settings\windows.data.bluelightreduction.settings'
$backupDir = Join-Path $env:LOCALAPPDATA 'YASB\data\ControlPanel'
$backupFile = Join-Path $backupDir 'nightlight-backup.reg'

function Get-Blob([string]$Path) {
    $item = Get-Item $Path -ErrorAction Stop
    return $item.GetValue('Data')
}

function Backup-Once {
    if (Test-Path $backupFile) { return }
    if (-not (Test-Path $backupDir)) { New-Item -ItemType Directory -Force -Path $backupDir | Out-Null }
    $stateReg = $statePath -replace '^HKCU:\\', 'HKCU\'
    $settingsReg = $settingsPath -replace '^HKCU:\\', 'HKCU\'
    & reg.exe export $stateReg $backupFile /y | Out-Null
    # Append the settings key to the same .reg file
    $tmp = [System.IO.Path]::GetTempFileName()
    & reg.exe export $settingsReg $tmp /y | Out-Null
    $lines = Get-Content $tmp | Select-Object -Skip 2
    Add-Content -LiteralPath $backupFile -Value $lines -Encoding Unicode
    Remove-Item $tmp
}

function Read-Varint([byte[]]$Bytes, [int]$Index) {
    $value = [uint64]0
    $shift = 0
    while ($Index -lt $Bytes.Length -and $shift -lt 64) {
        $b = $Bytes[$Index]
        $Index++
        $value = $value -bor ([uint64]($b -band 0x7f) -shl $shift)
        if (-not ($b -band 0x80)) { break }
        $shift += 7
    }
    return @($value, $Index)
}

function Write-Varint([uint64]$Value) {
    $bytes = [System.Collections.Generic.List[byte]]::new()
    do {
        $b = [byte]($Value -band 0x7f)
        $Value = $Value -shr 7
        if ($Value -gt 0) { $b = $b -bor 0x80 }
        $bytes.Add($b)
    } while ($Value -gt 0)
    return $bytes.ToArray()
}

function Find-Bytes([byte[]]$Bytes, [byte[]]$Pattern, [int]$Start = 0) {
    for ($i = $Start; $i -le $Bytes.Length - $Pattern.Length; $i++) {
        $match = $true
        for ($j = 0; $j -lt $Pattern.Length; $j++) {
            if ($Bytes[$i + $j] -ne $Pattern[$j]) { $match = $false; break }
        }
        if ($match) { return $i }
    }
    return -1
}

function Get-State {
    $state = Get-Blob $statePath
    $settings = Get-Blob $settingsPath
    $header = Find-Bytes $state ([byte[]](0x43, 0x42, 0x01, 0x00))
    # The header we want is the inner one, after the outer record start
    if ($header -ge 0) {
        $header = Find-Bytes $state ([byte[]](0x43, 0x42, 0x01, 0x00)) ($header + 1)
    }
    $enabled = $false
    if ($header -ge 0 -and ($header + 5) -lt $state.Length -and $state[$header + 4] -eq 0x10 -and $state[$header + 5] -eq 0x00) {
        $enabled = $true
    }
    $intensity = -1
    $at = Find-Bytes $settings ([byte[]](0xcf, 0x28))
    if ($at -ge 0) {
        $raw = Read-Varint $settings ($at + 2)
        $intensity = [int][math]::Round((13000 - [double]$raw[0]) / 106)
        $intensity = [math]::Max(0, [math]::Min(100, $intensity))
    }
    return @{ Enabled = $enabled; Intensity = $intensity }
}

function Refresh-StubTs([string]$Path) {
    # The Cloud-branch copies are 13-byte headers holding only a timestamp varint.
    # Refreshing it keeps the broker from reconciling our write away as stale.
    try {
        $stub = Get-Blob $Path
        if ($stub.Length -ne 13) { return }
        $unix = [uint64]([DateTimeOffset]::UtcNow.ToUnixTimeSeconds())
        $new = Write-Varint $unix
        $old = Read-Varint $stub 7
        if ($new.Length -eq ($old[1] - 7)) {
            [Array]::Copy($new, 0, $stub, 7, $new.Length)
            Set-ItemProperty $Path -Name 'Data' -Value $stub -Type Binary
        }
    } catch {}
}

function Refresh-Timestamps([byte[]]$Bytes) {
    # Unix-seconds varint right after the first 2a 06 field tag, and the FILETIME
    # varint later in the state blob. Only replaced when the length is unchanged.
    $unix = [uint64]([DateTimeOffset]::UtcNow.ToUnixTimeSeconds())
    $filetime = [uint64]([DateTimeOffset]::UtcNow.ToFileTime())
    $tagAt = Find-Bytes $Bytes ([byte[]](0x2a, 0x06))
    if ($tagAt -ge 0) {
        $start = $tagAt + 2
        $old = Read-Varint $Bytes $start
        $new = Write-Varint $unix
        if ($new.Length -eq ($old[1] - $start)) {
            [Array]::Copy($new, 0, $Bytes, $start, $new.Length)
        }
        # FILETIME varint: the long varint after the "c6 14" field in the state blob,
        # recognised by its 9-byte width. Search for a plausible start: after the unix stamp.
        for ($i = $start + 4; $i -lt ($Bytes.Length - 1); $i++) {
            if ($Bytes[$i] -eq 0xc6 -and $Bytes[$i + 1] -eq 0x14) {
                $oldFt = Read-Varint $Bytes ($i + 2)
                $newFt = Write-Varint $filetime
                if ($newFt.Length -eq ($oldFt[1] - ($i + 2))) {
                    [Array]::Copy($newFt, 0, $Bytes, $i + 2, $newFt.Length)
                }
                break
            }
        }
    }
    return $Bytes
}

if ($Query -or ($Enabled -lt 0 -and $Intensity -lt 0)) {
    $s = Get-State
    @{ enabled = $s.Enabled; intensity = $s.Intensity } | ConvertTo-Json -Compress
    exit 0
}

Backup-Once

if ($Intensity -ge 0) {
    $Intensity = [math]::Max(0, [math]::Min(100, $Intensity))
    $settings = Get-Blob $settingsPath
    $at = Find-Bytes $settings ([byte[]](0xcf, 0x28))
    if ($at -ge 0) {
        $raw = [uint64](13000 - $Intensity * 106)
        $encoded = Write-Varint $raw
        $old = Read-Varint $settings ($at + 2)
        $oldLen = $old[1] - ($at + 2)
        if ($encoded.Length -eq $oldLen) {
            [Array]::Copy($encoded, 0, $settings, $at + 2, $encoded.Length)
            $settings = Refresh-Timestamps $settings
            Set-ItemProperty $settingsPath -Name 'Data' -Value $settings -Type Binary
            Refresh-StubTs $cloudSettingsPath
        }
    }
}

if ($Enabled -ge 0) {
    $state = Get-Blob $statePath
    # Inner header is the second 43 42 01 00
    $first = Find-Bytes $state ([byte[]](0x43, 0x42, 0x01, 0x00))
    $header = if ($first -ge 0) { Find-Bytes $state ([byte[]](0x43, 0x42, 0x01, 0x00)) ($first + 1) } else { -1 }
    if ($header -ge 1 -and ($header + 5) -lt $state.Length) {
        $isOn = $state[$header + 4] -eq 0x10 -and $state[$header + 5] -eq 0x00
        $wantOn = $Enabled -eq 1
        if ($wantOn -and -not $isOn) {
            $list = [System.Collections.Generic.List[byte]]::new()
            $list.AddRange([byte[]]($state[0..($header + 3)]))
            $list.Add(0x10)
            $list.Add(0x00)
            if ($header + 4 -lt $state.Length) { $list.AddRange([byte[]]($state[($header + 4)..($state.Length - 1)])) }
            $state = $list.ToArray()
            $state[$header - 1] = $state[$header - 1] + 2
        } elseif (-not $wantOn -and $isOn) {
            $list = [System.Collections.Generic.List[byte]]::new()
            $list.AddRange([byte[]]($state[0..($header + 3)]))
            if ($header + 6 -lt $state.Length) { $list.AddRange([byte[]]($state[($header + 6)..($state.Length - 1)])) }
            $state = $list.ToArray()
            $state[$header - 1] = $state[$header - 1] - 2
        }
        $state = Refresh-Timestamps $state
        Set-ItemProperty $statePath -Name 'Data' -Value $state -Type Binary
        Refresh-StubTs $cloudStatePath
    }
}

$s = Get-State
@{ enabled = $s.Enabled; intensity = $s.Intensity } | ConvertTo-Json -Compress
