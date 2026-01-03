<#
.SYNOPSIS
    System Apps Management Module
.DESCRIPTION
    Handles registration and repair of critical Windows system apps
    including Store, Xbox services, Settings, and other built-in applications.
#>

# Import dependencies if not already loaded
if (-not (Get-Command Write-LogMessage -ErrorAction SilentlyContinue)) {
    . "$PSScriptRoot\..\Utils\Logging.ps1"
}
if (-not (Get-Command Write-AppxActivityLogFromText -ErrorAction SilentlyContinue)) {
    . "$PSScriptRoot\..\Utils\AppxDeploymentLog.ps1"
}

$script:SystemAppsPath = "$env:SystemRoot\SystemApps"
$script:CriticalApps = @(
    'Microsoft.WindowsStore',
    'Microsoft.Xbox',
    'Microsoft.XboxGameOverlay',
    'Microsoft.XboxGamingOverlay',
    'Microsoft.XboxIdentityProvider',
    'Microsoft.GamingServices',
    'Microsoft.Windows.Cortana',
    'Microsoft.Windows.ShellExperienceHost',
    'Microsoft.Windows.StartMenuExperienceHost',
    'Microsoft.Windows.Settings',
    'Microsoft.Windows.SecHealthUI'
)

function Get-PrimaryHResultFromText {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Text,

        [Parameter()]
        [int]$FallbackHResult
    )

    # Prefer the AppX deployment HRESULT over any CLR exception HResult.
    $deploymentMatch = [regex]::Match($Text, 'Deployment failed with HRESULT:\s*(0x[0-9A-Fa-f]{8})')
    if ($deploymentMatch.Success) {
        return $deploymentMatch.Groups[1].Value.ToUpperInvariant()
    }

    # Next prefer any 0x80073xxxx AppX-style code.
    $appxMatch = [regex]::Match($Text, '0x80073[0-9A-Fa-f]{3}')
    if ($appxMatch.Success) {
        return $appxMatch.Value.ToUpperInvariant()
    }

    # Then fall back to the first HRESULT-looking token.
    $match = [regex]::Match($Text, '0x[0-9A-Fa-f]{8}')
    if ($match.Success) {
        return $match.Value.ToUpperInvariant()
    }

    if ($FallbackHResult) {
        return ("0x{0:X8}" -f $FallbackHResult)
    }

    return 'N/A'
}

function Stop-AppXRegistrationProcesses {
    [CmdletBinding()]
    param()

    $processPatterns = @(
        'WinStore.App',
        'StoreExperienceHost',
        'ApplicationFrameHost',
        'RuntimeBroker',
        'WWAHost',
        'backgroundTaskHost',
        'SystemSettings',
        'SearchApp',
        'Widgets',
        'YourPhone',
        'PhoneExperienceHost',
        'MicrosoftEdge*'
    )

    foreach ($pattern in $processPatterns) {
        Get-Process -Name $pattern -ErrorAction SilentlyContinue | ForEach-Object {
            try {
                Stop-Process -Id $_.Id -Force -ErrorAction Stop
                Write-LogMessage "Stopped process for registration retry: $($_.ProcessName)" -Level Debug
            }
            catch {
                Write-LogMessage "Could not stop $($_.ProcessName) for retry: $_" -Level Debug
            }
        }
    }
}

<#
.SYNOPSIS
    Registers a single system app.
.DESCRIPTION
    Re-registers a specific system app by its package name or path.
.PARAMETER PackageName
    Name of the package (e.g., 'Microsoft.WindowsStore')
.PARAMETER ManifestPath
    Direct path to AppxManifest.xml file
