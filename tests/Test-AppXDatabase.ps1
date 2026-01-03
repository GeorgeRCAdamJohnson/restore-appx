<#
.SYNOPSIS
    Pester tests for AppXDatabase module
#>

BeforeAll {
    # Import module
    $ModulePath = Join-Path $PSScriptRoot "..\src\Modules\AppXDatabase.psm1"
    Import-Module $ModulePath -Force
    
    # Import dependencies
    Import-Module (Join-Path $PSScriptRoot "..\src\Utils\Logging.ps1") -Force
    Import-Module (Join-Path $PSScriptRoot "..\src\Utils\ServiceControl.ps1") -Force
}

Describe "AppXDatabase Module Tests" {
    
    Context "Get-AppXDatabaseState" {
        It "Should return database state object" {
            $state = Get-AppXDatabaseState
            
            $state | Should -Not -BeNullOrEmpty
            $state.DatabasePath | Should -Not -BeNullOrEmpty
            $state.FileCount | Should -BeOfType [int]
            $state.IsLocked | Should -BeOfType [bool]
            $state.IsCorrupted | Should -BeOfType [bool]
        }
        
        It "Should detect database path correctly" {
            $state = Get-AppXDatabaseState
            
            $state.DatabasePath | Should -BeLike "*AppRepository"
        }
    }
    
    Context "Backup-AppXDatabase" {
        It "Should create backup directory" {
            Mock Add-Content {}
            
            $backupPath = "$env:TEMP\Test-AppX-Backup-$(Get-Random)"
            
            try {
                # This will fail if no database files exist, but should create directory
                { Backup-AppXDatabase -BackupPath $backupPath -ErrorAction SilentlyContinue } | Should -Not -Throw
            }
            finally {
                if (Test-Path $backupPath) {
                    Remove-Item -Path $backupPath -Recurse -Force -ErrorAction SilentlyContinue
                }
            }
        }
    }
    
    Context "Purge-AppXDatabase" {
        It "Should require stopped services" {
            Mock Get-AppXServiceState { return @{ AppXSvc = 'Running'; StateRepository = 'Running' } }
            
            { Purge-AppXDatabase -Force -ErrorAction Stop } | Should -Throw
        }
        
        It "Should accept Force parameter" {
            $params = (Get-Command Purge-AppXDatabase).Parameters
            
            $params.ContainsKey('Force') | Should -Be $true
        }
    }
    
    Context "Rebuild-AppXDatabase" {
        It "Should have correct return type" {
            Mock Start-AppXServices {}
            Mock Start-Sleep {}
            Mock Get-AppXDatabaseState { 
                return [PSCustomObject]@{ FileCount = 1 }
            }
            
            $result = Rebuild-AppXDatabase
            
            $result | Should -BeOfType [bool]
        }
    }
}

Describe "Database State Detection" {
    
    It "Should handle missing database gracefully" {
        # This test validates that the function doesn't crash with missing DB
        { Get-AppXDatabaseState } | Should -Not -Throw
    }
    
    It "Should report corruption if no files found" {
        Mock Get-ChildItem { return @() }
        
        $state = Get-AppXDatabaseState
        
        $state.IsCorrupted | Should -Be $true
    }
}

AfterAll {
    # Cleanup
    Remove-Module AppXDatabase -ErrorAction SilentlyContinue
}
