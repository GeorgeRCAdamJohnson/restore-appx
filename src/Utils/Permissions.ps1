<#
.SYNOPSIS
    Permissions Management Utility
.DESCRIPTION
    Handles folder ownership, ACL manipulation, and TrustedInstaller operations.
#>

<#
.SYNOPSIS
    Takes ownership of a folder and all contents.
.PARAMETER Path
    Path to the folder
.PARAMETER Recurse
    Apply to all subfolders and files
#>
function Take-FolderOwnership {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,
        
        [Parameter()]
        [switch]$Recurse
    )
    
    try {
        # Use takeown.exe for reliability
        $args = @('/F', "`"$Path`"", '/A')
        if ($Recurse) {
            $args += @('/R', '/D', 'Y')
        }
        
        $result = & takeown.exe $args 2>&1
        
        if ($LASTEXITCODE -ne 0) {
            throw "takeown.exe failed with exit code $LASTEXITCODE"
        }
        
        return $true
    }
    catch {
        throw "Failed to take ownership of $Path : $_"
    }
}

<#
.SYNOPSIS
    Grants full control permissions to a specific identity.
.PARAMETER Path
    Path to the folder
.PARAMETER Identity
    User or group to grant permissions (e.g., "BUILTIN\Administrators")
.PARAMETER Recurse
    Apply to all subfolders and files
#>
function Grant-FolderPermissions {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,
        
        [Parameter(Mandatory = $true)]
        [string]$Identity,
        
        [Parameter()]
        [switch]$Recurse
    )
    
    try {
        # Use icacls.exe for reliability
        $args = @("`"$Path`"", '/grant', "$Identity`:F")
        if ($Recurse) {
            $args += @('/T', '/C')
        }
        
        $result = & icacls.exe $args 2>&1
        
        if ($LASTEXITCODE -ne 0) {
            throw "icacls.exe failed with exit code $LASTEXITCODE"
        }
        
        return $true
    }
    catch {
        throw "Failed to grant permissions on $Path : $_"
    }
}

<#
.SYNOPSIS
    Removes permissions for a specific identity.
.PARAMETER Path
    Path to the folder
.PARAMETER Identity
    User or group to remove permissions from
#>
function Remove-FolderPermissions {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,
        
        [Parameter(Mandatory = $true)]
        [string]$Identity
    )
    
    try {
        $acl = Get-Acl -Path $Path
        $accessRules = $acl.Access | Where-Object { $_.IdentityReference -eq $Identity }
        
        foreach ($rule in $accessRules) {
            $acl.RemoveAccessRule($rule) | Out-Null
        }
        
        Set-Acl -Path $Path -AclObject $acl
        return $true
    }
    catch {
        throw "Failed to remove permissions from $Path : $_"
    }
}

<#
.SYNOPSIS
    Sets the owner of a folder.
.PARAMETER Path
    Path to the folder
.PARAMETER Owner
    New owner (e.g., "NT SERVICE\TrustedInstaller")
#>
function Set-FolderOwner {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,
        
        [Parameter(Mandatory = $true)]
        [string]$Owner
    )
    
    try {
        $acl = Get-Acl -Path $Path
        
        # Special handling for TrustedInstaller
        if ($Owner -eq "NT SERVICE\TrustedInstaller") {
            # Get SID for TrustedInstaller
            $sid = New-Object System.Security.Principal.SecurityIdentifier("S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464")
            $account = $sid.Translate([System.Security.Principal.NTAccount])
            $acl.SetOwner($account)
        }
        else {
            $account = New-Object System.Security.Principal.NTAccount($Owner)
            $acl.SetOwner($account)
        }
        
        Set-Acl -Path $Path -AclObject $acl
        return $true
    }
    catch {
        # Fallback to using icacls
        try {
            & icacls.exe "`"$Path`"" /setowner $Owner /T /C 2>&1 | Out-Null
            return $true
        }
        catch {
            throw "Failed to set owner on $Path : $_"
        }
    }
}

<#
.SYNOPSIS
    Resets folder permissions to default Windows values.
.PARAMETER Path
    Path to the folder
