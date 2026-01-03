<#
.SYNOPSIS
    Post-run smoke test for Restore-AppX.
.DESCRIPTION
    Lightweight checks intended to confirm that core AppX plumbing is functional
    after a rebuild/repair: key Store/AppInstaller packages exist, core services
    exist and are running, and winget sources are present.
#>

function Invoke-RestoreAppXSmokeTest {
    [CmdletBinding()]
    param(
        [Parameter()]
        [switch]$IncludeWingetSourceList
    )

    Write-LogSection "SMOKE TEST"

    $requiredPackages = @(
        'Microsoft.WindowsStore',
        'Microsoft.StorePurchaseApp',
        'Microsoft.DesktopAppInstaller'
    )

    $optionalPackages = @(
        'Microsoft.GamingServices'
    )

    $requiredServices = @(
        'AppXSvc',
        'StateRepository',
        'ClipSVC',
        'AppReadiness'
    )

    $packageResults = @()
    foreach ($name in $requiredPackages) {
        $p = Get-AppxPackage -AllUsers -Name $name -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($p) {
            Write-LogMessage "Package OK: $name ($($p.PackageFullName))" -Level Success
            $packageResults += [pscustomobject]@{ Name = $name; Required = $true; Present = $true; Status = $p.Status; PackageFullName = $p.PackageFullName }
        }
        else {
            Write-LogMessage "Package MISSING: $name" -Level Error
            $packageResults += [pscustomobject]@{ Name = $name; Required = $true; Present = $false; Status = 'N/A'; PackageFullName = $null }
        }
    }

    foreach ($name in $optionalPackages) {
        $p = Get-AppxPackage -AllUsers -Name $name -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($p) {
            Write-LogMessage "Package OK (optional): $name ($($p.PackageFullName))" -Level Info
            $packageResults += [pscustomobject]@{ Name = $name; Required = $false; Present = $true; Status = $p.Status; PackageFullName = $p.PackageFullName }
        }
        else {
            Write-LogMessage "Package not present (optional): $name" -Level Debug
            $packageResults += [pscustomobject]@{ Name = $name; Required = $false; Present = $false; Status = 'N/A'; PackageFullName = $null }
        }
    }

    $serviceResults = @()
    foreach ($svc in $requiredServices) {
        $s = Get-Service -Name $svc -ErrorAction SilentlyContinue
        if (-not $s) {
            Write-LogMessage "Service MISSING: $svc" -Level Error
            $serviceResults += [pscustomobject]@{ Name = $svc; Present = $false; Status = 'N/A'; StartType = 'N/A' }
            continue
        }

        $ok = ($s.Status -eq 'Running')
        $lvl = if ($ok) { 'Success' } else { 'Warning' }
        Write-LogMessage "Service ${svc}: Status=$($s.Status) StartType=$($s.StartType)" -Level $lvl
        $serviceResults += [pscustomobject]@{ Name = $svc; Present = $true; Status = $s.Status; StartType = $s.StartType }
    }

    $winget = Get-Command winget -ErrorAction SilentlyContinue
    $wingetOk = $false
    $msstoreSourceOk = $null

    if ($winget) {
        $wingetOk = $true
        Write-LogMessage "winget present: $($winget.Source)" -Level Success

        if ($IncludeWingetSourceList) {
            try {
                $output = & winget source list 2>&1 | Out-String
                $hasMsStore = ($output -match '(?m)^[\s]*msstore\s')
                $hasWinget = ($output -match '(?m)^[\s]*winget\s')
                $msstoreSourceOk = $hasMsStore

                Write-LogMessage "winget sources: msstore=$hasMsStore winget=$hasWinget" -Level Info
            }
            catch {
                Write-LogMessage "winget source list failed: $_" -Level Warning
                $msstoreSourceOk = $false
            }
        }
    }
    else {
        Write-LogMessage "winget not found (Desktop App Installer may be missing or broken)" -Level Warning
    }

    $missingRequiredPackages = @($packageResults | Where-Object { $_.Required -and -not $_.Present }).Count
    $missingServices = @($serviceResults | Where-Object { -not $_.Present }).Count

    # A stopped service isn't necessarily fatal (some are demand-start), but missing is.
    $healthy = ($missingRequiredPackages -eq 0 -and $missingServices -eq 0)

    if ($healthy) {
        Write-LogMessage "Smoke test result: HEALTHY" -Level Success
    }
    else {
        Write-LogMessage "Smoke test result: UNHEALTHY (missingRequiredPackages=$missingRequiredPackages missingServices=$missingServices)" -Level Warning
    }

    return [pscustomobject]@{
        Healthy = $healthy
        RequiredPackagesMissing = $missingRequiredPackages
        ServicesMissing = $missingServices
        WingetPresent = $wingetOk
        MsStoreSourcePresent = $msstoreSourceOk
        Packages = $packageResults
        Services = $serviceResults
    }
}
