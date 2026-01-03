<#
.SYNOPSIS
    User Packages Management Module
.DESCRIPTION
    Handles per-user AppX package data, including detection, cleanup,
    and re-registration of user-specific packages.
#>

# Import dependencies if not already loaded
if (-not (Get-Command Write-LogMessage -ErrorAction SilentlyContinue)) {
    . "$PSScriptRoot\..\Utils\Logging.ps1"
}

<#
.SYNOPSIS
    Gets the state of user packages.
.DESCRIPTION
    Checks all user profiles for AppX package data.
.OUTPUTS
    Array of PSCustomObjects with user package information
#>
function Get-UserPackagesState {
    [CmdletBinding()]
    param()
    
    Write-LogMessage "Checking user packages state..." -Level Info
    
    $userStates = @()
    
    # Get all user profiles
    $profiles = Get-ChildItem -Path "$env:SystemDrive\Users" -Directory -ErrorAction SilentlyContinue
    
    foreach ($profile in $profiles) {
        # Skip system profiles
        if ($profile.Name -in @('Public', 'Default', 'Default User', 'All Users')) {
            continue
        }
        
        $packagesPath = Join-Path $profile.FullName "AppData\Local\Packages"
        
        if (Test-Path $packagesPath) {
            $packages = Get-ChildItem -Path $packagesPath -Directory -ErrorAction SilentlyContinue
            $totalSize = (Get-ChildItem -Path $packagesPath -Recurse -File -ErrorAction SilentlyContinue | 
                         Measure-Object -Property Length -Sum).Sum
            
            $userStates += [PSCustomObject]@{
                Username = $profile.Name
                PackagesPath = $packagesPath
                PackageCount = $packages.Count
                TotalSizeMB = [math]::Round($totalSize / 1MB, 2)
                IsAccessible = $true
            }
        }
        else {
            $userStates += [PSCustomObject]@{
                Username = $profile.Name
                PackagesPath = $packagesPath
                PackageCount = 0
                TotalSizeMB = 0
                IsAccessible = $false
            }
        }
    }
    
    return $userStates
}

<#
.SYNOPSIS
    Purges user package data.
.DESCRIPTION
    Removes AppX package data from user profiles.
.PARAMETER Username
    Specific user to purge. If not specified, purges all users.
.PARAMETER Force
    Skip confirmation prompt
#>
function Purge-UserPackages {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter()]
        [string]$Username,
        
        [Parameter()]
        [switch]$Force
    )
    
    if (-not $Force -and -not $PSCmdlet.ShouldProcess("User Packages", "Purge")) {
        return
    }
    
    Write-LogMessage "Purging user packages..." -Level Warning
    
    try {
        $profiles = Get-ChildItem -Path "$env:SystemDrive\Users" -Directory
        
        foreach ($profile in $profiles) {
            # Skip if specific username provided and doesn't match
            if ($Username -and $profile.Name -ne $Username) {
                continue
            }
            
            # Skip system profiles
            if ($profile.Name -in @('Public', 'Default', 'Default User', 'All Users')) {
                continue
            }
            
            $packagesPath = Join-Path $profile.FullName "AppData\Local\Packages"
            
            if (Test-Path $packagesPath) {
                Write-LogMessage "Purging packages for user: $($profile.Name)" -Level Info
                
                # Remove packages directory
                Remove-Item -Path $packagesPath -Recurse -Force -ErrorAction SilentlyContinue
                
                # Also clean publisher cache
                $publisherCache = Join-Path $profile.FullName "AppData\Local\Publishers"
                if (Test-Path $publisherCache) {
                    Remove-Item -Path $publisherCache -Recurse -Force -ErrorAction SilentlyContinue
                }
                
                Write-LogMessage "Purged packages for: $($profile.Name)" -Level Success
            }
        }
        
        Write-LogMessage "User packages purge completed" -Level Success
    }
    catch {
        Write-LogMessage "Failed to purge user packages: $_" -Level Error
        throw
    }
}

