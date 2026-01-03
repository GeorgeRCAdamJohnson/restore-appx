#
# Module manifest for module 'Restore-AppX'
#

@{
    # Script module or binary module file associated with this manifest.
    RootModule = 'Restore-AppX.ps1'
    
    # Version number of this module.
    ModuleVersion = '1.0.0'
    
    # ID used to uniquely identify this module
    GUID = 'a1b2c3d4-e5f6-7890-abcd-ef1234567890'
    
    # Author of this module
    Author = 'Restore-AppX Contributors'
    
    # Company or vendor of this module
    CompanyName = 'Community'
    
    # Copyright statement for this module
    Copyright = '(c) 2026 Restore-AppX Contributors. All rights reserved.'
    
    # Description of the functionality provided by this module
    Description = 'Comprehensive PowerShell framework for diagnosing and repairing Windows AppX package corruption. Handles corrupted AppRepository database, WindowsApps folder issues, and system app registration failures.'
    
    # Minimum version of the PowerShell engine required by this module
    PowerShellVersion = '5.1'
    
    # Modules that must be imported into the global environment prior to importing this module
    RequiredModules = @()
    
    # Assemblies that must be loaded prior to importing this module
    RequiredAssemblies = @()
    
    # Script files (.ps1) that are run in the caller's environment prior to importing this module.
    ScriptsToProcess = @()
    
    # Type files (.ps1xml) to be loaded when importing this module
    TypesToProcess = @()
    
    # Format files (.ps1xml) to be loaded when importing this module
    FormatsToProcess = @()
    
    # Modules to import as nested modules of the module specified in RootModule/ModuleToProcess
    NestedModules = @(
        'Modules\AppXDatabase.psm1',
        'Modules\WindowsApps.psm1',
        'Modules\UserPackages.psm1',
        'Modules\SystemApps.psm1',
        'Modules\Diagnostics.psm1',
        'Utils\Logging.ps1',
        'Utils\Permissions.ps1',
        'Utils\ServiceControl.ps1'
    )
    
    # Functions to export from this module
    FunctionsToExport = @(
        # AppXDatabase functions
        'Get-AppXDatabaseState',
        'Backup-AppXDatabase',
        'Purge-AppXDatabase',
        'Rebuild-AppXDatabase',
        'Repair-AppXDatabasePermissions',
        
        # WindowsApps functions
        'Get-WindowsAppsState',
        'Unlock-WindowsApps',
        'Lock-WindowsApps',
        'Purge-WindowsApps',
        'Restore-SystemPackages',
        'Test-WindowsAppsIntegrity',
        
        # UserPackages functions
        'Get-UserPackagesState',
        'Purge-UserPackages',
        'Rebuild-UserPackages',
        'Get-UserInstalledPackages',
        'Repair-UserPackageRegistration',
        
        # SystemApps functions
        'Register-SystemApp',
        'Register-AllSystemApps',
        'Repair-Store',
        'Repair-GamingServices',
        'Get-SystemAppsStatus',
        'Repair-ShellExperience',
        
        # Diagnostics functions
        'Test-AppXCorruption',
        'Test-ManifestIntegrity',
        'Test-RegistryState',
        'Test-VolumeIDMismatch',
        'Invoke-FullDiagnostics',
        
        # Logging functions
        'Write-LogMessage',
        'Write-LogSection',
        'Enable-VerboseLogging',
        'Get-LogFilePath',
        'Clear-OldLogs',
        'Export-LogFile',
        
        # Permissions functions
        'Take-FolderOwnership',
        'Grant-FolderPermissions',
        'Remove-FolderPermissions',
        'Set-FolderOwner',
        'Reset-FolderPermissions',
        'Test-WriteAccess',
        
        # ServiceControl functions
        'Stop-AppXServices',
        'Start-AppXServices',
        'Restart-AppXServices',
        'Get-AppXServiceState',
        'Set-AppXServiceStartupType',
        'Save-AppXServiceState',
        'Restore-AppXServiceState'
    )
    
    # Cmdlets to export from this module
    CmdletsToExport = @()
    
    # Variables to export from this module
    VariablesToExport = @()
    
    # Aliases to export from this module
    AliasesToExport = @()
    
    # List of all modules packaged with this module
    ModuleList = @()
    
    # List of all files packaged with this module
    FileList = @()
    
    # Private data to pass to the module specified in RootModule/ModuleToProcess
    PrivateData = @{
        PSData = @{
            # Tags applied to this module. These help with module discovery in online galleries.
            Tags = @('AppX', 'Windows', 'Repair', 'Recovery', 'Store', 'WindowsApps', 'Diagnostics', 'System', 'Administration')
            
            # A URL to the license for this module.
            LicenseUri = 'https://github.com/your-org/Restore-AppX/blob/main/LICENSE'
            
            # A URL to the main website for this project.
            ProjectUri = 'https://github.com/your-org/Restore-AppX'
            
            # A URL to an icon representing this module.
            IconUri = ''
            
            # ReleaseNotes of this module
            ReleaseNotes = @'
Version 1.0.0 - Initial Release
- Comprehensive AppX corruption diagnostics
- Database purge and rebuild functionality
- WindowsApps folder management
- User package recovery
- System app re-registration
- Store and Gaming Services repair
- Full reset capability
- Extensive logging and error handling
'@
            
            # Prerelease string of this module
            # Prerelease = ''
            
            # Flag to indicate whether the module requires explicit user acceptance for install/update/save
            # RequireLicenseAcceptance = $false
            
            # External dependent modules of this module
            # ExternalModuleDependencies = @()
        }
    }
    
    # HelpInfo URI of this module
    HelpInfoURI = 'https://github.com/your-org/Restore-AppX/wiki'
    
    # Default prefix for commands exported from this module. Override the default prefix using Import-Module -Prefix.
    # DefaultCommandPrefix = ''
}
