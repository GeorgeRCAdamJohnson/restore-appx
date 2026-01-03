<#
.SYNOPSIS
    Restore-AppX - Comprehensive AppX Package Recovery Tool
.DESCRIPTION
    The tool Microsoft should have built. Diagnoses and repairs Windows AppX corruption
    including database issues, WindowsApps folder problems, and system app failures.
.NOTES
    Version: 1.0
    Author: Restore-AppX Contributors
    Requires: Administrator privileges, PowerShell 5.1+
#>

#Requires -RunAsAdministrator

[CmdletBinding(DefaultParameterSetName = 'Diagnose')]
param(
    # Operation modes
    [Parameter(ParameterSetName = 'Diagnose')]
    [switch]$Diagnose,
    
    [Parameter(ParameterSetName = 'Purge')]
    [switch]$Purge,
    
    [Parameter(ParameterSetName = 'Rebuild')]
    [switch]$Rebuild,
    
    [Parameter(ParameterSetName = 'FullReset')]
    [switch]$FullReset,
    
    [Parameter(ParameterSetName = 'Offline')]
    [switch]$OfflineMode,

    [Parameter(ParameterSetName = 'Prep')]
    [switch]$Prep,
    
    # Component-specific options
    [Parameter()]
    [switch]$DatabaseOnly,
    
    [Parameter()]
    [switch]$SkipUserPackages,
    
    [Parameter()]
    [switch]$CriticalAppsOnly,
    
    # Backup and safety
    [Parameter()]
    [string]$BackupPath,
    
    [Parameter()]
    [switch]$SkipBackup,
    
    # Offline mode options
    [Parameter(ParameterSetName = 'Offline')]
    [string]$SystemDrive = $env:SystemDrive,
    
    [Parameter(ParameterSetName = 'Offline')]
    [string]$VolumeID,
    
    # General options
    [Parameter()]
    [switch]$Force,

    # Optional post-run validation
    [Parameter()]
    [switch]$SmokeTest
)

# Import utilities (dot-source)
$ModulePath = Join-Path $PSScriptRoot "Modules"
$UtilsPath = Join-Path $PSScriptRoot "Utils"

. (Join-Path $UtilsPath "Logging.ps1")
. (Join-Path $UtilsPath "ServiceControl.ps1")
. (Join-Path $UtilsPath "Permissions.ps1")
. (Join-Path $UtilsPath "SmokeTest.ps1")

# Import modules
Import-Module (Join-Path $ModulePath "AppXDatabase.psm1") -Force -DisableNameChecking
Import-Module (Join-Path $ModulePath "WindowsApps.psm1") -Force -DisableNameChecking
Import-Module (Join-Path $ModulePath "UserPackages.psm1") -Force -DisableNameChecking
Import-Module (Join-Path $ModulePath "SystemApps.psm1") -Force -DisableNameChecking
Import-Module (Join-Path $ModulePath "Diagnostics.psm1") -Force -DisableNameChecking

# Script-level variables
$script:ServiceStateBackup = $null
$script:OperationStartTime = Get-Date

# ============================================================================
# HELPER FUNCTIONS
# ============================================================================

function Show-Banner {
    Write-Host ""
    Write-Host "=====================================================================" -ForegroundColor Cyan
    Write-Host "                         RESTORE-APPX                                " -ForegroundColor Cyan
    Write-Host "           Comprehensive AppX Package Recovery Tool                 " -ForegroundColor Cyan
    Write-Host "                The tool Microsoft should have built                 " -ForegroundColor Cyan
    Write-Host "=====================================================================" -ForegroundColor Cyan
    Write-Host ""
}

function Show-Summary {
    param([PSCustomObject]$Report)
    
    Write-LogSection "OPERATION SUMMARY"
    
    $duration = (Get-Date) - $script:OperationStartTime
    Write-LogMessage "Duration: $($duration.ToString('mm\:ss'))" -Level Info
    Write-LogMessage "Log file: $(Get-LogFilePath)" -Level Info
    
    if ($Report) {
        Write-Host ""
        $Report | Format-List | Out-String | Write-Host
    }
}

