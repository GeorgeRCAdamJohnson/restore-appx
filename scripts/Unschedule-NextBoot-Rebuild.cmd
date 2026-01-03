@echo off
setlocal EnableExtensions

rem Unschedule-NextBoot-Rebuild.cmd
rem Removes the RunOnce entry created by Schedule-NextBoot-Rebuild.cmd

net session >nul 2>&1
if not %ERRORLEVEL%==0 (
  echo [ERROR] Please run this as Administrator.
  exit /b 1
)

set "RUNONCE_KEY=HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce"
set "RUNONCE_NAME=RestoreAppX_Rebuild"

reg delete "%RUNONCE_KEY%" /v "%RUNONCE_NAME%" /f >nul 2>&1
if %ERRORLEVEL%==0 (
  echo [OK] Removed scheduled Restore-AppX Rebuild.
) else (
  echo [INFO] No scheduled entry found (nothing to remove).
)

exit /b 0
