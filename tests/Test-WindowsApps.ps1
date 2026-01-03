<#
.SYNOPSIS
    Pester tests for WindowsApps module
#>

BeforeAll {
    # Import module
    $ModulePath = Join-Path $PSScriptRoot "..\src\Modules\WindowsApps.psm1"
    Import-Module $ModulePath -Force
    
    # Import dependencies
    Import-Module (Join-Path $PSScriptRoot "..\src\Utils\Logging.ps1") -Force
    Import-Module (Join-Path $PSScriptRoot "..\src\Utils\Permissions.ps1") -Force
}

Describe "WindowsApps Module Tests" {
    
    Context "Get-WindowsAppsState" {
        It "Should return state object" {
            $state = Get-WindowsAppsState
            
            $state | Should -Not -BeNullOrEmpty
            $state.Path | Should -Not -BeNullOrEmpty
            $state.Exists | Should -BeOfType [bool]
            $state.IsAccessible | Should -BeOfType [bool]
        }
        
        It "Should check WindowsApps path" {
            $state = Get-WindowsAppsState
            
            $state.Path | Should -BeLike "*WindowsApps"
        }
        
        It "Should include owner information" {
            $state = Get-WindowsAppsState
            
            $state.PSObject.Properties.Name | Should -Contain 'Owner'
        }
    }
    
    Context "Unlock-WindowsApps" {
        It "Should call permission functions" {
            Mock Take-FolderOwnership { return $true }
            Mock Grant-FolderPermissions { return $true }
            
            { Unlock-WindowsApps } | Should -Not -Throw
            
            Assert-MockCalled Take-FolderOwnership -Times 1
            Assert-MockCalled Grant-FolderPermissions -Times 1
        }
    }
    
    Context "Test-WindowsAppsIntegrity" {
        It "Should return validation results" {
            Mock Get-ChildItem { return @() }
            
            $result = Test-WindowsAppsIntegrity
            
            $result | Should -Not -BeNullOrEmpty
            $result.Valid | Should -BeOfType [bool]
            $result.IssueCount | Should -BeOfType [int]
            $result.Issues | Should -BeOfType [array]
        }
        
        It "Should detect missing manifests" {
            Mock Get-ChildItem {
                param($Path, $Filter)
                if ($Filter -eq 'AppxManifest.xml') {
                    return $null
                }
                return @([PSCustomObject]@{ Name = 'TestPackage'; FullName = 'C:\Test\TestPackage' })
            }
            
            $result = Test-WindowsAppsIntegrity
            
            $result.Issues.Count | Should -BeGreaterThan 0
        }
    }
}

Describe "WindowsApps Safety Checks" {
    
    It "Should support WhatIf for destructive operations" {
        $command = Get-Command Purge-WindowsApps
        
        $command.Parameters.ContainsKey('WhatIf') | Should -Be $true
    }
    
    It "Should support Force parameter" {
        $command = Get-Command Purge-WindowsApps
        
        $command.Parameters.ContainsKey('Force') | Should -Be $true
    }
}

Describe "System Package Restoration" {
    
    Context "Restore-SystemPackages" {
        It "Should handle missing SystemApps folder" {
            Mock Test-Path { return $false }
            
            $result = Restore-SystemPackages
            
            $result | Should -Be $false
        }
        
        It "Should attempt to register manifests" {
            Mock Test-Path { return $true }
            Mock Get-ChildItem { return @() }
            
            { Restore-SystemPackages } | Should -Not -Throw
        }
    }
}

AfterAll {
    # Cleanup
    Remove-Module WindowsApps -ErrorAction SilentlyContinue
}
