<#
.SYNOPSIS
    Pester tests for SystemApps module
#>

BeforeAll {
    # Import module
    $ModulePath = Join-Path $PSScriptRoot "..\src\Modules\SystemApps.psm1"
    Import-Module $ModulePath -Force
    
    # Import dependencies
    Import-Module (Join-Path $PSScriptRoot "..\src\Utils\Logging.ps1") -Force
}

Describe "SystemApps Module Tests" {
    
    Context "Register-SystemApp" {
        It "Should accept PackageName parameter" {
            Mock Get-ChildItem { return $null }
            
            $result = Register-SystemApp -PackageName "Microsoft.WindowsStore"
            
            $result | Should -BeOfType [bool]
        }
        
        It "Should accept ManifestPath parameter" {
            Mock Add-AppxPackage {}
            Mock Test-Path { return $true }
            
            $testManifest = "$env:TEMP\AppxManifest.xml"
            
            { Register-SystemApp -ManifestPath $testManifest } | Should -Not -Throw
        }
        
        It "Should return false if manifest not found" {
            Mock Get-ChildItem { return $null }
            
            $result = Register-SystemApp -PackageName "NonExistent.Package"
            
            $result | Should -Be $false
        }
    }
    
    Context "Register-AllSystemApps" {
        It "Should return summary object" {
            Mock Get-ChildItem { return @() }
            
            $result = Register-AllSystemApps
            
            $result | Should -Not -BeNullOrEmpty
            $result.Success | Should -BeOfType [int]
            $result.Failed | Should -BeOfType [int]
            $result.Total | Should -BeOfType [int]
        }
        
        It "Should support CriticalOnly switch" {
            Mock Register-SystemApp { return $true }
            
            { Register-AllSystemApps -CriticalOnly } | Should -Not -Throw
        }
    }
    
    Context "Get-SystemAppsStatus" {
        It "Should return status for critical apps" {
            Mock Get-AppxPackage { return $null }
            
            $status = Get-SystemAppsStatus
            
            $status | Should -Not -BeNullOrEmpty
            $status[0].AppName | Should -Not -BeNullOrEmpty
            $status[0].Installed | Should -BeOfType [bool]
        }
        
        It "Should check multiple apps" {
            Mock Get-AppxPackage { return $null }
            
            $status = Get-SystemAppsStatus
            
            $status.Count | Should -BeGreaterThan 1
        }
    }
}

Describe "Specialized Repair Functions" {
    
    Context "Repair-Store" {
        It "Should attempt Store repair" {
            Mock Start-Process {}
            Mock Register-SystemApp { return $true }
            
            $result = Repair-Store
            
            $result | Should -BeOfType [bool]
        }
        
        It "Should register Store-related packages" {
            Mock Start-Process {}
            Mock Register-SystemApp { return $true }
            
            Repair-Store
            
            Assert-MockCalled Register-SystemApp -Times 2 -Scope It
        }
    }
    
    Context "Repair-GamingServices" {
        It "Should register Xbox packages" {
            Mock Register-SystemApp { return $true }
            
            $result = Repair-GamingServices
            
            $result | Should -BeOfType [bool]
        }
        
        It "Should handle registration failures gracefully" {
            Mock Register-SystemApp { return $false }
            
            { Repair-GamingServices } | Should -Not -Throw
        }
    }
    
    Context "Repair-ShellExperience" {
        It "Should register shell components" {
            Mock Register-SystemApp { return $true }
            
            $result = Repair-ShellExperience
            
            $result | Should -BeOfType [bool]
            Assert-MockCalled Register-SystemApp -AtLeast -Times 1
        }
    }
}

Describe "App Registration Logic" {
    
    It "Should search both WindowsApps and SystemApps folders" {
        $searchLocations = 0
        Mock Get-ChildItem {
            param($Path)
            $searchLocations++
            return $null
        }
        
        Register-SystemApp -PackageName "Test.Package"
        
        $searchLocations | Should -BeGreaterThan 1
    }
}

AfterAll {
    # Cleanup
    Remove-Module SystemApps -ErrorAction SilentlyContinue
}