function Confirm-Operation {
    param(
        [string]$Message,
        [switch]$Critical
    )
    
    if ($Force) {
        return $true
    }
    
    $color = if ($Critical) { 'Red' } else { 'Yellow' }
    Write-Host ""
    Write-Host $Message -ForegroundColor $color
    Write-Host "Do you want to continue? (Y/N): " -NoNewline -ForegroundColor $color
    
    $response = Read-Host
    return ($response -eq 'Y' -or $response -eq 'y')
}

function Test-IsSafeMode {
    [CmdletBinding()]
    param()

    if ($env:SAFEBOOT_OPTION) {
        return $true
    }

    try {
        $opt = Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\SafeBoot\Option' -Name OptionValue -ErrorAction Stop
        if ($null -ne $opt.OptionValue -and [int]$opt.OptionValue -ne 0) {
            return $true
        }
    }
    catch {
        # Normal boot typically won't have this value or it will be 0.
    }

    return $false
}

# ============================================================================
# OPERATION FUNCTIONS
# ============================================================================

function Invoke-DiagnosticMode {
    Write-LogSection "RUNNING DIAGNOSTICS"
    
    $report = Invoke-FullDiagnostics

    if ($report -and $report.OverallHealth -and $report.OverallHealth -ne 'Healthy') {
        $script:HadFailures = $true
    }
    
    Write-Host ""
    Write-Host "=========================================================================" -ForegroundColor Cyan
    Write-Host "                        DIAGNOSTIC REPORT                                " -ForegroundColor Cyan
    Write-Host "=========================================================================" -ForegroundColor Cyan
    Write-Host ""
    
    Write-Host "Overall Health: " -NoNewline
    switch ($report.OverallHealth) {
        'Healthy' { Write-Host $report.OverallHealth -ForegroundColor Green }
        'Degraded' { Write-Host $report.OverallHealth -ForegroundColor Yellow }
        'Critical' { Write-Host $report.OverallHealth -ForegroundColor Red }
    }
    
    Write-Host ""
    Write-Host "Corruption Test:" -ForegroundColor Cyan
    Write-Host "  Critical Issues: $($report.CorruptionTest.CriticalIssueCount)" -ForegroundColor $(if ($report.CorruptionTest.CriticalIssueCount -gt 0) { 'Red' } else { 'Green' })
    Write-Host "  Warnings: $($report.CorruptionTest.IssueCount)" -ForegroundColor $(if ($report.CorruptionTest.IssueCount -gt 0) { 'Yellow' } else { 'Green' })
    
    if ($report.CorruptionTest.CriticalIssues) {
        foreach ($issue in $report.CorruptionTest.CriticalIssues) {
            Write-Host "    - $issue" -ForegroundColor Red
        }
    }
    
    Write-Host ""
    Write-Host "Manifest Integrity:" -ForegroundColor Cyan
    Write-Host "  Valid Manifests: $($report.ManifestTest.ValidCount)" -ForegroundColor Green
    Write-Host "  Invalid: $($report.ManifestTest.InvalidCount)" -ForegroundColor $(if ($report.ManifestTest.InvalidCount -gt 0) { 'Red' } else { 'Green' })
    Write-Host "  Missing: $($report.ManifestTest.MissingCount)" -ForegroundColor $(if ($report.ManifestTest.MissingCount -gt 0) { 'Yellow' } else { 'Green' })
    
    Write-Host ""
    Write-Host "Registry State:" -ForegroundColor Cyan
    Write-Host "  Status: " -NoNewline
    if ($report.RegistryTest.Valid) {
        Write-Host "OK" -ForegroundColor Green
    } else {
        Write-Host "Issues Found ($($report.RegistryTest.IssueCount))" -ForegroundColor Red
        foreach ($issue in $report.RegistryTest.Issues) {
            Write-Host "    - $issue" -ForegroundColor Red
        }
    }
    
    Write-Host ""
    Write-Host "VolumeID Check:" -ForegroundColor Cyan
    Write-Host "  Status: " -NoNewline
    if ($report.VolumeIDTest.HasMismatch -eq $true) {
        Write-Host "MISMATCH DETECTED" -ForegroundColor Red
        Write-Host "    Current: $($report.VolumeIDTest.CurrentVolumeID)" -ForegroundColor Yellow
    }
    elseif ($report.VolumeIDTest.HasMismatch -eq $false) {
        Write-Host "OK" -ForegroundColor Green
    }
    else {
        $sev = if ($report.VolumeIDTest.Severity) { $report.VolumeIDTest.Severity } else { 'Unknown' }
        $err = if ($report.VolumeIDTest.Error) { $report.VolumeIDTest.Error } else { '' }
        Write-Host $sev -ForegroundColor Yellow
        if ($err) {
            Write-Host "    Note: $err" -ForegroundColor Yellow
        }
    }
    
    Write-Host ""
    Write-Host "Recommended Action: " -NoNewline
    switch ($report.OverallHealth) {
        'Healthy' { Write-Host $report.RecommendedAction -ForegroundColor Green }
        'Degraded' { Write-Host $report.RecommendedAction -ForegroundColor Yellow }
        'Critical' { Write-Host $report.RecommendedAction -ForegroundColor Red }
    }
    
    Write-Host ""
    Write-Host "=========================================================================" -ForegroundColor Cyan
    Write-Host ""
    
    return $report
}

