<#
.SYNOPSIS
    AppX Database Management Module
.DESCRIPTION
    Handles all operations related to the StateRepository AppX database,
    including backup, purge, rebuild, and state checking.
#>

# Import dependencies if not already loaded
if (-not (Get-Command Write-LogMessage -ErrorAction SilentlyContinue)) {
    . "$PSScriptRoot\..\Utils\Logging.ps1"
}
if (-not (Get-Command Stop-AppXServices -ErrorAction SilentlyContinue)) {
    . "$PSScriptRoot\..\Utils\ServiceControl.ps1"
}

$script:DatabasePath = "$env:ProgramData\Microsoft\Windows\AppRepository"
$script:BackupSuffix = "Backup_$(Get-Date -Format 'yyyyMMdd_HHmmss')"

<#
.SYNOPSIS
    Gets the current state of the AppX database.
.DESCRIPTION
    Checks database file existence, size, lock status, and integrity.
.OUTPUTS
    PSCustomObject with database state information
#>
function Get-AppXDatabaseState {
    [CmdletBinding()]
    param()
    
    Write-LogMessage "Checking AppX database state..." -Level Info
    
    $stateRepoFiles = Get-ChildItem -Path $script:DatabasePath -Filter "StateRepository-*.srd" -ErrorAction SilentlyContinue
    
    $state = [PSCustomObject]@{
        DatabasePath = $script:DatabasePath
        DatabaseFiles = $stateRepoFiles
        FileCount = $stateRepoFiles.Count
        TotalSize = ($stateRepoFiles | Measure-Object -Property Length -Sum).Sum
        IsLocked = $false
        IsCorrupted = $false
        LastModified = ($stateRepoFiles | Sort-Object LastWriteTime -Descending | Select-Object -First 1).LastWriteTime
    }
    
    # Check if database is locked
    foreach ($file in $stateRepoFiles) {
        try {
            $stream = [System.IO.File]::Open($file.FullName, 'Open', 'Read', 'None')
            $stream.Close()
        }
        catch {
            $state.IsLocked = $true
            Write-LogMessage "Database file locked: $($file.Name)" -Level Warning
            break
        }
    }
    
    # Basic corruption check
    if ($stateRepoFiles.Count -eq 0) {
        $state.IsCorrupted = $true
        Write-LogMessage "No database files found - potential corruption" -Level Error
    }
    elseif ($state.TotalSize -eq 0) {
        $state.IsCorrupted = $true
        Write-LogMessage "Database files are empty - corrupted" -Level Error
    }
    
    return $state
}

<#
.SYNOPSIS
    Backs up the AppX database.
.DESCRIPTION
    Creates a backup of the StateRepository database files.
.PARAMETER BackupPath
    Optional custom backup location. Defaults to a subfolder in the database directory.
#>
function Backup-AppXDatabase {
    [CmdletBinding()]
    param(
        [Parameter()]
        [string]$BackupPath = "$script:DatabasePath\$script:BackupSuffix"
    )
    
    Write-LogMessage "Backing up AppX database to: $BackupPath" -Level Info
    
    try {
        # Create backup directory
        if (-not (Test-Path $BackupPath)) {
            New-Item -Path $BackupPath -ItemType Directory -Force | Out-Null
        }
        
        # Copy database files
        $dbFiles = Get-ChildItem -Path $script:DatabasePath -Filter "StateRepository-*.srd" -ErrorAction Stop
        
        foreach ($file in $dbFiles) {
            Copy-Item -Path $file.FullName -Destination $BackupPath -Force -ErrorAction Stop
            Write-LogMessage "Backed up: $($file.Name)" -Level Success
        }
        
        Write-LogMessage "Database backup completed successfully" -Level Success
        return $BackupPath
    }
    catch {
        Write-LogMessage "Failed to backup database: $_" -Level Error
        throw
    }
}

<#
.SYNOPSIS
    Purges the AppX database.
.DESCRIPTION
    Deletes all StateRepository database files. Services must be stopped first.
.PARAMETER Force
    Skip confirmation prompt
