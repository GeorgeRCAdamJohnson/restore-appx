<#
.SYNOPSIS
    Service Control Utility
.DESCRIPTION
    Manages Windows services related to AppX deployment and management.
#>

$script:AppXServices = @(
    'StateRepository',  # State Repository Service
    'AppXSvc',          # AppX Deployment Service
    'ClipSVC',          # Client License Service
    'InstallService',   # Microsoft Install Service (msiserver replacement)
    'AppReadiness',     # App Readiness
    'WSearch'           # Windows Search (needed for Store)
)

$script:AppXCoreServices = @(
    'StateRepository',
    'AppXSvc',
    'ClipSVC',
    'InstallService'
)

<#
.SYNOPSIS
    Stops all AppX-related services.
.PARAMETER Force
    Force stop services
#>
function Stop-AppXServices {
    [CmdletBinding()]
    param(
        [Parameter()]
        [switch]$Force,

        [Parameter()]
        [switch]$CoreOnly,
        
        [Parameter()]
        [string]$ServiceName
    )
    
    $servicesToStop = if ($ServiceName) {
        @($ServiceName)
    }
    elseif ($CoreOnly) {
        $script:AppXCoreServices
    }
    else {
        $script:AppXServices
    }
    
    foreach ($svc in $servicesToStop) {
        try {
            $service = Get-Service -Name $svc -ErrorAction SilentlyContinue
            
            if (-not $service) {
                Write-Verbose "Service '$svc' not found, skipping"
                continue
            }
            
            if ($service.Status -eq 'Running') {
                Write-Verbose "Stopping service: $svc"
                
                if ($Force) {
                    Stop-Service -Name $svc -Force -ErrorAction Stop
                }
                else {
                    Stop-Service -Name $svc -ErrorAction Stop
                }
                
                # Wait for service to stop
                $timeout = 30
                $elapsed = 0
                while ((Get-Service -Name $svc).Status -ne 'Stopped' -and $elapsed -lt $timeout) {
                    Start-Sleep -Milliseconds 500
                    $elapsed++
                }
                
                Write-Verbose "Service stopped: $svc"
            }
            else {
                Write-Verbose "Service already stopped: $svc"
            }
        }
        catch {
            Write-Warning "Failed to stop service '$svc': $_"
        }
    }
}

<#
.SYNOPSIS
    Starts all AppX-related services.
.PARAMETER ServiceName
    Specific service to start. If not provided, starts all AppX services.
#>
function Start-AppXServices {
    [CmdletBinding()]
    param(
        [Parameter()]
        [switch]$CoreOnly,

        [Parameter()]
        [string]$ServiceName
    )
    
    $servicesToStart = if ($ServiceName) {
        @($ServiceName)
    }
    elseif ($CoreOnly) {
        $script:AppXCoreServices
    }
    else {
        $script:AppXServices
    }
    
    foreach ($svc in $servicesToStart) {
        try {
            $service = Get-Service -Name $svc -ErrorAction SilentlyContinue
            
            if (-not $service) {
                Write-Verbose "Service '$svc' not found, skipping"
                continue
            }
            
            # Check if service is disabled
            if ($service.StartType -eq 'Disabled') {
                Write-Verbose "Service '$svc' is disabled, setting to Manual"
                Set-Service -Name $svc -StartupType Manual -ErrorAction SilentlyContinue
            }
            
            if ($service.Status -ne 'Running') {
                Write-Verbose "Starting service: $svc"
                Start-Service -Name $svc -ErrorAction Stop
                
                # Wait for service to start
                $timeout = 30
                $elapsed = 0
                while ((Get-Service -Name $svc).Status -ne 'Running' -and $elapsed -lt $timeout) {
                    Start-Sleep -Milliseconds 500
                    $elapsed++
                }
                
                Write-Verbose "Service started: $svc"
            }
            else {
                Write-Verbose "Service already running: $svc"
            }
        }
        catch {
            Write-Warning "Failed to start service '$svc': $_"
        }
    }
}

<#
.SYNOPSIS
    Restarts all AppX-related services.
#>
function Restart-AppXServices {
    [CmdletBinding()]
    param(
        [Parameter()]
        [switch]$CoreOnly
    )
    
    Write-Verbose "Restarting AppX services..."
    Stop-AppXServices -Force -CoreOnly:$CoreOnly
    Start-Sleep -Seconds 2
    Start-AppXServices -CoreOnly:$CoreOnly
}

<#
.SYNOPSIS
    Gets the state of AppX services.
.OUTPUTS
    Hashtable with service states
#>
function Get-AppXServiceState {
    [CmdletBinding()]
    param()
    
    $state = @{}
    
    foreach ($svc in $script:AppXServices) {
        $service = Get-Service -Name $svc -ErrorAction SilentlyContinue
        
        if ($service) {
            $state[$svc] = $service.Status
        }
        else {
            $state[$svc] = 'NotFound'
        }
    }
    
    return $state
}

<#
.SYNOPSIS
    Sets the startup type for AppX services.
.PARAMETER StartupType
    Startup type: Automatic, Manual, Disabled
#>
function Set-AppXServiceStartupType {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet('Automatic', 'Manual', 'Disabled')]
        [string]$StartupType
    )
    
    foreach ($svc in $script:AppXServices) {
        try {
            $service = Get-Service -Name $svc -ErrorAction SilentlyContinue
            
            if ($service) {
                Set-Service -Name $svc -StartupType $StartupType -ErrorAction Stop
                Write-Verbose "Set $svc startup type to: $StartupType"
            }
        }
        catch {
            Write-Warning "Failed to set startup type for '$svc': $_"
        }
    }
}

<#
.SYNOPSIS
    Saves current service states.
.OUTPUTS
    Hashtable that can be used to restore service states
#>
function Save-AppXServiceState {
    [CmdletBinding()]
    param()
    
    $savedState = @{}
    
    foreach ($svc in $script:AppXServices) {
        $service = Get-Service -Name $svc -ErrorAction SilentlyContinue
        
        if ($service) {
            $savedState[$svc] = @{
                Status = $service.Status
                StartType = $service.StartType
            }
        }
    }
    
    return $savedState
}

<#
.SYNOPSIS
    Restores previously saved service states.
.PARAMETER SavedState
    Hashtable from Save-AppXServiceState
#>
function Restore-AppXServiceState {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$SavedState
    )
    
    foreach ($svc in $SavedState.Keys) {
        try {
            $targetState = $SavedState[$svc]
            
            # Restore startup type
            Set-Service -Name $svc -StartupType $targetState.StartType -ErrorAction Stop
            
            # Restore running state
            if ($targetState.Status -eq 'Running') {
                Start-Service -Name $svc -ErrorAction SilentlyContinue
            }
            elseif ($targetState.Status -eq 'Stopped') {
                Stop-Service -Name $svc -Force -ErrorAction SilentlyContinue
            }
            
            Write-Verbose "Restored service state: $svc"
        }
        catch {
            Write-Warning "Failed to restore state for '$svc': $_"
        }
    }
}
