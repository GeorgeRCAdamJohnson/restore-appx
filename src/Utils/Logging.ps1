<#
.SYNOPSIS
    Logging Utility
.DESCRIPTION
    Centralized logging for all Restore-AppX operations.
    Supports console output, file logging, and different severity levels.
#>

$script:RestoreAppXLogDir = "$env:TEMP\Restore-AppX"

$timestamp = Get-Date
$baseLogName = "RA_{0:yyMMdd_HHmmss}" -f $timestamp
$candidate = Join-Path -Path $script:RestoreAppXLogDir -ChildPath "$baseLogName.log"
$suffix = 0

while (Test-Path -LiteralPath $candidate) {
    $suffix++
    $candidate = Join-Path -Path $script:RestoreAppXLogDir -ChildPath ("{0}_{1:D2}.log" -f $baseLogName, $suffix)
}

$script:RestoreAppXLogFile = $candidate
$script:VerboseLogging = $false

# Ensure log directory exists
if (-not (Test-Path $script:RestoreAppXLogDir)) {
    New-Item -Path $script:RestoreAppXLogDir -ItemType Directory -Force | Out-Null
}

<#
.SYNOPSIS
    Writes a log message.
.DESCRIPTION
    Logs messages to both console and file with timestamp and severity level.
.PARAMETER Message
    The message to log
.PARAMETER Level
    Severity level: Info, Success, Warning, Error, Debug
#>
function Write-LogMessage {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true, Position = 0)]
        [string]$Message,
        
        [Parameter(Position = 1)]
        [ValidateSet('Info', 'Success', 'Warning', 'Error', 'Debug')]
        [string]$Level = 'Info'
    )
    
    $timestamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $logEntry = "[$timestamp] [$Level] $Message"
    
    # Write to file
    try {
        Add-Content -Path $script:RestoreAppXLogFile -Value $logEntry -ErrorAction SilentlyContinue
    }
    catch {
        # Silent fail if can't write to log file
    }
    
    # Write to console with color
    switch ($Level) {
        'Info' {
            Write-Host $logEntry -ForegroundColor Cyan
        }
        'Success' {
            Write-Host $logEntry -ForegroundColor Green
        }
        'Warning' {
            Write-Host $logEntry -ForegroundColor Yellow
        }
        'Error' {
            Write-Host $logEntry -ForegroundColor Red
        }
        'Debug' {
            if ($script:VerboseLogging -or $VerbosePreference -eq 'Continue') {
                Write-Host $logEntry -ForegroundColor Gray
            }
        }
    }
}

<#
.SYNOPSIS
    Writes a section header.
.DESCRIPTION
    Creates a visually distinct section header in logs.
.PARAMETER Title
    The section title
#>
function Write-LogSection {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Title
    )
    
    $separator = "=" * 70
    Write-LogMessage $separator -Level Info
    Write-LogMessage "  $Title" -Level Info
    Write-LogMessage $separator -Level Info
}

<#
.SYNOPSIS
    Enables verbose logging.
#>
function Enable-VerboseLogging {
    $script:VerboseLogging = $true
    Write-LogMessage "Verbose logging enabled" -Level Debug
}

<#
.SYNOPSIS
    Gets the current log file path.
#>
function Get-LogFilePath {
    return $script:RestoreAppXLogFile
}

<#
.SYNOPSIS
    Clears old log files.
.PARAMETER DaysToKeep
    Number of days of logs to keep. Default is 7.
#>
function Clear-OldLogs {
    [CmdletBinding()]
    param(
        [Parameter()]
        [int]$DaysToKeep = 7
    )
    
    try {
        $cutoffDate = (Get-Date).AddDays(-$DaysToKeep)
        $patterns = @('Restore-AppX_*.log', 'RA_*.log')
        foreach ($pattern in $patterns) {
            $oldLogs = Get-ChildItem -Path $script:RestoreAppXLogDir -Filter $pattern -ErrorAction SilentlyContinue |
                Where-Object { $_.LastWriteTime -lt $cutoffDate }

            foreach ($log in $oldLogs) {
                Remove-Item -Path $log.FullName -Force -ErrorAction SilentlyContinue
                Write-LogMessage "Removed old log: $($log.Name)" -Level Debug
            }
        }
    }
    catch {
        Write-LogMessage "Failed to clear old logs: $_" -Level Warning
    }
}

<#
.SYNOPSIS
    Exports the current log to a specified location.
.PARAMETER Destination
    Where to copy the log file
#>
function Export-LogFile {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Destination
    )
    
    try {
        Copy-Item -Path $script:RestoreAppXLogFile -Destination $Destination -Force
        Write-LogMessage "Log exported to: $Destination" -Level Success
    }
    catch {
        Write-LogMessage "Failed to export log: $_" -Level Error
        throw
    }
}

# Initialize logging
Write-LogMessage "Restore-AppX logging initialized" -Level Debug
Write-LogMessage "Log file: $script:RestoreAppXLogFile" -Level Debug
