param(
    [string[]]$Package,
    [string]$InputLogPath,
    [switch]$Pause,
    [ValidateRange(0, 600)]
    [int]$PauseSeconds = 0,
    [switch]$FixSecureDataOnly,
    [switch]$AllProfiles,
    [switch]$WhatIf
)

$repoRoot = (Get-Item -LiteralPath $PSScriptRoot).Parent.FullName
$srcRoot = Join-Path -Path $repoRoot -ChildPath 'src'

. (Join-Path -Path $srcRoot -ChildPath 'Utils/Logging.ps1')
. (Join-Path -Path $srcRoot -ChildPath 'Utils/ServiceControl.ps1')
. (Join-Path -Path $srcRoot -ChildPath 'Utils/Permissions.ps1')

$windowsAppsModulePath = Join-Path -Path $srcRoot -ChildPath 'Modules/WindowsApps.psm1'
try {
    $script:WindowsAppsModule = Import-Module -Name $windowsAppsModulePath -Force -DisableNameChecking -PassThru -ErrorAction Stop
}
catch {
    throw "Failed to import WindowsApps module ($windowsAppsModulePath): $($_.Exception.Message)"
}

function Invoke-WindowsAppsResidualCleanup {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$PackageFullName,

        [Parameter(Mandatory = $true)]
        [string]$ManifestFolder
    )

    if (-not $script:WindowsAppsModule) {
        throw 'WindowsApps module not loaded.'
    }

    & $script:WindowsAppsModule {
        param($packageFullNameInner, $manifestFolderInner)
        Clear-WindowsAppsPackageResiduals -PackageFullName $packageFullNameInner -ManifestFolder $manifestFolderInner
    } $PackageFullName $ManifestFolder
}

function Get-LatestRestoreAppXLog {
    $logRoot = Join-Path -Path $env:TEMP -ChildPath 'Restore-AppX'
    if (-not (Test-Path -LiteralPath $logRoot)) {
        return $null
    }

    $logs = @()
    $logs += Get-ChildItem -LiteralPath $logRoot -Filter 'RA_*.log' -File -ErrorAction SilentlyContinue
    $logs += Get-ChildItem -LiteralPath $logRoot -Filter 'Restore-AppX_*.log' -File -ErrorAction SilentlyContinue

    $latest = $logs | Sort-Object LastWriteTime -Descending | Select-Object -First 1

    if ($null -eq $latest) {
        return $null
    }

    return $latest.FullName
}

function Invoke-RepairPause {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Message
    )

    if ($PauseSeconds -gt 0) {
        Start-Sleep -Seconds $PauseSeconds
    }

    if ($Pause) {
        $null = Read-Host $Message
    }
}

function Get-FailedPackagesFromLog {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    Write-LogMessage "Reading log file: $Path" -Level Info

    if (-not (Test-Path -LiteralPath $Path)) {
        throw "Log file not found: $Path"
    }

    try {
        $lines = Get-Content -LiteralPath $Path -ErrorAction Stop
    }
    catch {
        throw "Failed to read log file $Path : $($_.Exception.Message)"
    }
    $failures = @()
    $inFailureSection = $false

    for ($index = 0; $index -lt $lines.Count; $index++) {
        $line = $lines[$index]

        if (-not $inFailureSection) {
            if ($line -like '*Failed App Details*') {
                $inFailureSection = $true
            }
            continue
        }

        if ($line -like '*WindowsApps Registration Summary*') {
            break
        }

        if ($line -match 'Package:\s+(?<pkg>\S+)') {
            $pkg = $Matches['pkg']
            $activity = $null
            $manifest = $null

            for ($probe = $index; $probe -lt [Math]::Min($lines.Count, $index + 12); $probe++) {
                $probeLine = $lines[$probe]
                if (-not $activity -and $probeLine -match 'ActivityId\]\s+(?<id>[0-9a-fA-F-]+)') {
                    $activity = $Matches['id']
                }
                if (-not $manifest -and $probeLine -match 'Manifest:\s+(?<path>.+)$') {
                    $manifest = $Matches['path'].Trim()
                }
            }

            $failures += [PSCustomObject]@{
                PackageFullName = $pkg
                ManifestPath    = $manifest
                ActivityId      = $activity
            }
        }
    }

    $failures | Sort-Object PackageFullName -Unique
}