#>
function Purge-AppXDatabase {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter()]
        [switch]$Force
    )
    
    if (-not $Force -and -not $PSCmdlet.ShouldProcess("AppX Database", "Purge")) {
        return
    }
    
    Write-LogMessage "Purging AppX database..." -Level Warning
    
    try {
        # Verify services are stopped
        $serviceState = Get-AppXServiceState
        if ($serviceState.AppXSvc -ne 'Stopped' -or $serviceState.StateRepository -ne 'Stopped') {
            throw "AppX services must be stopped before purging database"
        }
        
        # Delete database files (SQLite-style db + sidecars)
        # NOTE: Leaving *.srd-wal / *.srd-shm behind can reintroduce corrupt state after rebuild.
        $dbFiles = Get-ChildItem -Path $script:DatabasePath -Filter "StateRepository-*.srd*" -ErrorAction SilentlyContinue
        
        foreach ($file in $dbFiles) {
            Remove-Item -Path $file.FullName -Force -ErrorAction Stop
            Write-LogMessage "Deleted: $($file.Name)" -Level Success
        }
        
        # Clean up associated files
        $associatedFiles = @(
            "$script:DatabasePath\*.log",
            "$script:DatabasePath\*.jrs",
            "$script:DatabasePath\*.xml.tmp"
        )
        
        foreach ($pattern in $associatedFiles) {
            Get-ChildItem -Path $pattern -ErrorAction SilentlyContinue | ForEach-Object {
                Remove-Item -Path $_.FullName -Force -ErrorAction SilentlyContinue
                Write-LogMessage "Deleted associated file: $($_.Name)" -Level Info
            }
        }
        
        Write-LogMessage "Database purge completed" -Level Success
    }
    catch {
        Write-LogMessage "Failed to purge database: $_" -Level Error
        throw
    }
}

<#
.SYNOPSIS
    Rebuilds the AppX database.
.DESCRIPTION
    Triggers Windows to regenerate the StateRepository database by starting services
    and re-registering packages.
#>
function Rebuild-AppXDatabase {
    [CmdletBinding()]
    param()
    
    Write-LogMessage "Rebuilding AppX database..." -Level Info
    
    try {
        # Start StateRepository service first
        Start-AppXServices -ServiceName 'StateRepository'
        Start-Sleep -Seconds 5
        
        # Start AppX Deployment Service
        Start-AppXServices -ServiceName 'AppXSvc'
        Start-Sleep -Seconds 5
        
        # Verify database was created
        $newState = Get-AppXDatabaseState
        
        if ($newState.FileCount -gt 0) {
            Write-LogMessage "Database rebuilt successfully ($($newState.FileCount) files created)" -Level Success
            return $true
        }
        else {
            Write-LogMessage "Database rebuild may have failed - no files created yet" -Level Warning
            return $false
        }
    }
    catch {
        Write-LogMessage "Failed to rebuild database: $_" -Level Error
        throw
    }
}

<#
.SYNOPSIS
    Repairs database permissions.
.DESCRIPTION
    Resets ACLs on the AppRepository folder to default Windows values.
#>
function Repair-AppXDatabasePermissions {
    [CmdletBinding()]
    param()
    
    Write-LogMessage "Repairing database folder permissions..." -Level Info
    
    try {
        # Reset ACL to inherit from parent
        $acl = Get-Acl -Path $script:DatabasePath
        $acl.SetAccessRuleProtection($false, $true)
        Set-Acl -Path $script:DatabasePath -AclObject $acl
        
        Write-LogMessage "Permissions repaired" -Level Success
    }
    catch {
        Write-LogMessage "Failed to repair permissions: $_" -Level Error
        throw
    }
}

<#
.SYNOPSIS
    Repairs missing AppX registry keys.
.DESCRIPTION
    Creates missing registry keys required for AppX functionality.