function Stop-RunningAppXApps {
    <#
    .SYNOPSIS
        Stops all running AppX applications.
    .DESCRIPTION
        Terminates running UWP apps to prevent "app in use" errors during registration.
    #>
    [CmdletBinding()]
    param()
    
    Write-LogMessage "Stopping running AppX applications..." -Level Info
    
    try {
        # Get all running AppX packages
        $runningApps = Get-AppxPackage | Where-Object { 
            $_.Status -eq 'Ok' -and $_.IsFramework -eq $false 
        }
        
        $stoppedCount = 0
        
        foreach ($app in $runningApps) {
            try {
                # Get processes associated with the app
                $appProcesses = Get-Process | Where-Object {
                    $_.ProcessName -match $app.Name.Split('.')[0] -or
                    $_.MainWindowTitle -match $app.Name
                } -ErrorAction SilentlyContinue
                
                foreach ($process in $appProcesses) {
                    try {
                        Stop-Process -Id $process.Id -Force -ErrorAction Stop
                        Write-LogMessage "Stopped process: $($process.ProcessName) (PID: $($process.Id))" -Level Debug
                        $stoppedCount++
                    }
                    catch {
                        Write-LogMessage "Could not stop process $($process.ProcessName): $_" -Level Debug
                    }
                }
            }
            catch {
                # Silent catch - not all apps have running processes
            }
        }
        
        # Also stop common AppX-related processes
        $commonAppXProcesses = @(
            'ApplicationFrameHost',
            'RuntimeBroker',
            'StoreExperienceHost',
            'WWAHost',
            'backgroundTaskHost',
            'SystemSettings',
            'Microsoft.Photos',
            'WinStore.App',
            'YourPhone',
            'Calculator',
            'MicrosoftEdge*'
        )
        
        foreach ($processPattern in $commonAppXProcesses) {
            Get-Process -Name $processPattern -ErrorAction SilentlyContinue | ForEach-Object {
                try {
                    Stop-Process -Id $_.Id -Force -ErrorAction Stop
                    Write-LogMessage "Stopped AppX process: $($_.ProcessName)" -Level Debug
                    $stoppedCount++
                }
                catch {
                    Write-LogMessage "Could not stop $($_.ProcessName): $_" -Level Debug
                }
            }
        }
        
        if ($stoppedCount -gt 0) {
            Write-LogMessage "Stopped $stoppedCount running AppX processes" -Level Success
            Start-Sleep -Seconds 2
        } else {
            Write-LogMessage "No running AppX processes found" -Level Info
        }
    }
    catch {
        Write-LogMessage "Error stopping AppX apps: $_" -Level Warning
    }
}

