@echo off
REM Reset-AppXDatabase.cmd
REM Quick wrapper to purge and rebuild the AppX database

echo ========================================
echo   AppX Database Reset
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
echo  - Stop AppX services
echo  - Backup current database
echo  - Delete corrupted database
echo  - Rebuild from scratch
echo.
echo Press any key to continue or Ctrl+C to cancel...
pause >nul

echo.
echo Running Restore-AppX...
PowerShell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\src\Restore-AppX.ps1" -Purge -Rebuild -Force

if %errorLevel% equ 0 (
    echo.
    echo ========================================
    echo   Database reset completed successfully
    echo ========================================
) else (
    echo.
    echo ========================================
    echo   An error occurred
    echo ========================================
)

echo.
pause
