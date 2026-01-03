@echo off
setlocal EnableExtensions

set "SAFEBOOT_KIND=minimal"
if /I "%~1"=="--network" set "SAFEBOOT_KIND=network"

rem Always log to a temp file so output is recoverable even if the window closes.
set "LOG_DIR=%TEMP%\Restore-AppX"
if not exist "%LOG_DIR%" mkdir "%LOG_DIR%" >nul 2>&1
set "LOG_FILE=%LOG_DIR%\Schedule-SafeMode-PrepThenRebuild.log"
echo [INFO] Logging to: "%LOG_FILE%"
>>"%LOG_FILE%" echo =====================================================================
>>"%LOG_FILE%" echo Schedule-SafeMode-PrepThenRebuild starting
>>"%LOG_FILE%" echo =====================================================================

rem Schedule-SafeMode-PrepThenRebuild.cmd
rem Arms the system to boot into Safe Mode (minimal) once, run Restore-AppX Prep,
rem then automatically return to normal boot and run Restore-AppX Rebuild.
rem
rem This is designed for cases where AppX/StateRepository are locked in normal mode
rem or you see 0x800703FA (registry key marked for deletion) / stubborn stateExtension issues.

set "SCRIPT_DIR=%~dp0"
pushd "%SCRIPT_DIR%.." >nul 2>&1
set "REPO_ROOT=%CD%"
popd >nul 2>&1
set "SAFE_RUNNER=%REPO_ROOT%\scripts\SafeMode-PrepThenRebuild.cmd"

if not exist "%SAFE_RUNNER%" goto :RunnerMissing

rem Detect elevation in a Safe Mode-friendly way.
whoami /groups | findstr /i "S-1-16-12288" >nul
if errorlevel 1 goto :NotElevated

echo =====================================================================
echo Restore-AppX: Safe Mode Prep ^> Normal Mode Rebuild (One-shot)
echo Repo root: "%REPO_ROOT%"
echo =====================================================================
echo.
echo [INFO] Setting next boot to Safe Mode (%SAFEBOOT_KIND%)...
bcdedit /set {current} safeboot %SAFEBOOT_KIND% >>"%LOG_FILE%" 2>&1
if errorlevel 1 goto :BcdEditFailed

rem Use Safe Mode with Command Prompt to avoid Explorer/ShellHost instability.
echo [INFO] Enabling Safe Mode alternate shell (Command Prompt)...
bcdedit /set {current} safebootalternateshell yes >>"%LOG_FILE%" 2>&1
rem best-effort; don't hard fail if this is unsupported

echo [INFO] Creating RunOnce entry to execute Safe Mode runner at next logon...
reg add "HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce" /v "RestoreAppX_SafeModePrep" /t REG_SZ /d "%SAFE_RUNNER%" /f >>"%LOG_FILE%" 2>&1
if errorlevel 1 goto :RunOnceFailed

echo.
echo [OK] Armed.
echo [OK] Armed.>>"%LOG_FILE%" 2>&1
echo.
echo Next steps:
echo  1) The machine will reboot into Safe Mode (%SAFEBOOT_KIND%) with Command Prompt.
echo  2) Log in (RunOnce triggers at first logon).
echo  3) The Safe Mode runner will run Prep, then reboot to normal and run Rebuild.
echo.
echo Rebooting now...
echo [INFO] Rebooting now...>>"%LOG_FILE%" 2>&1
shutdown /r /t 5 >>"%LOG_FILE%" 2>&1
exit /b 0

:RunnerMissing
echo [ERROR] Safe mode runner not found:
echo         "%SAFE_RUNNER%"
echo         Repo may be incomplete.
>>"%LOG_FILE%" echo [ERROR] Safe mode runner not found: "%SAFE_RUNNER%"
>>"%LOG_FILE%" echo         Repo may be incomplete.
pause
exit /b 1

:NotElevated
echo [INFO] Requesting elevation (UAC prompt)...
>>"%LOG_FILE%" echo [INFO] Requesting elevation (UAC prompt)...
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath $env:ComSpec -Verb RunAs -ArgumentList '/c','%~f0'"
exit /b 0

:BcdEditFailed
set "RC=%ERRORLEVEL%"
echo [ERROR] Failed to set safeboot. Are you running as admin?
>>"%LOG_FILE%" echo [ERROR] Failed to set safeboot. ExitCode=%RC%
pause
exit /b %RC%

:RunOnceFailed
set "RC=%ERRORLEVEL%"
echo [ERROR] Failed to set RunOnce entry.
>>"%LOG_FILE%" echo [ERROR] Failed to set RunOnce entry. ExitCode=%RC%
pause
exit /b %RC%