function Test-IsInUseError {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Message
    )

    return ($Message -match '0x80073D02')
}

function Test-IsFileExistsError {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Message
    )

    return ($Message -match '0x800700B7')
}

function Test-IsMissingFrameworkDependencyError {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Message
    )

    return ($Message -match '0x80073CF3' -and $Message -match 'Provide the framework')
}

function Get-ActivityIdFromText {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Text
    )

    $m = [regex]::Match($Text, 'ActivityId\]\s*(?<id>[0-9a-fA-F-]{36})')
    if ($m.Success) {
        return $m.Groups['id'].Value
    }
    return $null
}

function Get-PackageFamilyNameFromPackageFullName {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$PackageFullName
    )

    if ($PackageFullName -match '^(?<base>.+?)__(?<publisher>[^_]+)$') {
        $left = $Matches['base']
        $publisherId = $Matches['publisher']
        $parts = $left.Split('_')
        if ($parts.Count -ge 3) {
            $namePart = ($parts[0..($parts.Count - 3)] -join '_')
            if ($namePart -and $publisherId) {
                return "${namePart}_${publisherId}"
            }
        }
    }

    return $null
}

function Get-ProfilePackageRootCandidates {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$PackageFamilyName,

        [Parameter()]
        [string]$PrimaryRoot
    )

    $candidates = @()

    if ($PrimaryRoot) {
        $candidates += $PrimaryRoot
    }

    # Always include current user
    $candidates += (Join-Path -Path (Join-Path -Path $env:LOCALAPPDATA -ChildPath 'Packages') -ChildPath $PackageFamilyName)

    if ($AllProfiles) {
        $usersRoot = Join-Path -Path $env:SystemDrive -ChildPath 'Users'
        $profiles = @()
        try {
            $profiles = Get-ChildItem -LiteralPath $usersRoot -Directory -Force -ErrorAction Stop
        }
        catch {
            $profiles = @()
        }

        foreach ($p in $profiles) {
            if ($p.Name -in @('Public', 'Default', 'Default User', 'All Users')) {
                continue
            }

            $candidate = Join-Path -Path $p.FullName -ChildPath ('AppData\Local\Packages\' + $PackageFamilyName)
            $candidates += $candidate
        }
    }

    $candidates | Where-Object { $_ } | Select-Object -Unique
}

function Get-SecureSystemAppDataFolderRootFromActivityId {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$ActivityId
    )

    try {
        $events = @(Get-AppPackageLog -ActivityId $ActivityId -ErrorAction Stop)
    }
    catch {
        return $null
    }

    $e401 = $events | Where-Object { $_.Id -eq 401 } | Select-Object -First 1
    $candidates = @()
    if ($e401) {
        $candidates += $e401
    }
    $candidates += $events | Where-Object { $_.Message -match 'CreateSecureSystemAppDataFolder\s+Root' }

    foreach ($e in $candidates | Select-Object -Unique) {
        $blob = @()
        if ($e.Message) { $blob += $e.Message }
        if ($e.Properties) {
            foreach ($p in $e.Properties) {
                if ($p -and $p.Value) {
                    $blob += [string]$p.Value
                }
            }
        }

        foreach ($b in $blob) {
            $m = [regex]::Match($b, 'CreateSecureSystemAppDataFolder\s+Root\s+(?<path>[^\}\]]+)')
            if ($m.Success) {
                return $m.Groups['path'].Value.Trim()
            }
        }
    }

    return $null
}

