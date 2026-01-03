@echo off
setlocal EnableExtensions EnableDelayedExpansion

rem Schedule-NextBoot-Prep.cmd
rem Creates a one-time Scheduled Task (SYSTEM) to run Restore-AppX Prep on next normal boot.

set "SCRIPT_DIR=%~dp0"
for %%I in ("%SCRIPT_DIR%..") do set "REPO_ROOT=%%~fI"
set "SRC_DIR=%REPO_ROOT%\src"
set "PS_EXE=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
set "TASK_NAME=RestoreAppX_Prep"
set "TASK_RUNNER=%REPO_ROOT%\scripts\Task-Prep-OnBoot.cmd"
set "RUNONCE_NAME=RestoreAppX_PrepAsSystem"
set "RUNONCE_HELPER=%REPO_ROOT%\scripts\Run-PrepAsSystem-Elevated.cmd"

if not exist "%SRC_DIR%\Restore-AppX.ps1" (
  echo [ERROR] Restore-AppX.ps1 not found at: "%SRC_DIR%\Restore-AppX.ps1"
  exit /b 1
)

if not exist "%TASK_RUNNER%" (
  echo [ERROR] Task runner not found at: "%TASK_RUNNER%"
  exit /b 1
)

if not exist "%RUNONCE_HELPER%" (
  echo [ERROR] RunOnce helper not found at: "%RUNONCE_HELPER%"
  exit /b 1
)

rem If Task Scheduler can't run in this boot (common in Safe Mode), fall back to RunOnce.
sc query Schedule >nul 2>&1
if not %ERRORLEVEL%==0 goto :USE_RUNONCE

for /f "tokens=3" %%S in ('sc query Schedule ^| findstr /i "STATE"') do set "SVC_STATE=%%S"
if /I not "%SVC_STATE%"=="RUNNING" goto :USE_RUNONCE

rem Best-effort cleanup of any existing task.
schtasks /Delete /TN "%TASK_NAME%" /F >nul 2>&1

echo [INFO] Scheduling %TASK_NAME% to run at next normal boot (SYSTEM)...
schtasks /Create /TN "%TASK_NAME%" /SC ONSTART /RU "SYSTEM" /RL HIGHEST /TR "\"%TASK_RUNNER%\"" >nul
if not %ERRORLEVEL%==0 (
  echo [ERROR] Failed to create scheduled task. Exit code: %ERRORLEVEL%
  echo         Try running this from an elevated prompt.
  exit /b %ERRORLEVEL%
)

echo [SUCCESS] Scheduled task created.
echo         It will run once on next normal boot and delete itself.
echo         After reboot, check the log folder:
echo           %TEMP%\Restore-AppX
echo           C:\Windows\Temp\Restore-AppX
exit /b 0

:USE_RUNONCE
echo [WARN] Task Scheduler service is not available right now (likely Safe Mode).
echo        Scheduling a RunOnce entry instead; it will prompt for UAC on next normal logon,
echo        then run Prep as SYSTEM (via a temporary scheduled task).

reg add "HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce" /v "%RUNONCE_NAME%" /t REG_SZ /d "\"%RUNONCE_HELPER%\"" /f >nul
if not %ERRORLEVEL%==0 (
  echo [ERROR] Failed to set RunOnce entry. Exit code: %ERRORLEVEL%
  echo         Try running this from an elevated prompt.
  exit /b %ERRORLEVEL%
)

echo [SUCCESS] RunOnce entry created: %RUNONCE_NAME%
echo         Next normal boot/logon: accept UAC prompt to run Prep as SYSTEM.
exit /b 0
