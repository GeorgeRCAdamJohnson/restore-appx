@echo off
setlocal EnableExtensions EnableDelayedExpansion

rem Run-Rebuild-Elevated-WithSmokeTest.cmd
rem Prompts for UAC and runs Restore-AppX Rebuild plus -SmokeTest.

set "SCRIPT_DIR=%~dp0"
for %%I in ("%SCRIPT_DIR%..") do set "REPO_ROOT=%%~fI"
set "SRC_DIR=%REPO_ROOT%\src"
set "PS_EXE=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"

if not exist "%SRC_DIR%\Restore-AppX.ps1" (
  echo [ERROR] Restore-AppX.ps1 not found at: "%SRC_DIR%\Restore-AppX.ps1"
  exit /b 1
)

rem Detect elevation in a Safe Mode-friendly way.
set "IS_ELEVATED="
for /f "delims=" %%G in ('whoami /groups ^| findstr /i "S-1-16-12288"') do set "IS_ELEVATED=1"
if defined IS_ELEVATED (
  echo [INFO] Already elevated. Running Restore-AppX Rebuild + SmokeTest...
  "%PS_EXE%" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%SRC_DIR%\Restore-AppX.ps1" -Rebuild -Force -SmokeTest -Verbose
  exit /b %ERRORLEVEL%
)

echo [INFO] Requesting elevation (UAC prompt)...
"%PS_EXE%" -NoLogo -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath '%PS_EXE%' -Verb RunAs -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File','%SRC_DIR%\Restore-AppX.ps1','-Rebuild','-Force','-SmokeTest','-Verbose')"

rem We can't capture the elevated process exit code from here.
exit /b 0