function Invoke-PurgeMode {
    Write-LogSection "PURGE MODE"
    
    if (-not (Confirm-Operation -Message "WARNING: This will DELETE AppX database and package data!" -Critical)) {
        Write-LogMessage "Operation cancelled by user" -Level Warning
        return
    }
    
    # Save service state
    $script:ServiceStateBackup = Save-AppXServiceState
    
    # Stop services
    Write-LogMessage "Stopping AppX services..." -Level Info
    Stop-AppXServices -Force
    
    # Backup if not skipped
    if (-not $SkipBackup) {
        try {
            $backupLocation = Backup-AppXDatabase -BackupPath $BackupPath
            Write-LogMessage "Backup created at: $backupLocation" -Level Success
        }
        catch {
            if (-not (Confirm-Operation -Message "Backup failed. Continue anyway?" -Critical)) {
                Restore-AppXServiceState -SavedState $script:ServiceStateBackup
                return
            }
        }
    }
    
    # Purge database
    if (-not $DatabaseOnly) {
        Write-LogMessage "Purging AppX database..." -Level Warning
        Purge-AppXDatabase -Force
        
        # Purge WindowsApps if not database only
        Write-LogMessage "Purging WindowsApps folder..." -Level Warning
        Unlock-WindowsApps
        Purge-WindowsApps -Force
        
        # Purge user packages if not skipped
        if (-not $SkipUserPackages) {
            Write-LogMessage "Purging user packages..." -Level Warning
            Purge-UserPackages -Force
        }
    }
    else {
        Write-LogMessage "Purging AppX database only..." -Level Warning
        Purge-AppXDatabase -Force
    }
    
    Write-LogMessage "Purge completed" -Level Success
    
    # Restore services
    Restore-AppXServiceState -SavedState $script:ServiceStateBackup
}

