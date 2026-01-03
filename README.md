# Restore-AppX

> **The tool Microsoft should have built** — A comprehensive PowerShell framework for diagnosing and repairing Windows AppX package corruption.

## 🎯 What It Does

Restore-AppX is a modular recovery toolkit designed to fix deep Windows AppX corruption that built-in tools can't handle. It safely repairs:

- **Corrupted AppRepository database** (StateRepository-*.srd)
- **Broken WindowsApps folder** (permissions, ownership, missing files)
- **Per-user package registration** failures
- **System app** corruption (Store, Xbox, Settings, etc.)
- **VolumeID mismatches** after disk cloning

## 🚀 Quick Start

### Basic Usage

```powershell
# Run diagnostics only
.\src\Restore-AppX.ps1 -Diagnose

# Full repair (recommended)
.\src\Restore-AppX.ps1 -FullReset

# Rebuild just the database
.\src\Restore-AppX.ps1 -Rebuild -DatabaseOnly

# Optional: run a quick post-rebuild smoke test
.\src\Restore-AppX.ps1 -Rebuild -Force -SmokeTest

# Purge and rebuild everything
.\src\Restore-AppX.ps1 -Purge -Rebuild
```

### From CMD (Run as Administrator)

```cmd
scripts\Reset-AppXDatabase.cmd
scripts\Rebuild-SystemApps.cmd
scripts\Offline-Recovery.cmd
```

## 📋 Features

### ✅ Diagnostic Engine
- Detects database corruption
- Validates manifest integrity
- Checks folder permissions
- Identifies VolumeID mismatches
- Tests package registration health

### 🔧 Repair Capabilities
- **Safe backup** before all operations
- **Database rebuild** from scratch
- **WindowsApps unlock** and cleanup
- **System app re-registration**
- **User package recovery**
- **Offline mode** for recovery environments

### 🛡️ Safety Features
- Automatic backups before destructive operations
- Service state restoration
- Comprehensive logging
- Rollback capability
- Dry-run mode available

## 📦 Modules

| Module | Purpose |
|--------|---------|
| **AppXDatabase.psm1** | Manage StateRepository database |
| **WindowsApps.psm1** | Handle WindowsApps folder operations |
| **UserPackages.psm1** | Repair per-user package data |
| **SystemApps.psm1** | Re-register system applications |
| **Diagnostics.psm1** | Run health checks and validation |

## 🧪 Testing

Requires Pester 5.x:

```powershell
# Install Pester if needed
Install-Module -Name Pester -Force -SkipPublisherCheck

# Run all tests
Invoke-Pester .\tests\

# Run specific test
Invoke-Pester .\tests\Test-AppXDatabase.ps1
```

## 🔍 Common Use Cases

### Scenario 1: "Windows Store won't open"
```powershell
.\src\Restore-AppX.ps1 -Diagnose
# If database corruption detected:
.\src\Restore-AppX.ps1 -Rebuild -DatabaseOnly
```

### Scenario 2: "Add-AppxPackage fails with 0x80073D02"
```powershell
# Regular rebuild
.\src\Restore-AppX.ps1 -Rebuild

# Force mode - stops running apps & removes corrupted packages
.\src\Restore-AppX.ps1 -Rebuild -Force
```

### Scenario 3: "Many apps fail to register (0x800700B7)"
```powershell
# Force mode automatically removes corrupted packages and retries
.\src\Restore-AppX.ps1 -Rebuild -Force
```

### Scenario 4: "All apps missing after disk clone"
```powershell
.\src\Restore-AppX.ps1 -OfflineMode -VolumeID <new-volume-id>
```

### Scenario 5: "AppX deployment service stuck"
```powershell
.\src\Restore-AppX.ps1 -FullReset
```

## ⚙️ Advanced Options

```powershell
# Force mode - stops running apps and removes corrupted packages
.\src\Restore-AppX.ps1 -Rebuild -Force

# Custom backup location
.\src\Restore-AppX.ps1 -Rebuild -BackupPath "D:\AppX-Backup"

# Skip user packages (system apps only)
.\src\Restore-AppX.ps1 -Rebuild -SkipUserPackages

# Verbose logging
.\src\Restore-AppX.ps1 -FullReset -Verbose

# Offline recovery mode
.\src\Restore-AppX.ps1 -OfflineMode -SystemDrive "E:\"
```

### What `-Force` Mode Does
- Stops all running AppX applications (prevents 0x80073D02 errors)
- Removes corrupted packages before registration (fixes 0x800700B7 errors)
- Skips orphaned/unsigned packages in DeletedAllUserPackages folder
- Registers main packages before resource packages (fixes dependency errors)
- **Recommended for systems with >40% app registration failures**

## 📖 Documentation

### Prerequisites
- Windows 10 1809+ or Windows 11
- PowerShell 5.1 or PowerShell 7+
- Administrator privileges
- Recommended: Create system restore point first

### What Gets Modified
- `C:\ProgramData\Microsoft\Windows\AppRepository\`
- `C:\Program Files\WindowsApps\`
- `HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Appx`
- User profiles: `AppData\Local\Packages\`

### Services Affected
- AppXSvc (AppX Deployment Service)
- StateRepository
- ClipSVC (Client License Service)
- AppReadiness
- WSearch (if needed for Store)

## 🐛 Troubleshooting

**Error: "Access Denied"**
- Run PowerShell as Administrator
- Disable antivirus temporarily
- Boot into Safe Mode if persistent

**Error: "Database in use"**
- Close all Store apps
- Log out other users
- Use `-Force` parameter

**System apps not appearing after rebuild**
- Run Windows Update
- Use `wsreset.exe`
- Check Windows edition (some apps are Pro/Enterprise only)

## 🤝 Contributing

Contributions welcome! Please:
1. Fork the repository
2. Create a feature branch
3. Add Pester tests for new functionality
4. Submit a pull request

## ⚠️ Disclaimer

This tool modifies critical Windows system files. Always:
- Create a system restore point before use
- Back up important data
- Test in a VM first if possible
- Use at your own risk

## 📜 License

MIT License - see [LICENSE](LICENSE) file for details

## 🙏 Credits

Built out of frustration with Windows AppX corruption and the lack of official Microsoft tooling to properly fix it.

## 📞 Support

- Open an issue for bugs
- Discussions for feature requests
- Wiki for extended documentation

---

**Made with ❤️ (and a lot of frustration) for the Windows sysadmin community**