#>
function Reset-FolderPermissions {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )
    
    try {
        # Reset to default Windows permissions
        & icacls.exe "`"$Path`"" /reset /T /C 2>&1 | Out-Null
        
        if ($LASTEXITCODE -ne 0) {
            throw "icacls.exe failed with exit code $LASTEXITCODE"
        }
        
        return $true
    }
    catch {
        throw "Failed to reset permissions on $Path : $_"
    }
}

<#
.SYNOPSIS
    Tests if current user has write access to a folder.
.PARAMETER Path
    Path to test
.OUTPUTS
    Boolean indicating write access
#>
function Test-WriteAccess {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )
    
    try {
        $testFile = Join-Path $Path ".write_test_$(Get-Random)"
        New-Item -Path $testFile -ItemType File -Force -ErrorAction Stop | Out-Null
        Remove-Item -Path $testFile -Force -ErrorAction SilentlyContinue
        return $true
    }
    catch {
        return $false
    }
}

function Write-PermissionsLog {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Message,

        [Parameter()]
        [ValidateSet('Info', 'Success', 'Warning', 'Error', 'Debug')]
        [string]$Level = 'Info'
    )

    if (Get-Command Write-LogMessage -ErrorAction SilentlyContinue) {
        Write-LogMessage $Message -Level $Level
        return
    }

    # Fallback for edge cases where Logging.ps1 isn't loaded.
    Write-Host "[$Level] $Message"
}

function Backup-FolderPermissionsIcacls {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,

        [Parameter()]
        [string]$DestinationDirectory = "$env:TEMP\Restore-AppX",

        [Parameter()]
        [string]$Prefix = 'AclBackup'
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Container)) {
        return $null
    }

    try {
        if (-not (Test-Path -LiteralPath $DestinationDirectory)) {
            New-Item -Path $DestinationDirectory -ItemType Directory -Force | Out-Null
        }

        $safeName = ($Path.TrimEnd('\\') -replace '[:\\/]', '_')
        $timestamp = Get-Date -Format 'yyyyMMdd_HHmmss'
        $dest = Join-Path -Path $DestinationDirectory -ChildPath "${Prefix}_${safeName}_${timestamp}.txt"

        # /save requires a file path; include /t to capture subtree and /c to continue on errors.
        & icacls.exe "`"$Path`"" /save "`"$dest`"" /t /c /q 2>$null | Out-Null

        if ($LASTEXITCODE -ne 0) {
            Write-PermissionsLog "icacls /save returned exit code $LASTEXITCODE for $Path" -Level Debug
        }

        return $dest
    }
    catch {
        Write-PermissionsLog "Failed to backup ACLs for ${Path}: $_" -Level Debug
        return $null
    }
}

function Test-ProgramDataPackagesAcl {
    [CmdletBinding()]
    param(
        [Parameter()]
        [string]$Path = "${env:SystemDrive}\ProgramData\Packages"
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Container)) {
        return [PSCustomObject]@{
            Path = $Path
            Exists = $false
            HasSystemFullControl = $false
            HasTrustedInstallerFullControl = $false
            HasAdministratorsFullControl = $false
            Owner = $null
            IsLikelyHealthy = $false
        }
    }

    $acl = $null
    try {
        $acl = Get-Acl -LiteralPath $Path -ErrorAction Stop
    }
    catch {
        Write-PermissionsLog "Failed to read ACL for ${Path}: $_" -Level Warning
        return [PSCustomObject]@{
            Path = $Path
            Exists = $true
            HasSystemFullControl = $false
            HasTrustedInstallerFullControl = $false
            HasAdministratorsFullControl = $false
            Owner = $null
            IsLikelyHealthy = $false
        }
    }

    # Use SIDs to avoid localization problems.
    $sidSystem = New-Object System.Security.Principal.SecurityIdentifier('S-1-5-18')
    $sidTrustedInstaller = New-Object System.Security.Principal.SecurityIdentifier('S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464')
    $sidAdmins = New-Object System.Security.Principal.SecurityIdentifier('S-1-5-32-544')

    $hasSystem = $false
    $hasTI = $false
    $hasAdmins = $false

    foreach ($rule in $acl.Access) {
        try {
            $rid = $rule.IdentityReference.Translate([System.Security.Principal.SecurityIdentifier])
        }
        catch {
            continue
        }

        # We only check for allow rules granting FullControl on the root. Subtree is handled by the repair routine.
        if ($rule.AccessControlType -ne 'Allow') {
            continue
        }

        if (($rid -eq $sidSystem) -and ($rule.FileSystemRights.ToString() -match 'FullControl')) {
            $hasSystem = $true
        }
        elseif (($rid -eq $sidTrustedInstaller) -and ($rule.FileSystemRights.ToString() -match 'FullControl')) {
            $hasTI = $true
        }
        elseif (($rid -eq $sidAdmins) -and ($rule.FileSystemRights.ToString() -match 'FullControl')) {
            $hasAdmins = $true
        }
    }

    $ownerSid = $null
    try {
        $ownerSid = (New-Object System.Security.Principal.NTAccount($acl.Owner)).Translate([System.Security.Principal.SecurityIdentifier]).Value
    }
    catch {
        $ownerSid = $acl.Owner
    }

    return [PSCustomObject]@{
        Path = $Path
        Exists = $true
        HasSystemFullControl = $hasSystem
        HasTrustedInstallerFullControl = $hasTI
        HasAdministratorsFullControl = $hasAdmins
        Owner = $acl.Owner
        OwnerSid = $ownerSid
        IsLikelyHealthy = ($hasSystem -and $hasTI -and $hasAdmins)
    }
}

