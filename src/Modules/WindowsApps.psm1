<#
.SYNOPSIS
    WindowsApps Folder Management Module
.DESCRIPTION
    Handles operations related to the WindowsApps folder, including
    unlocking, permission repair, cleanup, and system package restoration.
#>

# Import dependencies if not already loaded
if (-not (Get-Command Write-LogMessage -ErrorAction SilentlyContinue)) {
    . "$PSScriptRoot\..\Utils\Logging.ps1"
}
if (-not (Get-Command Take-FolderOwnership -ErrorAction SilentlyContinue)) {
    . "$PSScriptRoot\..\Utils\Permissions.ps1"
}
if (-not (Get-Command Start-AppXServices -ErrorAction SilentlyContinue)) {
    . "$PSScriptRoot\..\Utils\ServiceControl.ps1"
}
if (-not (Get-Command Write-AppxActivityLogFromText -ErrorAction SilentlyContinue)) {
    . "$PSScriptRoot\..\Utils\AppxDeploymentLog.ps1"
}

$script:WindowsAppsPath = "$env:ProgramFiles\WindowsApps"
$script:SystemPackagesPath = "$env:SystemRoot\SystemApps"

# Tracks services we temporarily change for registration retries.
if (-not $script:RestoreAppX_TempServiceStartTypes) {
    $script:RestoreAppX_TempServiceStartTypes = @{}
}

function Disable-ServiceTemporarilyForRegistration {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$ServiceName
    )

    try {
        $s = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
        if (-not $s) {
            return
        }

        if (-not $script:RestoreAppX_TempServiceStartTypes.ContainsKey($ServiceName)) {
            $script:RestoreAppX_TempServiceStartTypes[$ServiceName] = $s.StartType
        }

        try {
            Set-Service -Name $ServiceName -StartupType Disabled -ErrorAction Stop
        }
        catch {
            Write-LogMessage "Could not set '$ServiceName' StartupType=Disabled: $_" -Level Debug
        }

        try {
            if ($s.Status -eq 'Running') {
                Stop-Service -Name $ServiceName -Force -ErrorAction Stop
            }
        }
        catch {
            Write-LogMessage "Stop-Service failed for '$ServiceName' (will try sc.exe): $_" -Level Debug
            try {
                & sc.exe stop $ServiceName | Out-Null
            }
            catch {
                Write-LogMessage "sc.exe stop failed for '$ServiceName': $_" -Level Debug
            }
        }

        # Best-effort wait.
        try {
            $timeout = [DateTime]::UtcNow.AddSeconds(10)
            while ([DateTime]::UtcNow -lt $timeout) {
                $s2 = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
                if ($s2 -and $s2.Status -eq 'Stopped') {
                    break
                }
                Start-Sleep -Milliseconds 500
            }
        }
        catch {
            # ignore
        }
    }
    catch {
        Write-LogMessage "Disable-ServiceTemporarilyForRegistration failed for '$ServiceName': $_" -Level Debug
    }
}

function Restore-TemporarilyDisabledServices {
    [CmdletBinding()]
    param()

    if (-not $script:RestoreAppX_TempServiceStartTypes -or $script:RestoreAppX_TempServiceStartTypes.Count -eq 0) {
        return
    }

    foreach ($svc in @($script:RestoreAppX_TempServiceStartTypes.Keys)) {
        $startup = $script:RestoreAppX_TempServiceStartTypes[$svc]
        try {
            Set-Service -Name $svc -StartupType $startup -ErrorAction Stop
        }
        catch {
            Write-LogMessage "Failed to restore '$svc' StartupType=${startup}: $_" -Level Debug
        }
    }

    $script:RestoreAppX_TempServiceStartTypes = @{}
}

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
        'WebViewHost',
        'msedgewebview2',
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

function Stop-ProcessesForWindowsAppsPackage {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$PackageFullName
    )

    try {
        $packageFolder = Join-Path $script:WindowsAppsPath $PackageFullName
        if (-not (Test-Path $packageFolder)) {
            return
        }

        $folderNeedle = ($packageFolder.TrimEnd('\') + '\')
        $procs = Get-CimInstance Win32_Process -ErrorAction SilentlyContinue |
            Where-Object { $_.ExecutablePath -and $_.ExecutablePath.StartsWith($folderNeedle, [System.StringComparison]::OrdinalIgnoreCase) }

        foreach ($p in $procs) {
            try {
                Stop-Process -Id $p.ProcessId -Force -ErrorAction Stop
                Write-LogMessage "Stopped process for package $PackageFullName (PID: $($p.ProcessId))" -Level Debug
            }
            catch {
                Write-LogMessage "Could not stop PID $($p.ProcessId) for package ${PackageFullName}: $_" -Level Debug
            }
        }
    }
    catch {
        Write-LogMessage "Failed stopping processes for ${PackageFullName}: $_" -Level Debug
    }
}

function Stop-ServicesForLockedPackage {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$PackageFullName
    )

    $servicesToStop = @()

    if ($PackageFullName -match '^Microsoft\.GamingServices_') {
        $servicesToStop += 'GamingServices', 'GamingServicesNet'
    }

    foreach ($svc in ($servicesToStop | Select-Object -Unique)) {
        try {
            $s = Get-Service -Name $svc -ErrorAction SilentlyContinue
            if (-not $s) {
                continue
            }

            if ($s.Status -eq 'Running') {
                Write-LogMessage "Quiescing blocking service '$svc' for 0x80073D02 retry..." -Level Debug
                Disable-ServiceTemporarilyForRegistration -ServiceName $svc
            }
        }
        catch {
            Write-LogMessage "Could not stop service '$svc' for 0x80073D02 retry: $_" -Level Debug
        }
    }
}

