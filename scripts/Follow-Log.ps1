<#
.SYNOPSIS
    Follow Restore-AppX log output in real time.
.DESCRIPTION
    Tails the latest Restore-AppX log file using a FileStream opened with FileShare.ReadWrite,
    so it can follow the log while Restore-AppX is actively writing.

    This avoids the common Get-Content -Wait "file is being used by another process" error.
#>

[CmdletBinding()]
param(
    [Parameter()]
    [int]$TailLines = 120,

    [Parameter()]
    [int]$PollMilliseconds = 250,

    [Parameter()]
    [string]$LogFile,

    [Parameter()]
    [string]$LogDirectory = "$env:LOCALAPPDATA\Temp\Restore-AppX"
)

$ErrorActionPreference = 'Stop'

$logPath = $null

if ($LogFile) {
    if (-not (Test-Path -LiteralPath $LogFile)) {
        throw "Log file not found: $LogFile"
    }

    $logPath = $LogFile
}
else {
    if (-not (Test-Path -LiteralPath $LogDirectory)) {
        throw "Log directory not found: $LogDirectory"
    }

    $log = Get-ChildItem -LiteralPath $LogDirectory -Filter 'Restore-AppX_*.log' |
        Sort-Object LastWriteTime -Descending |
        Select-Object -First 1

    if (-not $log) {
        throw "No Restore-AppX_*.log found in: $LogDirectory"
    }

    $logPath = $log.FullName
}

Write-Host "Following log: $logPath" -ForegroundColor Cyan

# Read last N lines first (best-effort)
try {
    Get-Content -LiteralPath $logPath -Tail $TailLines -ErrorAction SilentlyContinue
}
catch {
    # Ignore and continue; live follow below is the main feature.
}

$fs = $null
$sr = $null

try {
    $fs = [System.IO.File]::Open($logPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
    $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8, $true)

    # Seek to end so we only print new content after initial tail.
    $fs.Seek(0, [System.IO.SeekOrigin]::End) | Out-Null

    while ($true) {
        while (-not $sr.EndOfStream) {
            $line = $sr.ReadLine()
            if ($null -ne $line) {
                Write-Host $line
            }
        }

        Start-Sleep -Milliseconds $PollMilliseconds
    }
}
finally {
    if ($sr) { $sr.Dispose() }
    if ($fs) { $fs.Dispose() }
}
