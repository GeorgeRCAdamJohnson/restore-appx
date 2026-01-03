@echo off
setlocal EnableExtensions

rem Schedule-NextBoot-Rebuild.cmd
rem Creates a RunOnce entry to launch Restore-AppX Rebuild on the next normal boot.

net session >nul 2>&1
if not %ERRORLEVEL%==0 (
  echo [ERROR] Please run this as Administrator.
  echo         Right-click CMD/PowerShell ^> Run as administrator.
  exit /b 1
)

set "SCRIPT_DIR=%~dp0"
for %%I in ("%SCRIPT_DIR%..") do set "REPO_ROOT=%%~fI"
set "RUNNER=%REPO_ROOT%\scripts\Run-Rebuild-Elevated.cmd"

if not exist "%RUNNER%" (
  echo [ERROR] Runner not found: "%RUNNER%"
  exit /b 1
)

set "RUNONCE_KEY=HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce"
set "RUNONCE_NAME=RestoreAppX_Rebuild"

rem Use cmd.exe /c to run the runner. Extra quoting is required by reg.exe.
reg add "%RUNONCE_KEY%" /v "%RUNONCE_NAME%" /t REG_SZ /d "cmd.exe /c \"\"%RUNNER%\"\"" /f >nul
if not %ERRORLEVEL%==0 (
  echo [ERROR] Failed to write RunOnce entry.
  exit /b 1
)

echo [OK] Scheduled Restore-AppX Rebuild for next boot.
echo      It will run after you log into normal Windows.
echo      You will likely get a UAC prompt to allow elevation.
echo.
echo To remove the schedule:
echo   scripts\Unschedule-NextBoot-Rebuild.cmd

exit /b 0