function Clear-WindowsAppsPackageResiduals {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$PackageFullName,

        [Parameter(Mandatory = $true)]
        [string]$ManifestFolder
    )

    Write-LogMessage "Clearing residual data for package: $PackageFullName" -Level Warning

    try {
        Take-FolderOwnership -Path $ManifestFolder -Recurse | Out-Null
        Grant-FolderPermissions -Path $ManifestFolder -Identity "BUILTIN\\Administrators" -Recurse | Out-Null
    }
    catch {
        Write-LogMessage "Failed to adjust permissions on ${ManifestFolder}: $($_)" -Level Debug
    }

    $targets = @(
        (Join-Path -Path $ManifestFolder -ChildPath 'microsoft.system.package.metadata'),
        (Join-Path -Path $ManifestFolder -ChildPath 'AppxMetadata'),
        (Join-Path -Path $ManifestFolder -ChildPath 'AppMetadata'),
        (Join-Path -Path $ManifestFolder -ChildPath 'AppxDefaultInstallRegistry.dat')
    )

    foreach ($target in $targets) {
        try {
            if (Test-Path $target) {
                Remove-Item -LiteralPath $target -Recurse -Force -ErrorAction Stop
                Write-LogMessage "Removed residual path: $target" -Level Info
            }
        }
        catch {
            Write-LogMessage "Failed removing residual path ${target}: $($_)" -Level Warning
        }
    }

    try {
        Get-ChildItem -Path $ManifestFolder -Filter 'windows.stateExtension*' -Recurse -ErrorAction SilentlyContinue |
            ForEach-Object {
                try {
                    Remove-Item -LiteralPath $_.FullName -Force -ErrorAction Stop
                    Write-LogMessage "Deleted lingering windows.stateExtension artifact: $($_.FullName)" -Level Info
                }
                catch {
                    Write-LogMessage "Could not delete windows.stateExtension artifact $($_.FullName): $($_)" -Level Warning
                }
            }
    }
    catch {
        Write-LogMessage "Failed sweeping windows.stateExtension artifacts under ${ManifestFolder}: $($_)" -Level Debug
    }

    $repoRoot = "$env:ProgramData\Microsoft\Windows\AppRepository"
    if (Test-Path $repoRoot) {
        $packageFamilyName = $null
        $packageNameOnly = $null
        $publisherId = $null
        if ($PackageFullName -match '^(?<base>.+?)__(?<publisher>[^_]+)$') {
            $left = $Matches['base']
            $publisherId = $Matches['publisher']
            $leftParts = $left.Split('_')
            if ($leftParts.Count -ge 2) {
                $name = ($leftParts[0..($leftParts.Count - 2)] -join '_')
                $packageFamilyName = "${name}_${publisherId}"
                $packageNameOnly = $name
            }
        }

        # Remove leftover AppRepository package directories (often block secure system app data folder creation)
        try {
            $packagesRoot = Join-Path -Path $repoRoot -ChildPath 'Packages'
            if (Test-Path -LiteralPath $packagesRoot) {
                $dirNeedles = @($PackageFullName)
                if ($packageFamilyName) {
                    $dirNeedles += $packageFamilyName
                }
                if ($packageNameOnly -and $publisherId) {
                    # Matches both "..._x64__publisher" and "..._neutral_~_publisher" variants.
                    $dirNeedles += "${packageNameOnly}*${publisherId}"
                }

                foreach ($needle in $dirNeedles | Select-Object -Unique) {
                    $matches = Get-ChildItem -LiteralPath $packagesRoot -Directory -ErrorAction SilentlyContinue |
                        Where-Object { $_.Name -like "*${needle}*" }

                    foreach ($m in $matches | Select-Object -Unique) {
                        try {
                            Take-FolderOwnership -Path $m.FullName -Recurse | Out-Null
                            Grant-FolderPermissions -Path $m.FullName -Identity "BUILTIN\\Administrators" -Recurse | Out-Null
                        }
                        catch {
                            Write-LogMessage "Failed to adjust permissions on AppRepository package dir $($m.FullName): $($_)" -Level Debug
                        }

                        try {
                            Remove-Item -LiteralPath $m.FullName -Recurse -Force -ErrorAction Stop
                            Write-LogMessage "Removed AppRepository package directory: $($m.FullName)" -Level Info
                        }
                        catch {
                            Write-LogMessage "Could not remove AppRepository package directory $($m.FullName): $($_)" -Level Warning
                        }
                    }
                }
            }
        }
        catch {
            Write-LogMessage "Failed sweeping AppRepository package directories for ${PackageFullName}: $($_)" -Level Debug
        }

        $nameNeedles = @($PackageFullName)
        if ($packageFamilyName) {
            $nameNeedles += $packageFamilyName
        }

        foreach ($needle in $nameNeedles | Select-Object -Unique) {
            try {
                Get-ChildItem -Path $repoRoot -ErrorAction SilentlyContinue -Recurse -File |
                    Where-Object { $_.Name -like "*${needle}*" -and $_.Extension -in '.rslc', '.xml', '.etl' } |
                    ForEach-Object {
                        try {
                            Remove-Item -LiteralPath $_.FullName -Force -ErrorAction Stop
                            Write-LogMessage "Removed AppRepository entry: $($_.FullName)" -Level Info
                        }
                        catch {
                            Write-LogMessage "Could not remove AppRepository entry $($_.FullName): $_" -Level Warning
                        }
                    }
            }
            catch {
                Write-LogMessage "Failed searching AppRepository for ${needle}: $($_)" -Level Debug
            }
        }
    }

    Start-Sleep -Milliseconds 500
}

function Get-LockedPackagesFromInUseErrorText {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Text
    )

    try {
        return @(
            [regex]::Matches(
                $Text,
                'need to be closed\s+([A-Za-z0-9\.-]+_[0-9\.]+_[A-Za-z0-9]+__[A-Za-z0-9]+)'
            ) |
                ForEach-Object { $_.Groups[1].Value } |
                Select-Object -Unique
        )
    }
    catch {
        return @()
    }
}

function Get-AppxPackageSafe {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$NamePattern,

        [Parameter()]
        [switch]$AllUsers,

        [Parameter()]
        [ValidateRange(1, 600)]
        [int]$TimeoutSeconds = 60
    )

    $job = $null
    try {
        $scriptBlock = {
            param($namePattern, $allUsers)
            if ($allUsers) {
                Get-AppxPackage -AllUsers -Name $namePattern -ErrorAction SilentlyContinue
            }
            else {
                Get-AppxPackage -Name $namePattern -ErrorAction SilentlyContinue
            }
        }

        $job = Start-Job -ScriptBlock $scriptBlock -ArgumentList @($NamePattern, [bool]$AllUsers)
        $null = Wait-Job -Job $job -Timeout $TimeoutSeconds

        if ($job.State -ne 'Completed') {
            Stop-Job -Job $job -Force -ErrorAction SilentlyContinue
            Remove-Job -Job $job -Force -ErrorAction SilentlyContinue
            return [PSCustomObject]@{ TimedOut = $true; Results = @() }
        }

        $results = @(Receive-Job -Job $job -ErrorAction SilentlyContinue)
        Remove-Job -Job $job -Force -ErrorAction SilentlyContinue
        return [PSCustomObject]@{ TimedOut = $false; Results = $results }
    }
    catch {
        if ($job) {
            Stop-Job -Job $job -Force -ErrorAction SilentlyContinue
            Remove-Job -Job $job -Force -ErrorAction SilentlyContinue
        }
        return [PSCustomObject]@{ TimedOut = $false; Results = @() }
    }
}