<#
.SYNOPSIS
    Rebuilds user packages.
.DESCRIPTION
    Re-registers AppX packages for all users or a specific user.
.PARAMETER Username
    Specific user to rebuild. If not specified, rebuilds for all users.
#>
function Rebuild-UserPackages {
    [CmdletBinding()]
    param(
        [Parameter()]
        [string]$Username
    )
    
    Write-LogMessage "Rebuilding user packages..." -Level Info
    
    try {
        # Get all provisioned packages (available for all users)
        $provisionedPackages = Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue
        
        if ($Username) {
            # Rebuild for specific user
            Write-LogMessage "Rebuilding packages for user: $Username" -Level Info
            
            foreach ($package in $provisionedPackages) {
                try {
                    Add-AppxPackage -Register "$env:ProgramFiles\WindowsApps\$($package.DisplayName)*\AppxManifest.xml" `
                                    -DisableDevelopmentMode -ErrorAction SilentlyContinue
                }
                catch {
                    # Silent fail - many packages may not be applicable
                }
            }
        }
        else {
            # Rebuild for all users
            Write-LogMessage "Rebuilding packages for all users" -Level Info
            
            foreach ($package in $provisionedPackages) {
                try {
                    Add-AppxPackage -Register "$env:ProgramFiles\WindowsApps\$($package.DisplayName)*\AppxManifest.xml" `
                                    -DisableDevelopmentMode -AllUsers -ErrorAction SilentlyContinue
                }
                catch {
                    # Silent fail - many packages may not be applicable
                }
            }
        }
        
        Write-LogMessage "User packages rebuild completed" -Level Success
    }
    catch {
        Write-LogMessage "Failed to rebuild user packages: $_" -Level Error
        throw
    }
}

<#
.SYNOPSIS
    Gets installed packages for a specific user.
.DESCRIPTION
    Retrieves AppX packages installed for a specific user account.
.PARAMETER Username
    Username to check. Defaults to current user.
.OUTPUTS
    Array of installed AppX packages
#>
function Get-UserInstalledPackages {
    [CmdletBinding()]
    param(
        [Parameter()]
        [string]$Username = $env:USERNAME
    )
    
    Write-LogMessage "Getting installed packages for user: $Username" -Level Info
    
    try {
        if ($Username -eq $env:USERNAME) {
            # Current user
            return Get-AppxPackage -ErrorAction Stop
        }
        else {
            # Other user - requires admin
            return Get-AppxPackage -User $Username -ErrorAction Stop
        }
    }
    catch {
        Write-LogMessage "Failed to get user packages: $_" -Level Error
        return @()
    }
}

<#
.SYNOPSIS
    Repairs user package registration.
.DESCRIPTION
    Attempts to repair package registration for packages that are installed but not working.
.PARAMETER Username
    Specific user to repair. Defaults to current user.
#>
function Repair-UserPackageRegistration {
    [CmdletBinding()]
    param(
        [Parameter()]
        [string]$Username = $env:USERNAME
    )
    
    Write-LogMessage "Repairing package registration for user: $Username" -Level Info
    
    try {
        $packages = Get-UserInstalledPackages -Username $Username
        
        foreach ($package in $packages) {
            try {
                # Re-register the package
                Add-AppxPackage -Register "$($package.InstallLocation)\AppxManifest.xml" `
                                -DisableDevelopmentMode -ErrorAction Stop
                
                Write-LogMessage "Re-registered: $($package.Name)" -Level Success
            }
            catch {
                Write-LogMessage "Failed to re-register $($package.Name): $_" -Level Warning
            }
        }
        
        Write-LogMessage "Package registration repair completed" -Level Success
    }
    catch {
        Write-LogMessage "Failed to repair package registration: $_" -Level Error
        throw
    }
}

# Export module members
Export-ModuleMember -Function @(
    'Get-UserPackagesState',
    'Purge-UserPackages',
    'Rebuild-UserPackages',
    'Get-UserInstalledPackages',
    'Repair-UserPackageRegistration'
)
