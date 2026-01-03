<#
.SYNOPSIS
    AppX Deployment Log Helpers
.DESCRIPTION
    Extracts AppX Deployment ActivityId from error text and writes `Get-AppPackageLog -ActivityID` output
    into the Restore-AppX log file (with timeout + truncation to avoid hangs).
#>

function Get-AppxActivityIdFromText {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Text
    )

    if ([string]::IsNullOrWhiteSpace($Text)) {
        return $null
    }

    # Some error text wraps GUIDs across line breaks (e.g., "...-abcd-\r\n1234...").
    # Normalize whitespace around the final GUID segment so we can match reliably.
    $normalized = $Text
    $normalized = [regex]::Replace(
        $normalized,
        '([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-)\s+([0-9a-fA-F]{12})',
        '$1$2'
    )

    $patterns = @(
        'ActivityId\]\s*([0-9a-fA-F-]{36})',
        'ActivityID\]\s*([0-9a-fA-F-]{36})',
        'ActivityId\s+([0-9a-fA-F-]{36})',
        'ActivityID\s+([0-9a-fA-F-]{36})'
    )

    foreach ($pattern in $patterns) {
        $m = [regex]::Match($normalized, $pattern)
        if ($m.Success) {
            return $m.Groups[1].Value
        }
    }

    return $null
}

function Write-AppxActivityLogFromText {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$ErrorText,

        [Parameter()]
        [string]$Context,

        [Parameter()]
        [ValidateRange(5, 500)]
        [int]$MaxLines = 120,

        [Parameter()]
        [ValidateRange(5, 120)]
        [int]$TimeoutSeconds = 20
    )

    if (-not (Get-Command Write-LogMessage -ErrorAction SilentlyContinue)) {
        return
    }

    $activityId = Get-AppxActivityIdFromText -Text $ErrorText
    if (-not $activityId) {
        return
    }

    if (-not (Get-Command Get-AppPackageLog -ErrorAction SilentlyContinue)) {
        Write-LogMessage "ActivityId detected ($activityId) but Get-AppPackageLog is not available in this session" -Level Debug
        return
    }

    $ctx = if ([string]::IsNullOrWhiteSpace($Context)) { "AppX deployment" } else { $Context }
    Write-LogMessage ("=" * 70) -Level Debug
    Write-LogMessage "AppX Deployment Details (ActivityId: $activityId)" -Level Debug
    Write-LogMessage "Context: $ctx" -Level Debug

    $job = $null
    try {
        $job = Start-Job -ScriptBlock {
            param($id)
            Get-AppPackageLog -ActivityID $id -ErrorAction SilentlyContinue | Out-String -Width 4096
        } -ArgumentList @($activityId)

        $null = Wait-Job -Job $job -Timeout $TimeoutSeconds
        if ($job.State -ne 'Completed') {
            Stop-Job -Job $job -Force -ErrorAction SilentlyContinue
            Remove-Job -Job $job -Force -ErrorAction SilentlyContinue
            Write-LogMessage "Get-AppPackageLog timed out after ${TimeoutSeconds}s for ActivityId: $activityId" -Level Warning
            Write-LogMessage ("=" * 70) -Level Debug
            return
        }

        $raw = Receive-Job -Job $job -ErrorAction SilentlyContinue
        Remove-Job -Job $job -Force -ErrorAction SilentlyContinue

        if ([string]::IsNullOrWhiteSpace($raw)) {
            Write-LogMessage "Get-AppPackageLog returned no details for ActivityId: $activityId" -Level Debug
            Write-LogMessage ("=" * 70) -Level Debug
            return
        }

        $lines = @($raw -split "`r?`n")
        $emitted = 0
        foreach ($line in $lines) {
            if ($emitted -ge $MaxLines) {
                break
            }
            if ([string]::IsNullOrWhiteSpace($line)) {
                continue
            }
            Write-LogMessage "  $line" -Level Debug
            $emitted++
        }

        if ($lines.Count -gt $MaxLines) {
            Write-LogMessage "  ... (truncated: $($lines.Count - $MaxLines) more line(s))" -Level Debug
        }

        Write-LogMessage ("=" * 70) -Level Debug
    }
    catch {
        if ($job) {
            Stop-Job -Job $job -Force -ErrorAction SilentlyContinue
            Remove-Job -Job $job -Force -ErrorAction SilentlyContinue
        }
        Write-LogMessage "Failed to capture Get-AppPackageLog for ActivityId ${activityId}: $_" -Level Debug
        Write-LogMessage ("=" * 70) -Level Debug
    }
}