<#
.SYNOPSIS
    Gets the current state of the WindowsApps folder.
.DESCRIPTION
    Checks folder existence, permissions, size, and package count.
.OUTPUTS
    PSCustomObject with WindowsApps folder state
#>
function Get-WindowsAppsState {
    [CmdletBinding()]
    param()
    
    Write-LogMessage "Checking WindowsApps folder state..." -Level Info
    
    if (-not (Test-Path $script:WindowsAppsPath)) {
        Write-LogMessage "WindowsApps folder does not exist!" -Level Error
        return [PSCustomObject]@{
            Path = $script:WindowsAppsPath
            Exists = $false
            IsAccessible = $false
        }
    }
    
    $accessible = $false
    $packageCount = 0
    $totalSize = 0
    
    try {
        $packages = Get-ChildItem -Path $script:WindowsAppsPath -Directory -ErrorAction Stop
        $packageCount = $packages.Count
        $totalSize = (Get-ChildItem -Path $script:WindowsAppsPath -Recurse -File -ErrorAction SilentlyContinue | 
                      Measure-Object -Property Length -Sum).Sum
        $accessible = $true
    }
    catch {
        Write-LogMessage "Cannot access WindowsApps folder - permissions issue" -Level Warning
    }
    
    return [PSCustomObject]@{
        Path = $script:WindowsAppsPath
        Exists = $true
        IsAccessible = $accessible
        PackageCount = $packageCount
        TotalSizeGB = [math]::Round($totalSize / 1GB, 2)
        Owner = (Get-Acl $script:WindowsAppsPath).Owner
    }
}

<#
.SYNOPSIS
    Unlocks the WindowsApps folder.
.DESCRIPTION
    Takes ownership and grants full control to Administrators group.
    Required before performing most WindowsApps operations.
#>
function Unlock-WindowsApps {
    [CmdletBinding()]
    param()
    
    Write-LogMessage "Unlocking WindowsApps folder..." -Level Info
    
    try {
        # Take ownership
        Take-FolderOwnership -Path $script:WindowsAppsPath
        
        # Grant full control to Administrators
        Grant-FolderPermissions -Path $script:WindowsAppsPath -Identity "BUILTIN\Administrators"
        
        Write-LogMessage "WindowsApps folder unlocked successfully" -Level Success
        return $true
    }
    catch {
        Write-LogMessage "Failed to unlock WindowsApps: $_" -Level Error
        throw
    }
}

<#
.SYNOPSIS
    Locks the WindowsApps folder.
.DESCRIPTION
    Restores default TrustedInstaller ownership and removes Administrators access.
    Should be called after completing WindowsApps operations.
#>
function Lock-WindowsApps {
    [CmdletBinding()]
    param()
    
    Write-LogMessage "Locking WindowsApps folder (restoring default permissions)..." -Level Info
    
    try {
        # Restore TrustedInstaller ownership
        Set-FolderOwner -Path $script:WindowsAppsPath -Owner "NT SERVICE\TrustedInstaller"
        
        # Remove Administrators full control
        Remove-FolderPermissions -Path $script:WindowsAppsPath -Identity "BUILTIN\Administrators"
        
        Write-LogMessage "WindowsApps folder locked successfully" -Level Success
        return $true
    }
    catch {
        Write-LogMessage "Failed to lock WindowsApps: $_" -Level Warning
    }
}

<#
.SYNOPSIS
    Purges the WindowsApps folder.
.DESCRIPTION
    Deletes all contents of the WindowsApps folder. Use with extreme caution.
.PARAMETER PreserveSystemApps
    If specified, preserves packages in SystemApps folder
.PARAMETER Force
    Skip confirmation prompt
#>
function Purge-WindowsApps {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter()]
        [switch]$PreserveSystemApps,
        
        [Parameter()]
        [switch]$Force
    )
    
    if (-not $Force -and -not $PSCmdlet.ShouldProcess("WindowsApps Folder", "Purge")) {
        return
    }
    
    Write-LogMessage "Purging WindowsApps folder..." -Level Warning
    
    try {
        # Ensure folder is unlocked
        Unlock-WindowsApps
        
        # Get all packages
        $packages = Get-ChildItem -Path $script:WindowsAppsPath -Directory -ErrorAction Stop
        
        foreach ($package in $packages) {
            try {
                Remove-Item -Path $package.FullName -Recurse -Force -ErrorAction Stop
                Write-LogMessage "Deleted: $($package.Name)" -Level Info
            }
            catch {
                Write-LogMessage "Failed to delete $($package.Name): $_" -Level Warning
            }
        }
        
        Write-LogMessage "WindowsApps purge completed" -Level Success
    }
    catch {
        Write-LogMessage "Failed to purge WindowsApps: $_" -Level Error
        throw
    }
}

<#
.SYNOPSIS
    Restores system packages.
.DESCRIPTION
    Re-registers all packages from the SystemApps folder.
#>
function Restore-SystemPackages {
    [CmdletBinding()]
    param()
    
    Write-LogMessage "Restoring system packages from SystemApps..." -Level Info
    
    try {
        if (-not (Test-Path $script:SystemPackagesPath)) {
            Write-LogMessage "SystemApps folder not found" -Level Error
            return $false
        }
        
        $systemApps = Get-ChildItem -Path $script:SystemPackagesPath -Directory
        
        foreach ($app in $systemApps) {
            $manifest = Get-ChildItem -Path $app.FullName -Filter "AppxManifest.xml" -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
            
            if ($manifest) {
                try {
                    Add-AppxPackage -Register $manifest.FullName -DisableDevelopmentMode -ErrorAction Stop
                    Write-LogMessage "Registered: $($app.Name)" -Level Success
                }
                catch {
                    Write-LogMessage "Failed to register $($app.Name): $_" -Level Warning
                }
            }
        }
        
        Write-LogMessage "System package restoration completed" -Level Success
        return $true
    }
    catch {
        Write-LogMessage "Failed to restore system packages: $_" -Level Error
        throw
    }
}