function Invoke-RebuildMode {
    Write-LogSection "REBUILD MODE"

    $script:HadFailures = $false

    if (Test-IsSafeMode) {
        Write-LogMessage "Safe Mode detected. AppX deployment services cannot be started in Safe Mode (0x8007043C)." -Level Warning
        Write-LogMessage "Skipping AppX registration steps. Reboot normally and rerun: .\\Restore-AppX.ps1 -Rebuild -Force -Verbose" -Level Warning
        $script:HadFailures = $true
        return $null
    }
    
    # Stop running AppX apps if Force mode
    if ($Force) {
        Write-LogMessage "Force mode enabled - stopping running AppX applications..." -Level Warning
        Stop-RunningAppXApps
        Start-Sleep -Seconds 3
    }
    
    # Save service state
    $script:ServiceStateBackup = Save-AppXServiceState
    
    # Stop services
    Write-LogMessage "Stopping AppX services..." -Level Info
    Stop-AppXServices -Force
    
    Start-Sleep -Seconds 2
    
    # Rebuild database
    Write-LogMessage "Rebuilding AppX database..." -Level Info
    $null = Rebuild-AppXDatabase
    
    # Fix missing registry keys
    Write-LogMessage "Repairing AppX registry..." -Level Info
    $regRepair = $null
    try {
        $regRepair = Repair-AppXRegistry
        if ($regRepair -and $regRepair.PSObject.Properties.Name -contains 'KeysFailed') {
            if ([int]$regRepair.KeysFailed -gt 0) {
                $script:HadFailures = $true
            }
        }
    }
    catch {
        Write-LogMessage "Repair-AppXRegistry failed: $_" -Level Warning
        $script:HadFailures = $true
    }

    # Bring core AppX services back up before attempting registration operations.
    Write-LogMessage "Starting core AppX services..." -Level Info
    foreach ($svc in @('AppXSvc', 'StateRepository', 'ClipSVC', 'AppReadiness')) {
        try {
            Start-AppXServices -ServiceName $svc
        }
        catch {
            Write-LogMessage "Failed to start service '$svc': $_" -Level Debug
        }
    }
    Start-Sleep -Seconds 2

    # Fix sensitive AppX infrastructure permissions that can manifest as 0x800700B7 / windows.stateExtension.
    try {
        $pdStatus = Test-ProgramDataPackagesAcl
        if ($pdStatus -and $pdStatus.Exists -and -not $pdStatus.IsLikelyHealthy) {
            Write-LogMessage "Detected potentially broken ACLs on $($pdStatus.Path) (Owner=$($pdStatus.OwnerSid)). Attempting repair..." -Level Warning
            $ok = Repair-ProgramDataPackagesAcl -Deep:$Force
            if (-not $ok) {
                $script:HadFailures = $true
            }
            else {
                $pdAfter = Test-ProgramDataPackagesAcl
                Write-LogMessage "ProgramData Packages ACL status after repair: Healthy=$($pdAfter.IsLikelyHealthy)" -Level Info
            }
        }
        elseif ($pdStatus -and -not $pdStatus.Exists) {
            Write-LogMessage "ProgramData Packages folder not present ($($pdStatus.Path)); skipping ACL check." -Level Debug
        }
        else {
            Write-LogMessage "ProgramData Packages ACLs look OK; skipping repair." -Level Debug
        }
    }
    catch {
        Write-LogMessage "ProgramData Packages ACL check/repair failed unexpectedly: $_" -Level Warning
        $script:HadFailures = $true
    }
    
    # Restore system packages
    if (-not $DatabaseOnly) {
        Write-LogMessage "Restoring system packages..." -Level Info
        $null = Restore-SystemPackages
        
        # Register system apps
        Write-LogMessage "Registering system apps..." -Level Info
        $registrationResult = if ($CriticalAppsOnly) {
            Register-AllSystemApps -CriticalOnly
        }
        else {
            Register-AllSystemApps
        }

        if ($registrationResult -and $registrationResult.PSObject.Properties.Name -contains 'Failed') {
            if ([int]$registrationResult.Failed -gt 0) {
                $script:HadFailures = $true
            }
        }
        
        # Display registration summary
        if ($registrationResult) {
            Write-Host ""
            Write-Host "App Registration Summary:" -ForegroundColor Cyan
            $registrationResult | Format-Table -AutoSize | Out-String | Write-Host
        }
        
        # Register WindowsApps packages with Force mode support
        Write-LogMessage "Registering WindowsApps packages..." -Level Info
        if ($Force) {
            Write-LogMessage "Force mode: Will remove corrupted packages and retry" -Level Warning
        }
        $windowsAppsResult = Register-WindowsAppsPackages -RemoveCorruptedFirst:$Force

        if ($windowsAppsResult -and $windowsAppsResult.PSObject.Properties.Name -contains 'FailureCount') {
            if ([int]$windowsAppsResult.FailureCount -gt 0) {
                $script:HadFailures = $true
            }
        }
        
        # Display WindowsApps registration summary
        if ($windowsAppsResult) {
            Write-Host ""
            Write-Host "WindowsApps Registration Summary:" -ForegroundColor Cyan
            Write-Host "Total Packages: $($windowsAppsResult.TotalPackages)" -ForegroundColor White
            Write-Host "Successful: $($windowsAppsResult.SuccessCount)" -ForegroundColor Green
            Write-Host "Failed: $($windowsAppsResult.FailureCount)" -ForegroundColor $(if ($windowsAppsResult.FailureCount -gt 0) { 'Yellow' } else { 'White' })
            if ($Force -and $windowsAppsResult.RemovedCount -gt 0) {
                Write-Host "Removed & Retried: $($windowsAppsResult.RemovedCount)" -ForegroundColor Cyan
            }
        }
        
        # Rebuild user packages if not skipped
        if (-not $SkipUserPackages) {
            Write-LogMessage "Rebuilding user packages..." -Level Info
            $null = Rebuild-UserPackages
        }
        
        # Repair Store
        Write-LogMessage "Repairing Microsoft Store..." -Level Info
        $storeOk = Repair-Store
        if (-not $storeOk) {
            $script:HadFailures = $true
        }
    }

    if ($script:HadFailures) {
        Write-LogMessage "Rebuild completed with failures (see summary)" -Level Warning
    }
    else {
        Write-LogMessage "Rebuild completed" -Level Success
    }
    
    # Display summary
    Write-Host ""
    Write-Host "============================================" -ForegroundColor Green
    Write-Host "         REBUILD COMPLETED" -ForegroundColor Green
    Write-Host "============================================" -ForegroundColor Green
    Write-Host ""
    
    # Lock WindowsApps folder
    $null = Lock-WindowsApps

    if ($SmokeTest) {
        try {
            $smoke = Invoke-RestoreAppXSmokeTest
            if ($smoke -and $smoke.PSObject.Properties.Name -contains 'Healthy' -and -not $smoke.Healthy) {
                $script:HadFailures = $true
            }
        }
        catch {
            Write-LogMessage "Smoke test failed unexpectedly: $_" -Level Warning
            $script:HadFailures = $true
        }
    }
    
    return $registrationResult
}

