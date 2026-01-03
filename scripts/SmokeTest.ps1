<#
.SYNOPSIS
    Runs the Restore-AppX smoke test without a rebuild.
.DESCRIPTION
    Lightweight validation that core Store/AppX plumbing is present.

    Usage:
      PowerShell.exe -NoProfile -ExecutionPolicy Bypass -File .\SmokeTest.ps1

    Notes:
      - Must be run as Administrator.
      - Writes a log under %TEMP%\Restore-AppX.
#>

#Requires -RunAsAdministrator

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$repoRoot = Resolve-Path (Join-Path $scriptDir '..')
$utilsPath = Join-Path $repoRoot 'src\Utils'

. (Join-Path $utilsPath 'Logging.ps1')
. (Join-Path $utilsPath 'SmokeTest.ps1')

Write-LogMessage "Running standalone smoke test..." -Level Info
$result = Invoke-RestoreAppXSmokeTest -IncludeWingetSourceList

Write-Host "" 
Write-Host "Smoke Test Summary" -ForegroundColor Cyan
$healthyColor = if ($result.Healthy) { 'Green' } else { 'Yellow' }
Write-Host "Healthy: $($result.Healthy)" -ForegroundColor $healthyColor
Write-Host "Log file: $(Get-LogFilePath)" -ForegroundColor Gray

if (-not $result.Healthy) {
    exit 2
}

exit 0