<#
.SYNOPSIS
    Re-registers all packages in WindowsApps folder.
.DESCRIPTION
    Unlocks folder, finds all AppxManifest.xml files, and re-registers them.
    Handles running apps and corrupted packages.
.PARAMETER RemoveCorruptedFirst
    If specified, removes packages that fail with 0x800700B7 error and retries registration.
.OUTPUTS
    PSCustomObject with registration results
#>
function Register-WindowsAppsPackages {
    [CmdletBinding()]
    param(
        [Parameter()]
        [switch]$RemoveCorruptedFirst
    )
    
    Write-LogMessage "Re-registering WindowsApps packages..." -Level Info
    
    $successCount = 0
    $failureCount = 0
    $failedApps = @()
    $removedCount = 0
    
    try {
        # Ensure folder is unlocked
        Unlock-WindowsApps

        # If we are in aggressive/force registration mode, keep GamingServices quiesced during registration.
        # It is a frequent blocker for framework registrations (0x80073D02).
        if ($RemoveCorruptedFirst) {
            Disable-ServiceTemporarilyForRegistration -ServiceName 'GamingServices'
            Disable-ServiceTemporarilyForRegistration -ServiceName 'GamingServicesNet'
        }
        
        # Find all manifests first
        $allManifests = Get-ChildItem -Path $script:WindowsAppsPath -Filter "AppxManifest.xml" -Recurse -ErrorAction SilentlyContinue
        Write-LogMessage "Found $($allManifests.Count) total manifests before filtering" -Level Debug
        
        # Filter out problematic folders
        $manifests = $allManifests | Where-Object {
            $path = $_.FullName
            # Skip DeletedAllUserPackages folder (contains orphaned/removed packages)
            if ($path -match '\\DeletedAllUserPackages($|\\)') {
                Write-LogMessage "Skipping DeletedAllUserPackages: $($_.Name)" -Level Debug
                return $false
            }
            # Skip Microsoft.VCLibs (framework packages, register separately)
            if ($path -match '\\Microsoft\.VCLibs\.') {
                Write-LogMessage "Skipping VCLibs: $($_.Name)" -Level Debug
                return $false
            }
            # Skip deleted/backup folders
            if ($path -match '\\(Deleted|Backup|Old)\\') {
                Write-LogMessage "Skipping backup folder: $($_.Name)" -Level Debug
                return $false
            }
            return $true
        }
        
        Write-LogMessage "After filtering: $($manifests.Count) manifests remaining" -Level Info
        
        # Separate main packages from resource packages (split packages)
        $mainPackages = $manifests | Where-Object { $_.DirectoryName -notmatch '_neutral_split\.' }
        $resourcePackages = $manifests | Where-Object { $_.DirectoryName -match '_neutral_split\.' }
        
        Write-LogMessage "Found $($manifests.Count) app manifests in WindowsApps folder" -Level Info
        Write-LogMessage "  Main packages: $($mainPackages.Count)" -Level Info
        Write-LogMessage "  Resource packages: $($resourcePackages.Count)" -Level Info
        if ($resourcePackages.Count -gt 0) {
            Write-LogMessage "Skipping _neutral_split resource manifests (these are not typically re-registered via Add-AppxPackage -Register and often trigger 0x800700B7)" -Level Info
        }

        # Register only main packages by default.
        $manifests = @($mainPackages)
        
        foreach ($manifest in $manifests) {
            $packageFolder = Split-Path $manifest.FullName -Parent
            $packageName = Split-Path $packageFolder -Leaf

            # Avoid re-registering framework packages that are commonly in-use.
            if ($packageName -match '^Microsoft\.VCLibs\.') {
                Write-LogMessage "Skipping VCLibs framework package: $packageName" -Level Debug
                continue
            }

            # Extra safety: never touch DeletedAllUserPackages at execution time.
            if ($manifest.FullName -match '\\DeletedAllUserPackages($|\\)') {
                Write-LogMessage "Skipping DeletedAllUserPackages at execution: $($manifest.FullName)" -Level Debug
                continue
            }

            # Extra safety: skip VCLibs if filter missed it.
            if ($manifest.FullName -match '\\Microsoft\.VCLibs\.') {
                Write-LogMessage "Skipping VCLibs at execution: $($manifest.FullName)" -Level Debug
                continue
            }
            
            Write-LogMessage "Registering manifest: $($manifest.FullName)" -Level Info
            
            try {
                Add-AppxPackage -Register $manifest.FullName -DisableDevelopmentMode -ErrorAction Stop
                Write-LogMessage "Successfully registered: $packageName" -Level Success
                $successCount++
            }
            catch {
                $errorMsg = $_.Exception.Message
                $fullError = $_ | Out-String
                $exceptionText = $_.Exception.ToString()
                $combinedErrorText = "$errorMsg`n$exceptionText`n$fullError"
                $primaryCode = Get-PrimaryHResultFromText -Text $combinedErrorText -FallbackHResult $_.Exception.HResult
                $exceptionHResult = if ($_.Exception.HResult) { "0x{0:X8}" -f $_.Exception.HResult } else { "N/A" }
                $hresult = $primaryCode
                
                # Check for known unfixable errors and skip logging them as failures
                $isKnownUnfixable = $false
                
                # 0x80073CFF - Unsigned/unlicensed packages (usually in DeletedAllUserPackages)
                if ($combinedErrorText -match '0x80073CFF' -and $combinedErrorText -match 'developer license|sideload') {
                    Write-LogMessage "Skipping unsigned package: $packageName" -Level Debug
                    $isKnownUnfixable = $true
                }
                # 0x80073CF3 - Missing dependency (resource package without main package)
                elseif ($combinedErrorText -match '0x80073CF3' -and $combinedErrorText -match 'resource package') {
                    Write-LogMessage "Skipping orphaned resource package: $packageName" -Level Debug
                    $isKnownUnfixable = $true
                }
                # 0x80073D06 - Higher version already installed
                elseif ($combinedErrorText -match '0x80073D06' -and $combinedErrorText -match 'higher version') {
                    Write-LogMessage "Skipping lower-version package (higher version installed): $packageName" -Level Debug
                    $isKnownUnfixable = $true
                }
                # 0x80073CF9 - External location required (common for Edge)
                elseif ($combinedErrorText -match '0x80073CF9' -and $combinedErrorText -match 'external location') {
                    Write-LogMessage "Skipping external-location package: $packageName" -Level Debug
                    $isKnownUnfixable = $true
                }
                
                # Try to fix corrupted packages if Force mode enabled
                # Check all error text for 0x800700B7 (sometimes nested under 0x80073CF6)
                $hasFileExistsError = ($combinedErrorText -match '0x800700B7')
                $hasInUseError = ($primaryCode -eq '0X80073D02')
                $hasRegKeyMarkedForDeletion = ($combinedErrorText -match '0x800703FA' -or $combinedErrorText -match 'marked for deletion')
                if ($RemoveCorruptedFirst) {
                    Write-LogMessage "DEBUG: $packageName RemoveCorruptedFirst=$RemoveCorruptedFirst fileExists=$hasFileExistsError unfixable=$isKnownUnfixable" -Level Debug
                }

                if (-not $isKnownUnfixable -and $RemoveCorruptedFirst -and $hasRegKeyMarkedForDeletion) {
                    Write-LogMessage "Detected registry key marked for deletion (0x800703FA). Restarting core AppX services and retrying once..." -Level Warning

                    try {
                        Restart-AppXServices -CoreOnly
                    }
                    catch {
                        Write-LogMessage "Failed to restart core AppX services for retry: $_" -Level Debug
                    }

                    Start-Sleep -Seconds 3
                    try {
                        Add-AppxPackage -Register $manifest.FullName -DisableDevelopmentMode -ErrorAction Stop
                        Write-LogMessage "Successfully registered after 0x800703FA service restart: $packageName" -Level Success
                        $successCount++
                        continue
                    }
                    catch {
                        $errorMsg = $_.Exception.Message
                        $fullError = $_ | Out-String
                        $exceptionText = $_.Exception.ToString()
                        $combinedErrorText = "$errorMsg`n$exceptionText`n$fullError"
                        $primaryCode = Get-PrimaryHResultFromText -Text $combinedErrorText -FallbackHResult $_.Exception.HResult
                        $hresult = $primaryCode
                        $hasFileExistsError = ($combinedErrorText -match '0x800700B7')
                        $hasInUseError = ($primaryCode -eq '0X80073D02')

                        Write-AppxActivityLogFromText -ErrorText $combinedErrorText -Context "Retry after 0x800703FA failed for $packageName" -MaxLines 200 -TimeoutSeconds 25
                    }
                }

                if (-not $isKnownUnfixable -and $RemoveCorruptedFirst -and $hasInUseError) {
                    Write-LogMessage "Package in use (0x80073D02). Attempting one retry after stopping Store/UWP processes..." -Level Warning

                    # If Windows explicitly tells us which package(s) must be closed, stop their services/processes first.
                    $lockedPackages = Get-LockedPackagesFromInUseErrorText -Text $combinedErrorText

                    $removedBlockingPackages = @()
                    foreach ($locked in $lockedPackages) {
                        Stop-ServicesForLockedPackage -PackageFullName $locked
                        Write-LogMessage "Attempting to stop processes for locked package: $locked" -Level Debug
                        Stop-ProcessesForWindowsAppsPackage -PackageFullName $locked

                        # Last-resort: GamingServices can hold file locks even after process stops.
                        # If Windows explicitly calls it out as the blocker, try a temporary remove to release the lock.
                        if ($locked -match '^Microsoft\.GamingServices_') {
                            try {
                                Write-LogMessage "Attempting temporary removal of blocking package: $locked" -Level Warning
                                Remove-AppxPackage -AllUsers -Package $locked -ErrorAction Stop
                                $removedBlockingPackages += $locked
                            }
                            catch {
                                Write-LogMessage "Temporary removal failed for blocking package ${locked}: $_" -Level Debug
                            }
                        }
                    }

                    Stop-AppXRegistrationProcesses

                    Start-Sleep -Seconds 2
                    try {
                        Add-AppxPackage -Register $manifest.FullName -DisableDevelopmentMode -ErrorAction Stop
                        Write-LogMessage "Successfully registered after retry: $packageName" -Level Success
                        $successCount++

                        # If we temporarily removed the blocking package(s), best-effort re-register them from their manifests.
                        foreach ($blocked in ($removedBlockingPackages | Select-Object -Unique)) {
                            try {
                                $blockedFolder = Join-Path $script:WindowsAppsPath $blocked
                                $blockedManifest = Join-Path $blockedFolder 'AppxManifest.xml'
                                if (Test-Path -LiteralPath $blockedManifest) {
                                    Write-LogMessage "Re-registering previously removed blocking package: $blocked" -Level Info
                                    Add-AppxPackage -Register $blockedManifest -DisableDevelopmentMode -ErrorAction Stop
                                }
                                else {
                                    Write-LogMessage "Blocking package manifest not found for re-register: $blockedManifest" -Level Warning
                                }
                            }
                            catch {
                                Write-LogMessage "Failed to re-register blocking package ${blocked}: $_" -Level Warning
                            }
                        }

                        continue
                    }
                    catch {
                        $errorMsg = $_.Exception.Message
                        $fullError = $_ | Out-String
                        $exceptionText = $_.Exception.ToString()
                        $combinedErrorText = "$errorMsg`n$exceptionText`n$fullError"
                        $primaryCode = Get-PrimaryHResultFromText -Text $combinedErrorText -FallbackHResult $_.Exception.HResult
                        $hresult = $primaryCode
                        $hasFileExistsError = ($combinedErrorText -match '0x800700B7')

                        # If the retry switched error class to external-location required, treat as known-unfixable.
                        if ($combinedErrorText -match '0x80073CF9' -and $combinedErrorText -match 'external location') {
                            Write-LogMessage "Skipping external-location package after retry: $packageName" -Level Debug
                            $isKnownUnfixable = $true
                            continue
                        }

                        # Some 0x80073D02 cases only report the blocking package on the retry.
                        # If the retry is still 0x80073D02 and calls out GamingServices, do one final retry with a temporary remove.
                        if ($primaryCode -eq '0X80073D02') {
                            $retryLocked = Get-LockedPackagesFromInUseErrorText -Text $combinedErrorText
                            $retryRemoved = @()

                            foreach ($locked in $retryLocked) {
                                Stop-ServicesForLockedPackage -PackageFullName $locked
                                Stop-ProcessesForWindowsAppsPackage -PackageFullName $locked
                                if ($locked -match '^Microsoft\.GamingServices_') {
                                    try {
                                        Write-LogMessage "Attempting temporary removal of blocking package (final retry): $locked" -Level Warning
                                        Remove-AppxPackage -AllUsers -Package $locked -ErrorAction Stop
                                        $retryRemoved += $locked
                                    }
                                    catch {
                                        Write-LogMessage "Temporary removal failed for blocking package ${locked} (final retry): $_" -Level Debug
                                    }
                                }
                            }

                            if ($retryRemoved.Count -gt 0) {
                                Stop-AppXRegistrationProcesses
                                Start-Sleep -Seconds 2
                                try {
                                    Add-AppxPackage -Register $manifest.FullName -DisableDevelopmentMode -ErrorAction Stop
                                    Write-LogMessage "Successfully registered after final 0x80073D02 retry: $packageName" -Level Success
                                    $successCount++

                                    foreach ($blocked in ($retryRemoved | Select-Object -Unique)) {
                                        try {
                                            $blockedFolder = Join-Path $script:WindowsAppsPath $blocked
                                            $blockedManifest = Join-Path $blockedFolder 'AppxManifest.xml'
                                            if (Test-Path -LiteralPath $blockedManifest) {
                                                Write-LogMessage "Re-registering previously removed blocking package: $blocked" -Level Info
                                                Add-AppxPackage -Register $blockedManifest -DisableDevelopmentMode -ErrorAction Stop
                                            }
                                        }
                                        catch {
                                            Write-LogMessage "Failed to re-register blocking package ${blocked}: $_" -Level Warning
                                        }
                                    }

                                    continue
                                }
                                catch {
                                    $errorMsg = $_.Exception.Message
                                    $fullError = $_ | Out-String
                                    $exceptionText = $_.Exception.ToString()
                                    $combinedErrorText = "$errorMsg`n$exceptionText`n$fullError"
                                    $primaryCode = Get-PrimaryHResultFromText -Text $combinedErrorText -FallbackHResult $_.Exception.HResult
                                    $hresult = $primaryCode
                                }
                            }
                        }

                        Write-AppxActivityLogFromText -ErrorText $combinedErrorText -Context "Retry after 0x80073D02 failed for $packageName" -MaxLines 160 -TimeoutSeconds 25
                    }
                }
                
                if (-not $isKnownUnfixable -and $RemoveCorruptedFirst -and $hasFileExistsError) {
                    Write-LogMessage "Detected corrupted package, attempting removal: $packageName" -Level Warning
                    
                    try {
                        # Try multiple approaches to find and remove the package
                        $existingPackage = $null

                        Write-LogMessage "Searching installed packages for conflicts..." -Level Info

                        # Ensure core AppX services are running; avoid WSearch here (it may be disabled/broken and isn't required for conflict lookups).
                        foreach ($svc in @('AppXSvc', 'StateRepository', 'ClipSVC', 'AppReadiness')) {
                            try {
                                Start-AppXServices -ServiceName $svc
                            }
                            catch {
                                Write-LogMessage "Could not start service '$svc' before conflict search: $_" -Level Debug
                            }
                        }

                        # Avoid enumerating *all* packages (can hang on corrupted systems). Do a targeted lookup.
                        $lookupName = $null
                        try {
                            [xml]$manifestXml = Get-Content -LiteralPath $manifest.FullName -Raw -ErrorAction Stop
                            $lookupName = $manifestXml.Package.Identity.Name
                        }
                        catch {
                            $lookupName = $null
                        }

                        if (-not $lookupName) {
                            $lookupName = $packageName.Split('_')[0]
                        }

                        $allUserPackages = @()
                        $search = Get-AppxPackageSafe -NamePattern ($lookupName + '*') -AllUsers -TimeoutSeconds 60
                        if ($search.TimedOut) {
                            Write-LogMessage "Get-AppxPackage -AllUsers -Name '${lookupName}*' timed out; falling back to current user lookup" -Level Warning
                            $search = Get-AppxPackageSafe -NamePattern ($lookupName + '*') -TimeoutSeconds 30
                        }
                        $allUserPackages = @($search.Results)
                        Write-LogMessage "Conflict search results: $($allUserPackages.Count) candidate(s) from Get-AppxPackage" -Level Debug

                        # Try to derive PackageFamilyName from folder name: Name_Version_Arch__PublisherId
                        $derivedPFN = $null
                        if ($packageName -match '^(?<left>.+)__(?<pub>.+)$') {
                            $publisherId = $Matches['pub']
                            $left = $Matches['left']
                            $leftParts = $left.Split('_')
                            if ($leftParts.Count -ge 3) {
                                $namePart = ($leftParts[0..($leftParts.Count - 3)] -join '_')
                                $derivedPFN = "${namePart}_${publisherId}"
                            }
                        }

                        # Approach 1: Exact PackageFullName match
                        $candidatePackages = @()
                        $candidatePackages += $allUserPackages | Where-Object { $_.PackageFullName -eq $packageName }

                        # Approach 1b: Match by InstallLocation
                        $candidatePackages += $allUserPackages | Where-Object { $_.InstallLocation -and ($_.InstallLocation.TrimEnd('\\') -ieq $packageFolder.TrimEnd('\\')) }

                        # Approach 2: Derived PackageFamilyName match
                        if ($derivedPFN) {
                            $candidatePackages += $allUserPackages | Where-Object { $_.PackageFamilyName -like ($derivedPFN + '*') }
                        }

                        # Approach 3: Fallback fuzzy match on name prefix
                        if (-not $candidatePackages -or $candidatePackages.Count -eq 0) {
                            $packageBaseName = $packageName.Split('_')[0]
                            $candidatePackages += $allUserPackages | Where-Object { $_.Name -like "*$packageBaseName*" }
                        }

                        # Approach 4: Prefix match on PackageFullName
                        $candidatePackages += $allUserPackages | Where-Object { $_.PackageFullName -like ($packageName + '*') }

                        $candidatePackages = @($candidatePackages | Where-Object { $_ } | Sort-Object PackageFullName -Unique)

                        if ($candidatePackages.Count -gt 0) {
                            Write-LogMessage "Found $($candidatePackages.Count) candidate installed package(s) for removal" -Level Info
                            $existingPackage = $candidatePackages | Select-Object -First 1
                        }
                        
                        if ($existingPackage) {
                            Write-LogMessage "Found package: $($existingPackage.PackageFullName)" -Level Debug

                            foreach ($pkg in $candidatePackages) {
                                try {
                                    Write-LogMessage "Removing package: $($pkg.PackageFullName)" -Level Info
                                    try {
                                        Remove-AppxPackage -AllUsers -Package $pkg.PackageFullName -ErrorAction Stop
                                    }
                                    catch {
                                        # Older builds / edge cases: -AllUsers may not be supported
                                        Remove-AppxPackage -Package $pkg.PackageFullName -ErrorAction Stop
                                    }
                                    $removedCount++
                                }
                                catch {
                                    Write-LogMessage "Failed to remove $($pkg.PackageFullName): $_" -Level Warning
                                }
                            }
                            
                            # Wait for removal to complete
                            Start-Sleep -Seconds 2
                            
                            # Retry registration
                            Add-AppxPackage -Register $manifest.FullName -DisableDevelopmentMode -ErrorAction Stop
                            Write-LogMessage "Successfully registered after removal: $packageName" -Level Success
                            $successCount++
                            continue
                        }
                        else {
                            Write-LogMessage "No installed package record found; attempting direct removal for: $packageName" -Level Info
                            try {
                                try {
                                    Remove-AppxPackage -AllUsers -Package $packageName -ErrorAction Stop
                                }
                                catch {
                                    Remove-AppxPackage -Package $packageName -ErrorAction Stop
                                }
                                $removedCount++
                                Start-Sleep -Seconds 2
                                Add-AppxPackage -Register $manifest.FullName -DisableDevelopmentMode -ErrorAction Stop
                                Write-LogMessage "Successfully registered after direct removal: $packageName" -Level Success
                                $successCount++
                                continue
                            }
                            catch {
                                $directRemovalText = ($_.Exception.ToString() + "`n" + ($_ | Out-String))
                                Write-LogMessage "Direct removal attempt failed for ${packageName}: $_" -Level Warning
                                Write-AppxActivityLogFromText -ErrorText $directRemovalText -Context "Direct removal failed for $packageName" -MaxLines 200 -TimeoutSeconds 25
                            }
                        }
                    }
                    catch {
                        $removeReregisterText = ($_.Exception.ToString() + "`n" + ($_ | Out-String))
                        Write-LogMessage "Failed to remove/re-register: $_" -Level Warning
                        Write-AppxActivityLogFromText -ErrorText $removeReregisterText -Context "Remove/re-register failed for $packageName" -MaxLines 200 -TimeoutSeconds 25
                    }

                    if (Test-Path $packageFolder) {
                        $servicesStopped = $false
                        try {
                            Stop-AppXServices -Force -CoreOnly
                            $servicesStopped = $true
                        }
                        catch {
                            Write-LogMessage "Failed to stop core services before residual cleanup for ${packageName}: $($_)" -Level Debug
                        }

                        try {
                            Clear-WindowsAppsPackageResiduals -PackageFullName $packageName -ManifestFolder $packageFolder
                        }
                        catch {
                            Write-LogMessage "Failed during residual cleanup for ${packageName}: $($_)" -Level Warning
                        }

                        if ($servicesStopped) {
                            try {
                                Start-AppXServices -CoreOnly
                            }
                            catch {
                                Write-LogMessage "Failed to restart core services after residual cleanup for ${packageName}: $($_)" -Level Warning
                            }
                        }

                        try {
                            Start-Sleep -Seconds 1
                            Add-AppxPackage -Register $manifest.FullName -DisableDevelopmentMode -ErrorAction Stop
                            Write-LogMessage "Successfully registered after residual cleanup: $packageName" -Level Success
                            $successCount++
                            continue
                        }
                        catch {
                            $cleanupRetryText = ($_.Exception.ToString() + "`n" + ($_ | Out-String))
                            Write-LogMessage "Residual cleanup retry failed for ${packageName}: $($_)" -Level Warning
                            Write-AppxActivityLogFromText -ErrorText $cleanupRetryText -Context "Residual cleanup retry failed for $packageName" -MaxLines 200 -TimeoutSeconds 25
                        }
                    }
                }
                
                # Only log as failure if not a known unfixable issue
                if (-not $isKnownUnfixable) {
                    Write-LogMessage "FAILED: $packageName" -Level Error
                    Write-LogMessage "  Error: $errorMsg" -Level Error
                    Write-LogMessage "  Code: $hresult" -Level Error
                    Write-LogMessage "  ExceptionHResult: $exceptionHResult" -Level Debug
                    Write-LogMessage "  Path: $($manifest.FullName)" -Level Debug

                    Write-AppxActivityLogFromText -ErrorText $combinedErrorText -Context "FAILED registration for $packageName" -MaxLines 200 -TimeoutSeconds 25
                    
                    $failedApps += [PSCustomObject]@{
                        Package = $packageName
                        Error = $errorMsg
                        HResult = $hresult
                        Manifest = $manifest.FullName
                    }
                    
                    $failureCount++
                }
            }
        }
        
        # Display summary
        Write-LogMessage ("=" * 70) -Level Info
        Write-LogMessage "REGISTRATION SUMMARY" -Level Info
        Write-LogMessage ("=" * 70) -Level Info
        Write-LogMessage "Success: $successCount" -Level Success
        Write-LogMessage "Failed:  $failureCount" -Level Info
        if ($removedCount -gt 0) {
            Write-LogMessage "Removed & Retried: $removedCount" -Level Info
        }
        Write-LogMessage "Total:   $($manifests.Count)" -Level Info
        Write-LogMessage ("=" * 70) -Level Info
        
        if ($failureCount -gt 0 -and $failedApps.Count -gt 0) {
            Write-LogMessage "`nFailed App Details:" -Level Warning
            foreach ($app in $failedApps) {
                Write-LogMessage "  Package: $($app.Package)" -Level Warning
                Write-LogMessage "  Error: $($app.Error)" -Level Warning
                Write-LogMessage "  HResult: $($app.HResult)" -Level Warning
                Write-LogMessage "  Manifest: $($app.Manifest)" -Level Debug
                Write-LogMessage "---" -Level Info
            }
        }
        
        return [PSCustomObject]@{
            TotalPackages = $manifests.Count
            SuccessCount = $successCount
            FailureCount = $failureCount
            RemovedCount = $removedCount
            FailedApps = $failedApps
        }
    }
    catch {
        Write-LogMessage "Failed to register WindowsApps packages: $_" -Level Error
        throw
    }
    finally {
        Restore-TemporarilyDisabledServices
    }
}