function Invoke-PrepMode {
    Write-LogSection "PREP MODE"

    Write-LogMessage "Prep mode: repairs registry keys/permissions without AppX registration." -Level Info

    if (Test-IsSafeMode) {
        Write-LogMessage "Safe Mode detected: will NOT attempt package registration." -Level Warning
    }

    try {
        Write-LogMessage "Attempting to stop core AppX services (best-effort)..." -Level Info
        try {
            Stop-AppXServices -Force -CoreOnly
        }
        catch {
            Write-LogMessage "Could not stop core services: $_" -Level Debug
        }

        Write-LogMessage "Repairing AppX registry..." -Level Info
        try {
            $regRepair = Repair-AppXRegistry
            if ($regRepair -and $regRepair.PSObject.Properties.Name -contains 'KeysFailed') {
                if ([int]$regRepair.KeysFailed -gt 0) {
                    $script:HadFailures = $true
                }
            }
        }
        catch {
            Write-LogMessage "Repair-AppXRegistry failed: $_" -Level Warning
            $script:HadFailures = $true
        }

        Write-LogMessage "Repairing AppRepository permissions..." -Level Info
        try {
            Repair-AppXDatabasePermissions
        }
        catch {
            Write-LogMessage "Repair-AppXDatabasePermissions failed: $_" -Level Warning
            $script:HadFailures = $true
        }

        Write-LogMessage "Checking WindowsApps folder access..." -Level Info
        try {
            $waState = Get-WindowsAppsState
            if ($waState -and -not $waState.IsAccessible) {
                Write-LogMessage "WindowsApps not accessible; attempting temporary unlock/repair..." -Level Warning
                Unlock-WindowsApps
                Start-Sleep -Seconds 1
                Lock-WindowsApps
            }
        }
        catch {
            Write-LogMessage "WindowsApps permission check/repair failed: $_" -Level Warning
            $script:HadFailures = $true
        }

        Write-LogMessage "Prep mode completed" -Level Success
    }
    catch {
        Write-LogMessage "Prep mode failed: $_" -Level Error
        $script:HadFailures = $true
    }
}

function Invoke-FullResetMode {
    Write-LogSection "FULL RESET MODE"

    if (Test-IsSafeMode) {
        Write-LogMessage "Safe Mode detected. FullReset requires AppX services which do not start in Safe Mode (0x8007043C)." -Level Warning
        Write-LogMessage "Reboot normally and rerun: .\\Restore-AppX.ps1 -FullReset -Force -Verbose" -Level Warning
        $script:HadFailures = $true
        return
    }
    
    if (-not (Confirm-Operation -Message "WARNING: This will perform a COMPLETE AppX reset!" -Critical)) {
        Write-LogMessage "Operation cancelled by user" -Level Warning
        return
    }
    
    # Run diagnostics first
    Write-LogMessage "Running pre-reset diagnostics..." -Level Info
    $preReport = Invoke-FullDiagnostics
    
    # Purge phase
    Invoke-PurgeMode
    
    # Rebuild phase
    Invoke-RebuildMode
    
    # Run post-diagnostics
    Write-LogMessage "Running post-reset diagnostics..." -Level Info
    Start-Sleep -Seconds 5
    $postReport = Invoke-FullDiagnostics
    
    # Show comparison
    Write-Host ""
    Write-Host "============================================" -ForegroundColor Cyan
    Write-Host "         RESET COMPARISON" -ForegroundColor Cyan
    Write-Host "============================================" -ForegroundColor Cyan
    Write-Host "  Before: $($preReport.OverallHealth)" -ForegroundColor Yellow
    Write-Host "  After:  $($postReport.OverallHealth)" -ForegroundColor Green
    Write-Host "============================================" -ForegroundColor Cyan
    Write-Host ""
}