function Repair-SecureSystemAppDataFolderRoot {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$PackageFullName,

        [Parameter()]
        [string]$ActivityId,

        [Parameter()]
        [switch]$Simulate
    )

    $root = $null
    if ($ActivityId) {
        $root = Get-SecureSystemAppDataFolderRootFromActivityId -ActivityId $ActivityId
    }
    $pfn = Get-PackageFamilyNameFromPackageFullName -PackageFullName $PackageFullName
    if (-not $pfn) {
        Write-LogMessage "Unable to derive PackageFamilyName for $PackageFullName" -Level Debug
        return $false
    }

    $targets = @(Get-ProfilePackageRootCandidates -PackageFamilyName $pfn -PrimaryRoot $root)
    if (-not $targets -or $targets.Count -eq 0) {
        Write-LogMessage "No candidate package roots computed for $PackageFullName" -Level Debug
        return $false
    }

    $timestamp = Get-Date -Format 'yyyyMMdd_HHmmss'
    $success = $true

    foreach ($t in $targets) {
        $exists = Test-Path -LiteralPath $t
        if ($exists) {
            $backupPath = "${t}_RestoreAppX_Bak_${timestamp}"
            Write-LogMessage "Moving aside existing package data root: $t -> $backupPath" -Level Warning

            if (-not $Simulate) {
                try {
                    try {
                        Take-FolderOwnership -Path $t -Recurse | Out-Null
                        Grant-FolderPermissions -Path $t -Identity "BUILTIN\\Administrators" -Recurse | Out-Null
                    }
                    catch {
                        Write-LogMessage "Permission prep failed for ${t}: $_" -Level Debug
                    }

                    Move-Item -LiteralPath $t -Destination $backupPath -Force -ErrorAction Stop
                }
                catch {
                    Write-LogMessage "Failed to move aside ${t}: $($_.Exception.Message)" -Level Warning
                    $success = $false
                }
            }
        }
    }

    # Important: do NOT recreate the folder here.
    # AppX uses a "secure system app data folder" creation step and can fail with 0x800700B7 if the target already exists.
    return $success
}

function Get-MissingFrameworkDependencyDetails {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Message
    )

    $frameworkName = $null
    $minVersion = $null
    $archText = $null

    if ($Message -match 'Provide the framework\s+"(?<name>[^"]+)"') {
        $frameworkName = $Matches['name']
    }
    if ($Message -match 'minimum version\s+(?<ver>[0-9\.]+)') {
        $minVersion = $Matches['ver']
    }
    if ($Message -match 'with\s+(?<arch>neutral\s+or\s+x64|neutral\s+or\s+x86|neutral\s+or\s+arm64|x64|x86|arm64|neutral)\s+processor architecture') {
        $archText = $Matches['arch']
    }

    $arches = @()
    if ($archText) {
        if ($archText -match 'neutral') { $arches += 'neutral' }
        if ($archText -match 'x64') { $arches += 'x64' }
        if ($archText -match 'x86') { $arches += 'x86' }
        if ($archText -match 'arm64') { $arches += 'arm64' }
    }
    if ($arches.Count -eq 0) {
        $arches = @('neutral', 'x64')
    }

    return [PSCustomObject]@{
        FrameworkName  = $frameworkName
        MinimumVersion = $minVersion
        Architectures  = $arches
    }
}

