@echo off
REM Rebuild-SystemApps.cmd
REM Re-registers all system apps without purging data

echo ========================================
echo   Rebuild System Apps
echo ========================================
echo.

REM Check for admin rights
net session >nul 2>&1
if %errorLevel% neq 0 (
    echo ERROR: This script requires Administrator privileges.
    echo Right-click and select "Run as administrator"
    echo.
    pause
    exit /b 1
)

echo This will:
echo  - Re-register all system apps
echo  - Repair Windows Store
echo  - Repair Gaming Services
echo  - No data will be deleted
echo.
echo Press any key to continue or Ctrl+C to cancel...
pause >nul

echo.
echo Running Restore-AppX...
PowerShell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\src\Restore-AppX.ps1" -Rebuild -SkipUserPackages

if %errorLevel% equ 0 (
    echo.
    echo ========================================
    echo   System apps rebuild completed
    echo ========================================
    echo.
    echo Try opening the Microsoft Store now.
) else (
    echo.
    echo ========================================
    echo   An error occurred
    echo ========================================
)

echo.
pause