function Repair-ProgramDataPackagesAcl {
    [CmdletBinding()]
    param(
        [Parameter()]
        [string]$Path = "${env:SystemDrive}\ProgramData\Packages",

        [Parameter()]
        [switch]$Deep,

        [Parameter()]
        [switch]$Simulate
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Container)) {
        Write-PermissionsLog "ProgramData Packages folder not found: $Path" -Level Warning
        return $false
    }

    $snapshot = Backup-FolderPermissionsIcacls -Path $Path -Prefix 'AclBackup_ProgramDataPackages'
    if ($snapshot) {
        Write-PermissionsLog "Backed up current ACLs: $snapshot" -Level Info
    }

    $depthText = if ($Deep) { 'tree' } else { 'root-only (then recursive grants)' }
    Write-PermissionsLog "Repairing ACLs for $Path ($depthText)" -Level Warning

    if ($Simulate) {
        Write-PermissionsLog "SIMULATE: would set owner to SYSTEM and grant SYSTEM/TrustedInstaller/Administrators FullControl." -Level Info
        return $true
    }

    # These steps are based on a known-good field fix pattern for 0x800700B7 + windows.stateExtension.
    # Use SIDs to avoid localization issues.
    $sidSystem = '*S-1-5-18'
    $sidTrustedInstaller = '*S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464'
    $sidAdmins = '*S-1-5-32-544'

    try {
        # Ensure we can manipulate the folder.
        try {
            Take-FolderOwnership -Path $Path -Recurse:$Deep | Out-Null
        }
        catch {
            Write-PermissionsLog "takeown.exe step failed (continuing with icacls): $_" -Level Debug
        }

        # Set owner on the folder (best-effort). Doing this first avoids some 'access denied' on /grant.
        & icacls.exe "`"$Path`"" /setowner $sidSystem /c /q 2>$null | Out-Null
        if ($LASTEXITCODE -ne 0) {
            Write-PermissionsLog "icacls /setowner returned exit code $LASTEXITCODE for $Path" -Level Debug
        }

        # Enable inheritance (root and optionally the full tree).
        if ($Deep) {
            & icacls.exe "`"$Path`"" /inheritance:e /t /c /q 2>$null | Out-Null
        }
        else {
            & icacls.exe "`"$Path`"" /inheritance:e /c /q 2>$null | Out-Null
        }

        # Deeply grant SYSTEM, TrustedInstaller, and Administrators FullControl.
        & icacls.exe "`"$Path`"" /grant "${sidSystem}:(OI)(CI)(F)" /t /c /q 2>$null | Out-Null
        & icacls.exe "`"$Path`"" /grant "${sidTrustedInstaller}:(OI)(CI)(F)" /t /c /q 2>$null | Out-Null
        & icacls.exe "`"$Path`"" /grant "${sidAdmins}:(OI)(CI)(F)" /t /c /q 2>$null | Out-Null

        Write-PermissionsLog "ProgramData Packages ACL repair completed." -Level Success
        return $true
    }
    catch {
        Write-PermissionsLog "ProgramData Packages ACL repair failed: $_" -Level Error
        return $false
    }
}