function Invoke-TargetedPackageRepair {
    param(
        [Parameter(Mandatory = $true)]
        [PSCustomObject]$Target,

        [switch]$WhatIf
    )

    $packageName = $Target.PackageFullName
    $manifestPath = $Target.ManifestPath
    if (-not $manifestPath) {
        $manifestPath = Join-Path -Path (Join-Path -Path $env:ProgramFiles -ChildPath 'WindowsApps') -ChildPath $packageName
        $manifestPath = Join-Path -Path $manifestPath -ChildPath 'AppxManifest.xml'
    }

    $manifestFolder = if ($manifestPath) { Split-Path -Path $manifestPath -Parent } else { $null }

    Write-LogMessage "Processing package: $packageName" -Level Info
    if ($Target.ActivityId) {
        Write-LogMessage "ActivityId: $($Target.ActivityId)" -Level Debug
    }

    $result = [PSCustomObject]@{
        Package             = $packageName
        Removed             = $false
        ResidualsCleared    = $false
        Registered          = $false
        LastError           = $null
    }

    Invoke-RepairPause -Message "Press Enter to continue (next: stop services for $packageName)"

    if ($FixSecureDataOnly) {
        if ($Target.ActivityId) {
            Write-LogMessage "FixSecureDataOnly: using ActivityId $($Target.ActivityId)" -Level Debug
        }
        else {
            Write-LogMessage 'FixSecureDataOnly: no ActivityId provided; will fall back to derived PFN path only.' -Level Debug
        }

        try {
            $ok = Repair-SecureSystemAppDataFolderRoot -PackageFullName $packageName -ActivityId $Target.ActivityId -Simulate:$WhatIf
            if ($ok) {
                Write-LogMessage "FixSecureDataOnly: prepared data root(s) for $packageName" -Level Success
            }
            else {
                Write-LogMessage "FixSecureDataOnly: no changes made for $packageName" -Level Warning
            }

            $result.ResidualsCleared = $ok
            $result.Registered = $false
            return $result
        }
        catch {
            $result.LastError = $_.Exception.Message
            Write-LogMessage "FixSecureDataOnly failed for ${packageName}: $($_.Exception.Message)" -Level Warning
            return $result
        }
    }

    if (-not $manifestFolder -or -not (Test-Path -LiteralPath $manifestFolder)) {
        Write-LogMessage "Manifest folder not found for $packageName" -Level Warning
        return [PSCustomObject]@{
            Package             = $packageName
            Removed             = $false
            ResidualsCleared    = $false
            Registered          = $false
            LastError           = 'Manifest folder missing'
        }
    }

    if ($WhatIf) {
        Write-LogMessage "WhatIf: would stop core services" -Level Debug
    }
    else {
        try {
            Stop-AppXServices -Force -CoreOnly
        }
        catch {
            Write-LogMessage "Failed stopping services for ${packageName}: $_" -Level Warning
        }
    }

    if (-not $WhatIf) {
        try {
            Remove-AppxPackage -AllUsers -Package $packageName -ErrorAction Stop
            $result.Removed = $true
            Write-LogMessage "Remove-AppxPackage succeeded for $packageName" -Level Info
        }
        catch {
            Write-LogMessage "Remove-AppxPackage failed for ${packageName}: $_" -Level Debug
        }

        Invoke-RepairPause -Message "Press Enter to continue (next: residual cleanup for $packageName)"

        try {
            Invoke-WindowsAppsResidualCleanup -PackageFullName $packageName -ManifestFolder $manifestFolder
            $result.ResidualsCleared = $true
        }
        catch {
            Write-LogMessage "Residual cleanup failed for ${packageName}: $_" -Level Warning
        }
    }

    if ($WhatIf) {
        Write-LogMessage "WhatIf: would restart core services" -Level Debug
    }
    else {
        try {
            Start-AppXServices -CoreOnly
        }
        catch {
            Write-LogMessage "Failed starting services for ${packageName}: $_" -Level Warning
        }
    }

    if (-not (Test-Path -LiteralPath $manifestPath)) {
        Write-LogMessage "Manifest missing: $manifestPath" -Level Warning
        $result.LastError = 'Manifest missing'
        return $result
    }

    Invoke-RepairPause -Message "Press Enter to continue (next: register $packageName)"

    if ($WhatIf) {
        Write-LogMessage "WhatIf: would register $manifestPath" -Level Debug
        $result.Registered = $true
        return $result
    }

    $addError = $null
    try {
        Add-AppxPackage -Register $manifestPath -DisableDevelopmentMode -ErrorAction Stop
        $result.Registered = $true
        Write-LogMessage "Successfully registered after cleanup: $packageName" -Level Success
        return $result
    }
    catch {
        $addError = $_
        $result.LastError = $_.Exception.Message
        Write-LogMessage "Registration failed for ${packageName}: $($_.Exception.Message)" -Level Warning
    }

    $errorText = ($addError.Exception.ToString() + "`n" + ($addError | Out-String))
    $activityIdFromError = Get-ActivityIdFromText -Text $errorText
    if (-not $Target.ActivityId -and $activityIdFromError) {
        $Target.ActivityId = $activityIdFromError
        Write-LogMessage "Captured ActivityId from error output: $($Target.ActivityId)" -Level Debug
    }

    if (Test-IsInUseError -Message $errorText) {
        Write-LogMessage "Detected in-use error for $packageName, attempting process stop and retry" -Level Warning
        try {
            Stop-AppXRegistrationProcesses
        }
        catch {
            Write-LogMessage "Process stop helper failed: $_" -Level Debug
        }

        Start-Sleep -Seconds 2
        try {
            Add-AppxPackage -Register $manifestPath -DisableDevelopmentMode -ErrorAction Stop
            $result.Registered = $true
            Write-LogMessage "Successfully registered after in-use retry: $packageName" -Level Success
            return $result
        }
        catch {
            $result.LastError = $_.Exception.Message
            Write-LogMessage "Retry failed for ${packageName}: $($_.Exception.Message)" -Level Warning
            return $result
        }
    }

    if (Test-IsFileExistsError -Message $errorText) {
        Write-LogMessage "Detected residual collision for $packageName, retrying cleanup" -Level Warning

        if ($errorText -match 'windows\.stateExtension' -or $errorText -match 'secure system app data folder') {
            try {
                Repair-SecureSystemAppDataFolderRoot -PackageFullName $packageName -ActivityId $Target.ActivityId -Simulate:$WhatIf | Out-Null
            }
            catch {
                Write-LogMessage "Secure data folder repair step failed for ${packageName}: $_" -Level Warning
            }
        }

        try {
            Stop-AppXServices -Force -CoreOnly
        }
        catch {
            Write-LogMessage "Failed stopping services for retry on ${packageName}: $_" -Level Debug
        }

        try {
            Invoke-WindowsAppsResidualCleanup -PackageFullName $packageName -ManifestFolder $manifestFolder
            $result.ResidualsCleared = $true
        }
        catch {
            Write-LogMessage "Residual cleanup retry failed for ${packageName}: $_" -Level Warning
        }

        try {
            Start-AppXServices -CoreOnly
        }
        catch {
            Write-LogMessage "Failed to restart services for retry on ${packageName}: $_" -Level Warning
        }

        Start-Sleep -Seconds 1
        try {
            Add-AppxPackage -Register $manifestPath -DisableDevelopmentMode -ErrorAction Stop
            $result.Registered = $true
            Write-LogMessage "Successfully registered after residual retry: $packageName" -Level Success
            return $result
        }
        catch {
            $result.LastError = $_.Exception.Message
            Write-LogMessage "Residual retry failed for ${packageName}: $($_.Exception.Message)" -Level Warning
        }
    }

    if (Test-IsMissingFrameworkDependencyError -Message $errorText) {
        $details = Get-MissingFrameworkDependencyDetails -Message $errorText
        if ($details.FrameworkName) {
            Write-LogMessage "Detected missing framework dependency: $($details.FrameworkName)" -Level Warning
            try {
                $minVer = if ($details.MinimumVersion) { [version]$details.MinimumVersion } else { $null }
                Register-AppxFrameworkFromWindowsApps -FrameworkName $details.FrameworkName -MinimumVersion $minVer -Architectures $details.Architectures | Out-Null
            }
            catch {
                Write-LogMessage "Framework auto-register failed for $($details.FrameworkName): $_" -Level Warning
            }

            Start-Sleep -Seconds 2
            try {
                Add-AppxPackage -Register $manifestPath -DisableDevelopmentMode -ErrorAction Stop
                $result.Registered = $true
                Write-LogMessage "Successfully registered after framework fix: $packageName" -Level Success
                return $result
            }
            catch {
                $result.LastError = $_.Exception.Message
                Write-LogMessage "Retry after framework fix failed for ${packageName}: $($_.Exception.Message)" -Level Warning
            }
        }
    }

    return $result
}

