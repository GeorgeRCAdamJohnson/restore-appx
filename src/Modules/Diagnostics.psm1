<#
.SYNOPSIS
    Diagnostics Module
.DESCRIPTION
    Comprehensive diagnostic tools for detecting AppX corruption,
    manifest issues, registry problems, and VolumeID mismatches.
#>

# Import dependencies if not already loaded
if (-not (Get-Command Write-LogMessage -ErrorAction SilentlyContinue)) {
    . "$PSScriptRoot\..\Utils\Logging.ps1"
}
if (-not (Get-Command Get-AppXDatabaseState -ErrorAction SilentlyContinue)) {
    Import-Module "$PSScriptRoot\AppXDatabase.psm1" -Force -DisableNameChecking
}
if (-not (Get-Command Get-WindowsAppsState -ErrorAction SilentlyContinue)) {
    Import-Module "$PSScriptRoot\WindowsApps.psm1" -Force -DisableNameChecking
}

function Test-IsSafeModeInternal {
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
    }

    return $false
}

<#
.SYNOPSIS
    Tests for AppX corruption.
.DESCRIPTION
    Runs comprehensive corruption checks across all AppX components.
.OUTPUTS
    PSCustomObject with detailed corruption analysis
#>
function Test-AppXCorruption {
    [CmdletBinding()]
    param()
    
    Write-LogMessage "Running AppX corruption diagnostics..." -Level Info
    
    $issues = @()
    $criticalIssues = @()
    
    # Check database
    $dbState = Get-AppXDatabaseState
    if ($dbState.IsCorrupted) {
        $criticalIssues += "Database is corrupted or missing"
    }
    if ($dbState.IsLocked) {
        $issues += "Database is locked by another process"
    }
    
    # Check WindowsApps folder
    $appsState = Get-WindowsAppsState
    if (-not $appsState.Exists) {
        $criticalIssues += "WindowsApps folder does not exist"
    }
    if (-not $appsState.IsAccessible) {
        $issues += "WindowsApps folder is not accessible"
    }
    
    # Check AppX services
    $services = @('AppXSvc', 'StateRepository', 'ClipSVC')
    foreach ($serviceName in $services) {
        $service = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
        if (-not $service) {
            $criticalIssues += "Service '$serviceName' not found"
        }
        elseif ($service.StartType -eq 'Disabled') {
            $issues += "Service '$serviceName' is disabled"
        }
    }
    
    # Check registry
    $regPath = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Appx"
    if (-not (Test-Path $regPath)) {
        $criticalIssues += "AppX registry key is missing"
    }
    
    return [PSCustomObject]@{
        HasIssues = ($issues.Count -gt 0 -or $criticalIssues.Count -gt 0)
        HasCriticalIssues = ($criticalIssues.Count -gt 0)
        IssueCount = $issues.Count
        CriticalIssueCount = $criticalIssues.Count
        Issues = $issues
        CriticalIssues = $criticalIssues
        DatabaseState = $dbState
        WindowsAppsState = $appsState
    }
}

<#
.SYNOPSIS
    Tests manifest integrity.
.DESCRIPTION
    Validates AppX manifests in WindowsApps and SystemApps folders.
.OUTPUTS
    PSCustomObject with manifest validation results
#>
function Test-ManifestIntegrity {
    [CmdletBinding()]
    param()
    
    Write-LogMessage "Validating manifest integrity..." -Level Info
    
    $invalidManifests = @()
    $missingManifests = @()
    $validCount = 0
    
    try {
        # Check WindowsApps
        $windowsAppsPath = "$env:ProgramFiles\WindowsApps"
        if (Test-Path $windowsAppsPath) {
            $packages = Get-ChildItem -Path $windowsAppsPath -Directory -ErrorAction SilentlyContinue
            
            foreach ($package in $packages) {
                $manifest = Join-Path $package.FullName "AppxManifest.xml"
                
                if (-not (Test-Path $manifest)) {
                    $missingManifests += $package.Name
                }
                else {
                    try {
                        [xml]$xml = Get-Content $manifest -ErrorAction Stop
                        $validCount++
                    }
                    catch {
                        $invalidManifests += "$($package.Name): $_"
                    }
                }
            }
        }
        
        # Check SystemApps
        $systemAppsPath = "$env:SystemRoot\SystemApps"
        if (Test-Path $systemAppsPath) {
            $systemApps = Get-ChildItem -Path $systemAppsPath -Directory -ErrorAction SilentlyContinue
            
            foreach ($app in $systemApps) {
                $manifest = Join-Path $app.FullName "AppxManifest.xml"
                
                if (-not (Test-Path $manifest)) {
                    $missingManifests += "$($app.Name) (SystemApp)"
                }
                else {
                    try {
                        [xml]$xml = Get-Content $manifest -ErrorAction Stop
                        $validCount++
                    }
                    catch {
                        $invalidManifests += "$($app.Name) (SystemApp): $_"
                    }
                }
            }
        }
        
        return [PSCustomObject]@{
            Valid = ($invalidManifests.Count -eq 0 -and $missingManifests.Count -eq 0)
            ValidCount = $validCount
            InvalidCount = $invalidManifests.Count
            MissingCount = $missingManifests.Count
            InvalidManifests = $invalidManifests
            MissingManifests = $missingManifests
        }
    }
    catch {
        Write-LogMessage "Failed to validate manifests: $_" -Level Error
        throw
    }
}

