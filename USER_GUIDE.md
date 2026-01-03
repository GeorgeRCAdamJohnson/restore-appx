# Restore-AppX User Guide

> **Your complete guide to fixing Windows AppX corruption**

## 📋 Table of Contents

- [Prerequisites](#prerequisites)
- [Installation](#installation)
- [Quick Start](#quick-start)
- [Usage Modes](#usage-modes)
- [Common Scenarios](#common-scenarios)
- [Advanced Options](#advanced-options)
- [Troubleshooting](#troubleshooting)
- [FAQ](#faq)

---

## Prerequisites

### System Requirements
- **Operating System**: Windows 10 (1809+) or Windows 11
- **PowerShell**: Version 5.1 or higher (PowerShell 7+ supported)
- **Privileges**: Administrator rights required
- **Disk Space**: 500MB minimum free space for backups

### Before You Begin
⚠️ **Highly Recommended:**
1. Create a **System Restore Point**
2. Back up important data
3. Close all Store apps and Microsoft Store
4. Log out other users if possible

### Check Your PowerShell Version
```powershell
$PSVersionTable.PSVersion
```

---

## Installation

### Method 1: Download and Extract (Recommended)
1. Download the latest release from GitHub
2. Extract to a folder (e.g., `C:\Tools\Restore-AppX`)
3. Right-click on Windows PowerShell and select "Run as Administrator"
4. Navigate to the folder:
   ```powershell
   cd C:\Tools\Restore-AppX\src
   ```

### Method 2: Git Clone
```powershell
# GitHub repo
git clone https://github.com/GeorgeRCAdamJohnson/restore-appx.git
cd Restore-AppX\src
```

### Verify Installation
```powershell
Get-ChildItem -Recurse *.psm1, *.ps1
```
You should see all modules and scripts listed.

---

## Quick Start

### 🔍 Step 1: Run Diagnostics First
**Always start with diagnostics** to understand what's wrong:

```powershell
.\Restore-AppX.ps1 -Diagnose
```

**What it does:**
- Checks database corruption
- Validates manifests
- Tests registry state
- Detects VolumeID mismatches
- Provides recommended action

**Example Output:**
```
Overall Health: Critical
Recommended Action: Run with -FullReset parameter
```

### 🔧 Step 2: Choose Your Fix

Based on diagnostics results:

| Health Status | Recommended Command |
|---------------|---------------------|
| **Healthy** | No action needed |
| **Degraded** | `.\Restore-AppX.ps1 -Rebuild` |
| **Critical** | `.\Restore-AppX.ps1 -FullReset` |

### 🎯 Step 3: Execute Repair

For most issues, use **Full Reset**:
```powershell
.\Restore-AppX.ps1 -FullReset
```

---

## Safe Mode (Batch Wrapper)

If you boot into **Safe Mode** and want a simple “double-click / run from CMD” option, use:

- [Restore-AppX/scripts/SafeMode-Restore-AppX.cmd](Restore-AppX/scripts/SafeMode-Restore-AppX.cmd)

- [scripts/SafeMode-Restore-AppX.cmd](scripts/SafeMode-Restore-AppX.cmd)

### Run the default Safe Mode repair
From an **elevated** Command Prompt (Admin), in the repo root:

```bat
scripts\SafeMode-Restore-AppX.cmd
```

Default arguments are:

- `-Diagnose -Verbose`

## Safe Mode (One-shot Prep → Normal Rebuild)

If you are stuck on stubborn failures like:

- `0x80073CF6` with inner `0x800700B7` (often shown as `windows.stateExtension` / “Cannot create a file when that file already exists”)
- `0x800703FA` (“registry key marked for deletion” during rollback)

…it’s often more effective to run a **Safe Mode “prep” pass** (to clear locks/registry issues), then reboot normally and run the **full rebuild**.

Run this **once** from normal Windows (as Administrator):

```bat
scripts\Schedule-SafeMode-PrepThenRebuild.cmd
```

What it does:

- Sets the next boot to Safe Mode (minimal)
- Uses RunOnce to launch [scripts/SafeMode-PrepThenRebuild.cmd](scripts/SafeMode-PrepThenRebuild.cmd) after you log in
- Runs `Restore-AppX.ps1 -Prep`
- Disables Safe Mode boot flag
- Schedules `Restore-AppX.ps1 -Rebuild` for the next normal boot logon
- Reboots back to normal

Notes:

- Safe Mode still requires a logon; RunOnce triggers at first logon.
- You may see a UAC prompt depending on Safe Mode/UAC configuration.

### Pass custom arguments

```bat
scripts\SafeMode-Restore-AppX.cmd -Diagnose -Verbose
```

```bat
scripts\SafeMode-Restore-AppX.cmd -FullReset -Force -Verbose
```

### Safe Mode “fix what we can” (Prep mode)

In Safe Mode, you can still repair some prerequisites (registry keys + permissions) even though AppX registration can’t run:

```bat
scripts\SafeMode-Restore-AppX.cmd -Prep -Verbose
```

Notes:

- **Important:** AppX registration generally cannot run in Safe Mode because AppX-related services will refuse to start (`0x8007043C: This service cannot be started in Safe Mode`).
- Use Safe Mode mainly for **diagnostics** (and/or file/permission cleanup), then reboot normally to run `-Rebuild` / `-FullReset`.
- If you see `0x800703FA` (“registry key … marked for deletion”), a reboot is often required.
- The tool still writes its normal detailed log under `%LOCALAPPDATA%\Temp\Restore-AppX`.

### Schedule a rebuild for next normal boot

Because `-Rebuild` / `-FullReset` can’t do AppX registration in Safe Mode, you can schedule the real rebuild to run automatically after you reboot back into normal Windows:

```bat
scripts\Schedule-NextBoot-Rebuild.cmd
```

This creates a **RunOnce** entry that launches an elevated rebuild after you log in.

To cancel:

```bat
scripts\Unschedule-NextBoot-Rebuild.cmd
```

---

## Usage Modes

### 1️⃣ Diagnose Mode
**Scans your system without making changes**

```powershell
.\Restore-AppX.ps1 -Diagnose
```

**Use when:**
- You're not sure what's wrong
- You want to check system health
- Before and after repairs

**What it checks:**
- ✅ AppX database integrity
- ✅ WindowsApps folder access
- ✅ Manifest validation
- ✅ Registry keys
- ✅ VolumeID consistency
- ✅ Service status

---

### 2️⃣ Purge Mode
**Removes corrupted AppX components**

```powershell
.\Restore-AppX.ps1 -Purge
```

**⚠️ Warning:** This deletes data! Always creates backup first.

**Use when:**
- Database is severely corrupted
- Rebuilding hasn't worked
- Preparing for clean reinstall

**What it does:**
- Stops AppX services
- Backs up current database
- Deletes StateRepository files
- Cleans WindowsApps folder
- Removes user package data

**Safety features:**
- Automatic backup (unless `-SkipBackup`)
- Confirmation prompt (unless `-Force`)
- Service state restoration

---

### 3️⃣ Rebuild Mode
**Reconstructs AppX infrastructure**

```powershell
.\Restore-AppX.ps1 -Rebuild
```

**Use when:**
- After purging
- Apps won't register
- Store not working
- Deployment errors occur

**What it does:**
- Rebuilds database
- Re-registers system apps
- Restores system packages
- Repairs Microsoft Store
- Rebuilds user packages

**Options:**
```powershell
# Database only
.\Restore-AppX.ps1 -Rebuild -DatabaseOnly

# Skip user packages (faster)
.\Restore-AppX.ps1 -Rebuild -SkipUserPackages

# Critical apps only
.\Restore-AppX.ps1 -Rebuild -CriticalAppsOnly
```

---

### 4️⃣ Full Reset Mode
**Complete purge and rebuild (recommended)**

```powershell
.\Restore-AppX.ps1 -FullReset
```

**Use when:**
- Diagnostics show "Critical"
- Nothing else has worked
- Complete corruption suspected

**What it does:**
1. Runs pre-reset diagnostics
2. Purges all corrupted data
3. Rebuilds everything
4. Runs post-reset diagnostics
5. Shows before/after comparison

**Duration:** 5-15 minutes depending on system

---

### 5️⃣ Offline Mode
**Recovery from WinRE/WinPE (planned feature)**

```powershell
.\Restore-AppX.ps1 -OfflineMode -SystemDrive "E:\" -VolumeID <id>
```

**Status:** Coming in future release

---

## Common Scenarios

### Scenario 1: Microsoft Store Won't Open
**Symptoms:**
- Store app crashes immediately
- Error: "Try that again"
- Store icon missing

**Solution:**
```powershell
# Step 1: Diagnose
.\Restore-AppX.ps1 -Diagnose

# Step 2: Repair Store
.\Restore-AppX.ps1 -Rebuild -CriticalAppsOnly

# Step 3: If that fails, full reset
.\Restore-AppX.ps1 -FullReset
```

**Alternative (CMD):**
```cmd
scripts\Rebuild-SystemApps.cmd
```

---

### Scenario 2: "The app didn't start" (0x80073D02)
**Symptoms:**
- Apps won't install
- Error code: 0x80073D02
- Deployment failures

**Solution:**
```powershell
# This is usually database corruption
.\Restore-AppX.ps1 -Purge -Rebuild -Force
```

**Alternative (CMD):**
```cmd
scripts\Reset-AppXDatabase.cmd
```

---

### Scenario 3: All Apps Missing After Disk Clone
**Symptoms:**
- All Microsoft Store apps missing
- Error: "This app can't open"
- Fresh Windows installation appearance

**Cause:** VolumeID mismatch

**Solution:**
```powershell
# Check for mismatch
.\Restore-AppX.ps1 -Diagnose

# Full reset required
.\Restore-AppX.ps1 -FullReset
```

---

### Scenario 4: Xbox Gaming Services Not Working
**Symptoms:**
- Xbox Game Bar won't open
- Game Pass games won't launch
- Gaming Services errors

**Solution:**
```powershell
# Import module
Import-Module .\Modules\SystemApps.psm1

# Repair Gaming Services
Repair-GamingServices

# If that fails
.\Restore-AppX.ps1 -Rebuild
```

---

### Scenario 5: AppX Deployment Service Stuck
**Symptoms:**
- Apps stuck "Installing..."
- AppXSvc service won't start
- High CPU usage

**Solution:**
```powershell
# Force reset services and database
.\Restore-AppX.ps1 -FullReset -Force
```

---

## Advanced Options

### Custom Backup Location
```powershell
.\Restore-AppX.ps1 -Purge -BackupPath "D:\AppX-Backups"
```

### Skip Backup (Not Recommended)
```powershell
.\Restore-AppX.ps1 -Purge -SkipBackup -Force
```

### Database Only Operations
```powershell
# Purge database only
.\Restore-AppX.ps1 -Purge -DatabaseOnly

# Rebuild database only
.\Restore-AppX.ps1 -Rebuild -DatabaseOnly
```

### Skip User Packages (System Apps Only)
```powershell
.\Restore-AppX.ps1 -Rebuild -SkipUserPackages
```

### Verbose Logging
```powershell
.\Restore-AppX.ps1 -FullReset -Verbose
```

### Force Mode (Skip Confirmations)
```powershell
.\Restore-AppX.ps1 -FullReset -Force
```

---

## Using Individual Modules

### Direct Module Access
For advanced users, you can import and use modules directly:

```powershell
# Import a specific module
Import-Module .\Modules\SystemApps.psm1

# Repair just the Store
Repair-Store

# Check system apps status
Get-SystemAppsStatus

# Repair Shell Experience (Start Menu/Taskbar)
Repair-ShellExperience
```

### Available Module Functions

**AppXDatabase:**
- `Get-AppXDatabaseState`
- `Backup-AppXDatabase`
- `Purge-AppXDatabase -Force`
- `Rebuild-AppXDatabase`

**WindowsApps:**
- `Get-WindowsAppsState`
- `Unlock-WindowsApps`
- `Lock-WindowsApps`
- `Test-WindowsAppsIntegrity`

**SystemApps:**
- `Register-SystemApp -PackageName "Microsoft.WindowsStore"`
- `Register-AllSystemApps`
- `Repair-Store`
- `Repair-GamingServices`
- `Get-SystemAppsStatus`

**Diagnostics:**
- `Test-AppXCorruption`
- `Test-ManifestIntegrity`
- `Test-VolumeIDMismatch`
- `Invoke-FullDiagnostics`

---

## Troubleshooting

### ❌ Error: "Access Denied"

**Cause:** Not running as Administrator

**Solution:**
1. Right-click PowerShell
2. Select "Run as administrator"
3. Run script again

---

### ❌ Error: "Execution policy..."

**Cause:** PowerShell script execution blocked

**Solution:**
```powershell
Set-ExecutionPolicy -ExecutionPolicy Bypass -Scope Process -Force
.\Restore-AppX.ps1 -Diagnose
```

Or use CMD wrapper:
```cmd
scripts\Reset-AppXDatabase.cmd
```

---

### ❌ Error: "Database in use"

**Cause:** AppX services still running or Store apps open

**Solution:**
1. Close all Store apps
2. Log out other users
3. Run with `-Force`:
   ```powershell
   .\Restore-AppX.ps1 -FullReset -Force
   ```
4. If still failing, boot into **Safe Mode**

---

### ❌ Apps Still Not Working After Reset

**Try these steps:**

1. **Run Windows Update**
   ```powershell
   Start-Process ms-settings:windowsupdate
   ```

2. **Reset Store cache**
   ```powershell
   wsreset.exe
   ```

3. **Check Windows edition**
   - Some apps are Pro/Enterprise only
   - Gaming Services requires Home or higher

4. **Verify internet connection**
   - Store needs connectivity to complete setup

5. **Check antivirus**
   - Temporarily disable
   - Add `C:\Program Files\WindowsApps` to exclusions

---

### ❌ Script Hangs or Takes Too Long

**If script runs longer than 15 minutes:**

1. Press `Ctrl+C` to cancel
2. Restart in Safe Mode:
   - Press `Win+R`
   - Type: `msconfig`
   - Boot tab → Safe boot → Minimal
   - Restart
3. Run script in Safe Mode
4. Restart normally

---

### 📁 Where Are the Logs?

```powershell
# View current log
Get-Content $env:TEMP\Restore-AppX\Restore-AppX_*.log -Tail 50

# Follow logs live (recommended during -Rebuild -Force)
powershell -ExecutionPolicy Bypass -File .\scripts\Follow-Log.ps1

# Open log folder
explorer $env:TEMP\Restore-AppX
```

**Log location:** `C:\Users\<Username>\AppData\Local\Temp\Restore-AppX\`

---

## FAQ

### Q: Will this delete my apps?
**A:** System apps will be automatically restored. Installed apps from Store may need to be reinstalled.

### Q: Will I lose app data?
**A:** App settings and data stored in user folders are preserved. Cloud-saved data is safe.

### Q: How long does a full reset take?
**A:** Typically 5-15 minutes. Older systems may take longer.

### Q: Can I use this on Windows Server?
**A:** Not recommended. Server editions have different AppX handling.

### Q: Do I need internet?
**A:** Not for the tool itself, but Store apps need internet to reinstall.

### Q: Can I undo a reset?
**A:** Backups are created automatically. Check `C:\ProgramData\Microsoft\Windows\AppRepository\Backup_*`

### Q: What if I'm in a corporate environment?
**A:** Check with IT first. Some organizations disable AppX or manage it via GPO.

### Q: Is this safe?
**A:** Yes, but **always create a system restore point first**. The tool only modifies AppX components.

### Q: Will this fix LTSC/Enterprise apps?
**A:** LTSC editions have limited Store support by design. This tool can't add features not in your Windows edition.

### Q: Can I run this remotely?
**A:** Not recommended. Run locally for best results.

---

## 🆘 Getting Help

### Before Asking for Help:

1. **Run diagnostics:**
   ```powershell
   .\Restore-AppX.ps1 -Diagnose > diagnosis.txt
   ```

2. **Check the log:**
   ```powershell
   Get-Content $env:TEMP\Restore-AppX\Restore-AppX_*.log
   ```

3. **Get Windows version:**
   ```powershell
   winver
   ```

### Reporting Issues

Include this information:
- Windows version (from `winver`)
- Full error message
- Diagnostic output
- Log file (last 100 lines)
- What you were trying to fix

---

## 💡 Best Practices

### ✅ DO:
- Run diagnostics first
- Create system restore point
- Close all Store apps before running
- Use `-Verbose` for troubleshooting
- Keep logs for reference

### ❌ DON'T:
- Run multiple instances simultaneously
- Skip backups (unless testing)
- Interrupt during purge operations
- Use on production servers without testing
- Ignore recommended actions from diagnostics

---

## 📚 Additional Resources

- **Full Documentation:** See [README.md](../README.md)
- **Module Reference:** See individual module files in `src/Modules/`
- **Test Examples:** See `tests/` folder
- **Microsoft Docs:** [AppX Deployment](https://docs.microsoft.com/en-us/windows/win32/appxpkg/)

---

## 🎓 Understanding the Tool

### What Gets Modified?

1. **AppRepository Database**
   - Location: `C:\ProgramData\Microsoft\Windows\AppRepository\`
   - Files: `StateRepository-*.srd`

2. **WindowsApps Folder**
   - Location: `C:\Program Files\WindowsApps\`
   - Contains: All installed app packages

3. **User Package Data**
   - Location: `C:\Users\<Name>\AppData\Local\Packages\`
   - Contains: Per-user app data

4. **Registry Keys**
   - `HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Appx`
   - `HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModel`

### Services Managed

- **AppXSvc** - AppX Deployment Service
- **StateRepository** - State Repository Service
- **ClipSVC** - Client License Service (Store licensing)
- **AppReadiness** - App Readiness
- **WSearch** - Windows Search (Store integration)

---

**Made with ❤️ for the Windows sysadmin community**

*Version 1.0 | Last Updated: January 1, 2026*