if (-not $Package -and -not $InputLogPath) {
    $InputLogPath = Get-LatestRestoreAppXLog
}

$targets = @()

if ($Package) {
    foreach ($pkg in $Package) {
        $targets += [PSCustomObject]@{
            PackageFullName = $pkg
            ManifestPath    = $null
            ActivityId      = $null
        }
    }
}
else {
    if (-not $InputLogPath) {
        throw 'Unable to locate a log file to parse.'
    }

    Write-LogMessage "Parsing log file: $InputLogPath" -Level Debug
    $targets = Get-FailedPackagesFromLog -Path $InputLogPath
}

if (-not $targets -or $targets.Count -eq 0) {
    Write-LogMessage 'No target packages specified or discovered.' -Level Warning
    return
}

Write-LogMessage "Targeted repair starting for $($targets.Count) package(s)." -Level Info

if (-not $WhatIf) {
    try {
        Unlock-WindowsApps
    }
    catch {
        Write-LogMessage "Failed to unlock WindowsApps: $_" -Level Warning
    }
}
else {
    Write-LogMessage 'WhatIf: would unlock WindowsApps.' -Level Debug
}

$results = @()

foreach ($target in $targets) {
    $results += Invoke-TargetedPackageRepair -Target $target -WhatIf:$WhatIf
    Invoke-RepairPause -Message "Press Enter to continue (next package)"
}

if (-not $WhatIf) {
    try {
        Lock-WindowsApps
    }
    catch {
        Write-LogMessage "Failed to relock WindowsApps: $_" -Level Warning
    }
}
else {
    Write-LogMessage 'WhatIf: would relock WindowsApps.' -Level Debug
}

Write-LogMessage 'Targeted repair completed.' -Level Info
$results