<#
.SYNOPSIS
    Tests registry state.
.DESCRIPTION
    Validates AppX registry keys and values.
.OUTPUTS
    PSCustomObject with registry validation results
#>
function Test-RegistryState {
    [CmdletBinding()]
    param()
    
    Write-LogMessage "Validating AppX registry state..." -Level Info
    
    $issues = @()
    
    # Check main AppX key
    $appxKey = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Appx"
    if (-not (Test-Path $appxKey)) {
        $issues += "Main AppX registry key is missing"
    }
    
    # Check AppModel key
    $appModelKey = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModel"
    if (-not (Test-Path $appModelKey)) {
        $issues += "AppModel registry key is missing"
    }
    
    # Check StateRepository key
    $stateRepoKey = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModel\StateRepository"
    if (-not (Test-Path $stateRepoKey)) {
        $issues += "StateRepository registry key is missing"
    }
    
    # Check PackageRepository key
    $packageRepoKey = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Appx\PackageRepository"
    if (-not (Test-Path $packageRepoKey)) {
        $issues += "PackageRepository registry key is missing"
    }
    
    return [PSCustomObject]@{
        Valid = ($issues.Count -eq 0)
        IssueCount = $issues.Count
        Issues = $issues
    }
}

<#
.SYNOPSIS
    Tests for VolumeID mismatch.
.DESCRIPTION
    Detects if packages were registered on a different volume (common after disk cloning).
.OUTPUTS
    PSCustomObject with VolumeID analysis
#>
function Test-VolumeIDMismatch {
    [CmdletBinding()]
    param()
    
    Write-LogMessage "Checking for VolumeID mismatch..." -Level Info

    if (Test-IsSafeModeInternal) {
        Write-LogMessage "Safe Mode detected; skipping VolumeID mismatch check (storage volume providers may be unavailable)." -Level Warning
        return [PSCustomObject]@{
            HasMismatch = $null
            CurrentVolumeID = $null
            StoredVolumeIDs = @()
            Severity = "Skipped"
            Error = "Skipped in Safe Mode"
        }
    }
    
    try {
        # Get current volume ID
        $volume = Get-Volume -DriveLetter $env:SystemDrive[0] -ErrorAction Stop
        $currentVolumeID = $volume.ObjectId
        
        # Check registry for stored volume IDs
        $packageRepoKey = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Appx\PackageRepository"
        
        if (Test-Path $packageRepoKey) {
            $storedVolumeIDs = Get-ChildItem -Path $packageRepoKey -ErrorAction SilentlyContinue | 
                              Where-Object { $_.Name -match 'VolumeId' }
            
            $mismatchFound = $false
            foreach ($key in $storedVolumeIDs) {
                if ($key.PSChildName -ne $currentVolumeID) {
                    $mismatchFound = $true
                    break
                }
            }
            
            return [PSCustomObject]@{
                HasMismatch = $mismatchFound
                CurrentVolumeID = $currentVolumeID
                StoredVolumeIDs = $storedVolumeIDs.PSChildName
                Severity = if ($mismatchFound) { "Critical" } else { "None" }
            }
        }
        
        return [PSCustomObject]@{
            HasMismatch = $false
            CurrentVolumeID = $currentVolumeID
            StoredVolumeIDs = @()
            Severity = "None"
        }
    }
    catch {
        $msg = $_.Exception.Message
        Write-LogMessage "Failed to check VolumeID: $msg" -Level Warning
        return [PSCustomObject]@{
            HasMismatch = $null
            CurrentVolumeID = $null
            StoredVolumeIDs = @()
            Severity = "Unknown"
            Error = $msg
        }
    }
}

<#
.SYNOPSIS
    Runs full diagnostic suite.
.DESCRIPTION
    Executes all diagnostic tests and provides comprehensive report.
.OUTPUTS
    PSCustomObject with complete diagnostic results
#>
function Invoke-FullDiagnostics {
    [CmdletBinding()]
    param()
    
    Write-LogMessage "Running full AppX diagnostics suite..." -Level Info
    
    $corruption = Test-AppXCorruption
    $manifests = Test-ManifestIntegrity
    $registry = Test-RegistryState
    $volumeID = Test-VolumeIDMismatch
    
    $overallHealth = "Healthy"
    if ($corruption.HasCriticalIssues -or $volumeID.HasMismatch) {
        $overallHealth = "Critical"
    }
    elseif ($corruption.HasIssues -or -not $manifests.Valid -or -not $registry.Valid) {
        $overallHealth = "Degraded"
    }
    
    $report = [PSCustomObject]@{
        Timestamp = Get-Date
        OverallHealth = $overallHealth
        CorruptionTest = $corruption
        ManifestTest = $manifests
        RegistryTest = $registry
        VolumeIDTest = $volumeID
        RecommendedAction = ""
    }
    
    # Determine recommended action
    if ($overallHealth -eq "Critical") {
        $report.RecommendedAction = "Run with -FullReset parameter"
    }
    elseif ($overallHealth -eq "Degraded") {
        $report.RecommendedAction = "Run with -Rebuild parameter"
    }
    else {
        $report.RecommendedAction = "No action needed"
    }
    
    return $report
}

# Export module members
Export-ModuleMember -Function @(
    'Test-AppXCorruption',
    'Test-ManifestIntegrity',
    'Test-RegistryState',
    'Test-VolumeIDMismatch',
    'Invoke-FullDiagnostics'
)
