@echo off
setlocal EnableExtensions EnableDelayedExpansion

rem Run-Prep-Elevated.cmd
rem Helper to prompt for UAC and run Restore-AppX Prep (Safe Mode-friendly prerequisite repairs).

set "SCRIPT_DIR=%~dp0"
for %%I in ("%SCRIPT_DIR%..") do set "REPO_ROOT=%%~fI"
set "SRC_DIR=%REPO_ROOT%\src"
set "PS_EXE=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"

set "SELF=%~f0"
set "ELEVATED_CALL="
if /I "%~1"=="--elevated" set "ELEVATED_CALL=1"

if not exist "%SRC_DIR%\Restore-AppX.ps1" (
  echo [ERROR] Restore-AppX.ps1 not found at: "%SRC_DIR%\Restore-AppX.ps1"
  exit /b 1
)

rem Detect elevation in a Safe Mode-friendly way.
rem `net session` is unreliable in Safe Mode because LanmanServer may be disabled.
set "IS_ELEVATED="
for /f "delims=" %%G in ('whoami /groups ^| findstr /i "S-1-16-12288"') do set "IS_ELEVATED=1"
if defined IS_ELEVATED goto :RUN_PREP

if defined ELEVATED_CALL (
  echo [ERROR] Elevation failed even though --elevated was supplied.
  echo         Try right-clicking this file and choosing "Run as administrator".
  pause
  exit /b 1
)

echo [INFO] Requesting elevation (UAC prompt)...
"%PS_EXE%" -NoLogo -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath '%ComSpec%' -Verb RunAs -ArgumentList @('/c',('""{0}"" --elevated' -f '%SELF%'))"

rem We can't capture the elevated process exit code from here.
exit /b 0

:RUN_PREP
echo [INFO] Running Restore-AppX Prep...
"%PS_EXE%" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%SRC_DIR%\Restore-AppX.ps1" -Prep -Verbose
set "RC=%ERRORLEVEL%"
echo.
echo Restore-AppX Prep exit code: %RC%
echo.
echo Press any key to close this window...
pause >nul
exit /b %RC%