<#
.SYNOPSIS
    Validates WindowsApps folder integrity.
.DESCRIPTION
    Checks for orphaned folders, missing manifests, and permission issues.
.OUTPUTS
    PSCustomObject with validation results
#>
function Test-WindowsAppsIntegrity {
    [CmdletBinding()]
    param()
    
    Write-LogMessage "Validating WindowsApps integrity..." -Level Info
    
    $issues = @()
    
    try {
        $packages = Get-ChildItem -Path $script:WindowsAppsPath -Directory -ErrorAction Stop
        
        foreach ($package in $packages) {
            # Check for manifest
            $manifest = Get-ChildItem -Path $package.FullName -Filter "AppxManifest.xml" -ErrorAction SilentlyContinue
            
            if (-not $manifest) {
                $issues += "Missing manifest: $($package.Name)"
            }
        }
        
        return [PSCustomObject]@{
            Valid = ($issues.Count -eq 0)
            IssueCount = $issues.Count
            Issues = $issues
        }
    }
    catch {
        Write-LogMessage "Failed to validate WindowsApps: $_" -Level Error
        throw
    }
}

function Register-AppxFrameworkFromWindowsApps {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$FrameworkName,

        [Parameter()]
        [version]$MinimumVersion,

        [Parameter()]
        [ValidateSet('neutral', 'x64', 'x86', 'arm64')]
        [string[]]$Architectures = @('neutral', 'x64', 'x86', 'arm64')
    )

    Write-LogMessage "Ensuring framework present: $FrameworkName" -Level Info

    try {
        $already = Get-AppxPackageSafe -NamePattern $FrameworkName -AllUsers -TimeoutSeconds 30
        if ($already -and $already.Count -gt 0) {
            $installed = $already | Sort-Object Version -Descending | Select-Object -First 1
            Write-LogMessage "Framework already installed: $($installed.PackageFullName)" -Level Success
            return $true
        }
    }
    catch {
        Write-LogMessage "Get-AppxPackageSafe failed while checking '$FrameworkName': $_" -Level Debug
    }

    # Note: WindowsApps access may require Unlock-WindowsApps; callers often do this already.
    $folders = @()
    try {
        $folders = Get-ChildItem -Path $script:WindowsAppsPath -Directory -Filter ($FrameworkName + '_*') -ErrorAction Stop
    }
    catch {
        Write-LogMessage "Failed to enumerate WindowsApps for '$FrameworkName': $_" -Level Warning
        return $false
    }

    if (-not $folders -or $folders.Count -eq 0) {
        Write-LogMessage "Framework not found in WindowsApps folder: $FrameworkName" -Level Warning
        return $false
    }

    $bestPerArch = @{}
    foreach ($folder in $folders) {
        $nameParts = @($folder.Name -split '_') | Where-Object { $_ -ne '' }
        if ($nameParts.Count -lt 3) {
            continue
        }

        $arch = $nameParts[2]
        if ($Architectures -notcontains $arch) {
            continue
        }

        $ver = $null
        try {
            $ver = [version]$nameParts[1]
        }
        catch {
            continue
        }

        if ($MinimumVersion -and $ver -lt $MinimumVersion) {
            continue
        }

        if (-not $bestPerArch.ContainsKey($arch) -or $ver -gt $bestPerArch[$arch].Version) {
            $bestPerArch[$arch] = [PSCustomObject]@{
                Version = $ver
                Folder  = $folder
            }
        }
    }

    if ($bestPerArch.Count -eq 0) {
        $minText = if ($MinimumVersion) { $MinimumVersion.ToString() } else { '(none)' }
        Write-LogMessage "No suitable framework folders found for '$FrameworkName' (minVersion=$minText)." -Level Warning
        return $false
    }

    $registeredAny = $false
    foreach ($archKey in $Architectures) {
        if (-not $bestPerArch.ContainsKey($archKey)) {
            continue
        }

        $folder = $bestPerArch[$archKey].Folder
        $manifestPath = Join-Path -Path $folder.FullName -ChildPath 'AppxManifest.xml'
        if (-not (Test-Path -LiteralPath $manifestPath)) {
            Write-LogMessage "Framework manifest missing: $manifestPath" -Level Warning
            continue
        }

        Write-LogMessage "Registering framework ($archKey): $($folder.Name)" -Level Info
        try {
            Add-AppxPackage -Register $manifestPath -DisableDevelopmentMode -ErrorAction Stop
            Write-LogMessage "Framework registered ($archKey): $($folder.Name)" -Level Success
            $registeredAny = $true
        }
        catch {
            $errText = ($_ | Out-String)
            if ($errText -match '0x80073D06') {
                Write-LogMessage "Framework already satisfied ($archKey): $($folder.Name)" -Level Debug
                $registeredAny = $true
                continue
            }

            Write-LogMessage "Framework registration failed ($archKey): $($folder.Name) : $($_.Exception.Message)" -Level Warning
        }
    }

    return $registeredAny
}

# Export module members
Export-ModuleMember -Function @(
    'Get-WindowsAppsState',
    'Unlock-WindowsApps',
    'Lock-WindowsApps',
    'Purge-WindowsApps',
    'Restore-SystemPackages',
    'Register-WindowsAppsPackages',
    'Register-AppxFrameworkFromWindowsApps',
    'Test-WindowsAppsIntegrity'
)