#>
function Register-SystemApp {
    [CmdletBinding()]
    param(
        [Parameter(ParameterSetName = 'ByName')]
        [string]$PackageName,
        
        [Parameter(ParameterSetName = 'ByPath')]
        [string]$ManifestPath
    )
    
    try {
        if ($PackageName) {
            Write-LogMessage "Registering system app: $PackageName" -Level Info
            
            # Find manifest in WindowsApps or SystemApps
            $manifest = Get-ChildItem -Path "$env:ProgramFiles\WindowsApps" -Filter "AppxManifest.xml" -Recurse -ErrorAction SilentlyContinue |
                        Where-Object { $_.FullName -like "*$PackageName*" } |
                        Select-Object -First 1
            
            if (-not $manifest) {
                $manifest = Get-ChildItem -Path $script:SystemAppsPath -Filter "AppxManifest.xml" -Recurse -ErrorAction SilentlyContinue |
                           Where-Object { $_.FullName -like "*$PackageName*" } |
                           Select-Object -First 1
            }
            
            if (-not $manifest) {
                Write-LogMessage "Manifest not found for: $PackageName" -Level Warning
                return $false
            }
            
            $ManifestPath = $manifest.FullName
        }
        
        if ($ManifestPath) {
            $appFolder = Split-Path $ManifestPath -Parent | Split-Path -Leaf
            Write-LogMessage "Registering manifest: $ManifestPath" -Level Info
            Add-AppxPackage -Register $ManifestPath -DisableDevelopmentMode -ErrorAction Stop
            Write-LogMessage "Successfully registered: $appFolder" -Level Success
            return $true
        }
        
        return $false
    }
    catch {
        $appFolder = if ($ManifestPath) { Split-Path $ManifestPath -Parent | Split-Path -Leaf } else { $PackageName }
        $errorDetails = $_.Exception.Message
        $combinedText = ($_.Exception.ToString() + "`n" + ($_ | Out-String))
        $errorCode = Get-PrimaryHResultFromText -Text $combinedText -FallbackHResult $_.Exception.HResult

        $activityId = $null
        $activityMatch = [regex]::Match($combinedText, 'ActivityId\]\s*([0-9a-fA-F-]{36})')
        if ($activityMatch.Success) {
            $activityId = $activityMatch.Groups[1].Value
        }

        if ($errorCode -eq '0X80073D02') {
            Write-LogMessage "Package in use (0x80073D02). Attempting one retry after stopping Store/UWP processes..." -Level Warning
            Stop-AppXRegistrationProcesses
            Start-Sleep -Seconds 2
            try {
                Add-AppxPackage -Register $ManifestPath -DisableDevelopmentMode -ErrorAction Stop
                Write-LogMessage "Successfully registered after retry: $appFolder" -Level Success
                return $true
            }
            catch {
                $combinedText = ($_.Exception.ToString() + "`n" + ($_ | Out-String))
                $errorCode = Get-PrimaryHResultFromText -Text $combinedText -FallbackHResult $_.Exception.HResult
                $errorDetails = $_.Exception.Message
            }
        }
        
        Write-LogMessage "FAILED: $appFolder" -Level Error
        Write-LogMessage "  Error: $errorDetails" -Level Error
        Write-LogMessage "  Code: $errorCode" -Level Error
        Write-LogMessage "  Path: $ManifestPath" -Level Debug

        if ($activityId) {
            Write-LogMessage "  Hint: Get-AppPackageLog -ActivityID $activityId" -Level Info
        }

        Write-AppxActivityLogFromText -ErrorText $combinedText -Context "FAILED system app registration for $appFolder" -MaxLines 200 -TimeoutSeconds 25
        
        return $false
    }
}

<#
.SYNOPSIS
    Registers all system apps.
.DESCRIPTION
    Re-registers all apps found in SystemApps and WindowsApps folders.
.PARAMETER CriticalOnly
    If specified, only registers critical system apps
#>
function Register-AllSystemApps {
    [CmdletBinding()]
    param(
        [Parameter()]
        [switch]$CriticalOnly
    )
    
    Write-LogMessage "Registering all system apps..." -Level Info
    
    $successCount = 0
    $failCount = 0
    $failedApps = @()
    
    try {
        if ($CriticalOnly) {
            # Register only critical apps
            Write-LogMessage "Registering $($script:CriticalApps.Count) critical apps..." -Level Info
            foreach ($appName in $script:CriticalApps) {
                if (Register-SystemApp -PackageName $appName) {
                    $successCount++
                }
                else {
                    $failCount++
                    $failedApps += $appName
                }
            }
        }
        else {
            # Register all apps from SystemApps
            $systemManifests = Get-ChildItem -Path $script:SystemAppsPath -Filter "AppxManifest.xml" -Recurse -ErrorAction SilentlyContinue
            Write-LogMessage "Found $($systemManifests.Count) apps in SystemApps folder" -Level Info
            
            foreach ($manifest in $systemManifests) {
                $appName = Split-Path $manifest.FullName -Parent | Split-Path -Leaf
                if (Register-SystemApp -ManifestPath $manifest.FullName) {
                    $successCount++
                }
                else {
                    $failCount++
                    $failedApps += $appName
                }
            }

            # NOTE: WindowsApps registration is handled separately by the WindowsApps module
            # (Register-WindowsAppsPackages) so we don't duplicate work here.
            Write-LogMessage "Skipping WindowsApps manifest registration (handled separately)" -Level Info
        }
        
        # Log summary
        Write-LogMessage ("=" * 70) -Level Info
        Write-LogMessage "REGISTRATION SUMMARY" -Level Info
        Write-LogMessage ("=" * 70) -Level Info
        Write-LogMessage "Success: $successCount" -Level Success
        Write-LogMessage "Failed:  $failCount" -Level $(if ($failCount -gt 0) { 'Warning' } else { 'Info' })
        Write-LogMessage "Total:   $($successCount + $failCount)" -Level Info
        
        # Log failed apps list
        if ($failedApps.Count -gt 0) {
            Write-LogMessage ("=" * 70) -Level Info
            Write-LogMessage "Failed Apps (see errors above for details):" -Level Warning
            foreach ($app in $failedApps) {
                Write-LogMessage "  - $app" -Level Warning
            }
        }
        Write-LogMessage ("=" * 70) -Level Info
        return [PSCustomObject]@{
            Success = $successCount
            Failed = $failCount
            Total = $successCount + $failCount
        }
    }
    catch {
        Write-LogMessage "Failed to register system apps: $_" -Level Error
        throw
    }
}