function Invoke-OfflineRecoveryMode {
    Write-LogSection "OFFLINE RECOVERY MODE"
    
    Write-LogMessage "Offline mode not yet implemented" -Level Warning
    Write-LogMessage "This feature is planned for future releases" -Level Info
    
    # TODO: Implement offline recovery for WinRE/WinPE environments
}

# ============================================================================
# MAIN EXECUTION
# ============================================================================

try {
    Show-Banner
    
    if ($PSCmdlet.MyInvocation.BoundParameters.ContainsKey('Verbose') -and $PSCmdlet.MyInvocation.BoundParameters['Verbose']) {
        Enable-VerboseLogging
    }
    
    Write-LogMessage "Restore-AppX started" -Level Info
    Write-LogMessage "Script: $PSCommandPath" -Level Debug
    try {
        $scriptInfo = Get-Item -LiteralPath $PSCommandPath -ErrorAction Stop
        Write-LogMessage "ScriptLastWriteUtc: $($scriptInfo.LastWriteTimeUtc.ToString('yyyy-MM-ddTHH:mm:ssZ'))" -Level Debug
    }
    catch {
        Write-LogMessage "Could not read script timestamp: $_" -Level Debug
    }
    Write-LogMessage "PowerShell Version: $($PSVersionTable.PSVersion)" -Level Debug
    Write-LogMessage "Windows Version: $((Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').ProductName)" -Level Debug
    Write-LogMessage "SafeMode: $(if (Test-IsSafeMode) { 'True' } else { 'False' })" -Level Debug

    try {
        $moduleFiles = @(
            (Join-Path $ModulePath 'WindowsApps.psm1'),
            (Join-Path $ModulePath 'SystemApps.psm1'),
            (Join-Path $ModulePath 'AppXDatabase.psm1')
        )
        foreach ($mf in $moduleFiles) {
            if (Test-Path -LiteralPath $mf) {
                $mi = Get-Item -LiteralPath $mf -ErrorAction SilentlyContinue
                if ($mi) {
                    Write-LogMessage "ModuleLastWriteUtc: $($mi.Name) $($mi.LastWriteTimeUtc.ToString('yyyy-MM-ddTHH:mm:ssZ'))" -Level Debug
                }
            }
        }
    }
    catch {
        Write-LogMessage "Could not read module timestamps: $_" -Level Debug
    }
    
    # Verify admin privileges
    $currentPrincipal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    if (-not $currentPrincipal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw "This script requires Administrator privileges"
    }
    
    # Execute based on parameter set
    switch ($PSCmdlet.ParameterSetName) {
        'Diagnose' {
            $report = Invoke-DiagnosticMode
            Show-Summary -Report $report
        }
        'Prep' {
            Invoke-PrepMode
            Show-Summary
        }
        'Purge' {
            Invoke-PurgeMode
            Show-Summary
        }
        'Rebuild' {
            $result = Invoke-RebuildMode
            if ($result) {
                Show-Summary -Report $result
            } else {
                Show-Summary
            }
        }
        'FullReset' {
            Invoke-FullResetMode
            Show-Summary
        }
        'Offline' {
            Invoke-OfflineRecoveryMode
            Show-Summary
        }
        default {
            # No parameters - run diagnostics by default
            $report = Invoke-DiagnosticMode
            Show-Summary -Report $report
        }
    }
    
    if ($script:HadFailures) {
        Write-LogMessage "Restore-AppX completed with failures" -Level Warning
        exit 2
    }
    else {
        Write-LogMessage "Restore-AppX completed successfully" -Level Success
        exit 0
    }
}
catch {
    Write-LogMessage "Fatal error: $_" -Level Error
    Write-LogMessage $_.ScriptStackTrace -Level Debug
    
    # Attempt to restore service state
    if ($script:ServiceStateBackup) {
        Write-LogMessage "Attempting to restore service state..." -Level Warning
        Restore-AppXServiceState -SavedState $script:ServiceStateBackup
    }
    
    Write-Host ""
    Write-Host "An error occurred. Check the log file for details:" -ForegroundColor Red
    Write-Host "  $(Get-LogFilePath)" -ForegroundColor Yellow
    Write-Host ""
    
    exit 1
}
finally {
    # Cleanup
    Clear-OldLogs -DaysToKeep 7
}