#>
function Repair-AppXRegistry {
    [CmdletBinding()]
    param()
    
    Write-LogMessage "Repairing AppX registry keys..." -Level Info

    function Set-RegistryKeyAdminWriteAccess {
        [CmdletBinding()]
        param(
            [Parameter(Mandatory)]
            [string]$KeyPath,

            [Parameter()]
            [System.Security.AccessControl.RegistrySecurity]$OriginalAcl
        )

        $admins = New-Object System.Security.Principal.NTAccount('BUILTIN', 'Administrators')
        $rule = New-Object System.Security.AccessControl.RegistryAccessRule(
            $admins,
            [System.Security.AccessControl.RegistryRights]::FullControl,
            [System.Security.AccessControl.InheritanceFlags]::ContainerInherit,
            [System.Security.AccessControl.PropagationFlags]::None,
            [System.Security.AccessControl.AccessControlType]::Allow
        )

        if (-not $OriginalAcl) {
            $OriginalAcl = Get-Acl -Path $KeyPath -ErrorAction Stop
        }

        $acl = $OriginalAcl
        $acl.SetOwner($admins)
        $acl.AddAccessRule($rule) | Out-Null
        Set-Acl -Path $KeyPath -AclObject $acl -ErrorAction Stop
        return $OriginalAcl
    }

    function New-RegistryKeyWithAclFallback {
        [CmdletBinding()]
        param(
            [Parameter(Mandatory)]
            [string]$KeyPath,

            [Parameter(Mandatory)]
            [string]$DisplayName
        )

        $parent = Split-Path -Path $KeyPath -Parent

        if (Test-Path $KeyPath) {
            return [PSCustomObject]@{ Created = $false; Exists = $true; Failed = $false }
        }

        Write-LogMessage "Creating missing $DisplayName registry key..." -Level Info

        try {
            New-Item -Path $KeyPath -Force -ErrorAction Stop | Out-Null
        }
        catch {
            $msg = $_.Exception.Message
            Write-LogMessage "Failed to create $DisplayName key: $msg" -Level Warning

            if ($msg -match 'Access.*denied|denied') {
                Write-LogMessage "Access denied creating $DisplayName. Attempting temporary ownership/ACL fix on: $parent" -Level Warning
                $originalAcl = $null
                $aclAdjusted = $false
                try {
                    $originalAcl = Get-Acl -Path $parent -ErrorAction Stop
                    $null = Set-RegistryKeyAdminWriteAccess -KeyPath $parent -OriginalAcl $originalAcl
                    $aclAdjusted = $true

                    New-Item -Path $KeyPath -Force -ErrorAction Stop | Out-Null
                }
                catch {
                    Write-LogMessage "ACL fallback did not succeed for ${DisplayName}: $($_.Exception.Message)" -Level Warning
                }
                finally {
                    if ($aclAdjusted -and $originalAcl) {
                        try {
                            Set-Acl -Path $parent -AclObject $originalAcl -ErrorAction Stop
                            Write-LogMessage "Restored original ACL on: $parent" -Level Debug
                        }
                        catch {
                            Write-LogMessage "Could not restore original ACL on ${parent}: $($_.Exception.Message)" -Level Warning
                        }
                    }
                }
            }
        }

        if (Test-Path $KeyPath) {
            Write-LogMessage "$DisplayName key created successfully" -Level Success
            return [PSCustomObject]@{ Created = $true; Exists = $true; Failed = $false }
        }

        Write-LogMessage "$DisplayName key creation failed (still missing after attempt)" -Level Warning
        return [PSCustomObject]@{ Created = $false; Exists = $false; Failed = $true }
    }

    $keysCreated = 0
    $keysFailed = 0

    # Create PackageRepository key if missing
    $regPath = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Appx\PackageRepository"
    $pkgRepoResult = New-RegistryKeyWithAclFallback -KeyPath $regPath -DisplayName 'PackageRepository'
    if ($pkgRepoResult.Created) { $keysCreated++ }
    if ($pkgRepoResult.Failed) { $keysFailed++ }
    
    # Create AppModel key if missing
    $appModelPath = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModel"
    $appModelResult = New-RegistryKeyWithAclFallback -KeyPath $appModelPath -DisplayName 'AppModel'
    if ($appModelResult.Created) { $keysCreated++ }
    if ($appModelResult.Failed) { $keysFailed++ }
    
    if ($keysFailed -gt 0) {
        Write-LogMessage "Registry repair completed with warnings ($keysCreated created, $keysFailed failed)" -Level Warning
    } else {
        Write-LogMessage "Registry repair completed successfully" -Level Success
    }

    return [PSCustomObject]@{
        KeysCreated = $keysCreated
        KeysFailed = $keysFailed
        PackageRepository = $pkgRepoResult
        AppModel = $appModelResult
    }
}

# Export module members
Export-ModuleMember -Function @(
    'Get-AppXDatabaseState',
    'Backup-AppXDatabase',
    'Purge-AppXDatabase',
    'Rebuild-AppXDatabase',
    'Repair-AppXDatabasePermissions',
    'Repair-AppXRegistry'
)