<#
.SYNOPSIS
    Repairs the Microsoft Store.
.DESCRIPTION
    Performs comprehensive Store repair including cache reset and re-registration.
#>
function Repair-Store {
    [CmdletBinding()]
    param()
    
    Write-LogMessage "Repairing Microsoft Store..." -Level Info
    
    try {
        # Reset Store cache
        Write-LogMessage "Resetting Store cache..." -Level Info
        Start-Process "wsreset.exe" -NoNewWindow -Wait
        
        # Re-register Store
        Write-LogMessage "Re-registering Store..." -Level Info
        $storeOk = Register-SystemApp -PackageName "Microsoft.WindowsStore"
        
        # Re-register Store purchase app
        $purchaseOk = Register-SystemApp -PackageName "Microsoft.StorePurchaseApp"

        if (-not $storeOk -or -not $purchaseOk) {
            Write-LogMessage "Store repair completed with failures (Store=$storeOk, StorePurchaseApp=$purchaseOk)" -Level Warning
            return $false
        }
        
        Write-LogMessage "Store repair completed" -Level Success
        return $true
    }
    catch {
        Write-LogMessage "Failed to repair Store: $_" -Level Error
        return $false
    }
}

<#
.SYNOPSIS
    Repairs Xbox Gaming Services.
.DESCRIPTION
    Re-registers all Xbox-related packages and Gaming Services.
#>
function Repair-GamingServices {
    [CmdletBinding()]
    param()
    
    Write-LogMessage "Repairing Xbox Gaming Services..." -Level Info
    
    try {
        $xboxPackages = @(
            'Microsoft.GamingServices',
            'Microsoft.Xbox',
            'Microsoft.XboxGameOverlay',
            'Microsoft.XboxGamingOverlay',
            'Microsoft.XboxIdentityProvider',
            'Microsoft.XboxSpeechToTextOverlay'
        )
        
        foreach ($package in $xboxPackages) {
            Register-SystemApp -PackageName $package
        }
        
        Write-LogMessage "Gaming Services repair completed" -Level Success
        return $true
    }
    catch {
        Write-LogMessage "Failed to repair Gaming Services: $_" -Level Error
        return $false
    }
}

<#
.SYNOPSIS
    Gets the status of critical system apps.
.DESCRIPTION
    Checks which critical system apps are installed and registered.
.OUTPUTS
    Array of PSCustomObjects with app status information
#>
function Get-SystemAppsStatus {
    [CmdletBinding()]
    param()
    
    Write-LogMessage "Checking critical system apps status..." -Level Info
    
    $status = @()
    
    foreach ($appName in $script:CriticalApps) {
        $package = Get-AppxPackage -Name $appName -ErrorAction SilentlyContinue
        
        $status += [PSCustomObject]@{
            AppName = $appName
            Installed = ($null -ne $package)
            Version = if ($package) { $package.Version } else { 'N/A' }
            Status = if ($package) { $package.Status } else { 'Not Found' }
        }
    }
    
    return $status
}

<#
.SYNOPSIS
    Repairs Windows shell experience.
.DESCRIPTION
    Re-registers Start Menu, Taskbar, and Shell Experience Host.
#>
function Repair-ShellExperience {
    [CmdletBinding()]
    param()
    
    Write-LogMessage "Repairing Windows Shell Experience..." -Level Info
    
    try {
        $shellApps = @(
            'Microsoft.Windows.ShellExperienceHost',
            'Microsoft.Windows.StartMenuExperienceHost',
            'Microsoft.Windows.Cortana'
        )
        
        foreach ($app in $shellApps) {
            Register-SystemApp -PackageName $app
        }
        
        Write-LogMessage "Shell Experience repair completed" -Level Success
        return $true
    }
    catch {
        Write-LogMessage "Failed to repair Shell Experience: $_" -Level Error
        return $false
    }
}

# Export module members
Export-ModuleMember -Function @(
    'Register-SystemApp',
    'Register-AllSystemApps',
    'Repair-Store',
    'Repair-GamingServices',
    'Get-SystemAppsStatus',
    'Repair-ShellExperience'
)
