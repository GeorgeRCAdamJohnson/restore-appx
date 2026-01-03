@echo off
setlocal EnableExtensions EnableDelayedExpansion

rem Run-PrepAsSystem-Elevated.cmd
rem Prompts for UAC (if needed), then runs Restore-AppX Prep as SYSTEM via a temporary scheduled task.

set "SCRIPT_DIR=%~dp0"
for %%I in ("%SCRIPT_DIR%..") do set "REPO_ROOT=%%~fI"
set "SRC_DIR=%REPO_ROOT%\src"
set "PS_EXE=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
set "TASK_NAME=RestoreAppX_PrepAsSystem_Temp"
set "TASK_RUNNER=%REPO_ROOT%\scripts\Task-Prep-OnBoot.cmd"

set "SELF=%~f0"
set "ELEVATED_CALL="
if /I "%~1"=="--elevated" set "ELEVATED_CALL=1"
set "NO_PAUSE="
if /I "%~1"=="--nopause" set "NO_PAUSE=1"
if /I "%~2"=="--nopause" set "NO_PAUSE=1"
if /I "%~2"=="--elevated" set "ELEVATED_CALL=1"

if not exist "%SRC_DIR%\Restore-AppX.ps1" (
  echo [ERROR] Restore-AppX.ps1 not found at: "%SRC_DIR%\Restore-AppX.ps1"
  if not defined NO_PAUSE pause
  exit /b 1
)

if not exist "%TASK_RUNNER%" (
  echo [ERROR] Task runner not found at: "%TASK_RUNNER%"
  if not defined NO_PAUSE pause
  exit /b 1
)

rem Detect elevation (works in Safe Mode too).
set "IS_ELEVATED="
for /f "delims=" %%G in ('whoami /groups ^| findstr /i "S-1-16-12288"') do set "IS_ELEVATED=1"

if defined IS_ELEVATED goto :DO_WORK

if defined ELEVATED_CALL (
  echo [ERROR] Elevation failed even though --elevated was supplied.
  echo         Try right-clicking this file and choosing "Run as administrator".
  if not defined NO_PAUSE pause
  exit /b 1
)

echo [INFO] Requesting elevation (UAC prompt)...
"%PS_EXE%" -NoLogo -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath '%ComSpec%' -Verb RunAs -ArgumentList @('/c',('""{0}"" --elevated' -f '%SELF%'))"
exit /b 0

:DO_WORK
rem Ensure Task Scheduler is running (normal mode expected here).
sc query Schedule | findstr /i "RUNNING" >nul 2>&1
if not %ERRORLEVEL%==0 (
  echo [ERROR] Task Scheduler service is not running.
  echo         Reboot normally, then run this again.
  if not defined NO_PAUSE pause
  exit /b 1
)

echo [INFO] Creating temporary SYSTEM task: %TASK_NAME%
schtasks /Delete /TN "%TASK_NAME%" /F >nul 2>&1
schtasks /Create /TN "%TASK_NAME%" /SC ONSTART /RU "SYSTEM" /RL HIGHEST /TR "\"%TASK_RUNNER%\"" /F >nul
if not %ERRORLEVEL%==0 (
  echo [ERROR] Failed to create SYSTEM task. Exit code: %ERRORLEVEL%
  if not defined NO_PAUSE pause
  exit /b %ERRORLEVEL%
)

echo [INFO] Running SYSTEM task now...
schtasks /Run /TN "%TASK_NAME%" >nul

echo [INFO] Waiting for task completion (up to 5 minutes)...
set /a WAIT_SECS=300
:WAIT_LOOP
for /f "delims=" %%S in ('schtasks /Query /TN "%TASK_NAME%" /FO LIST ^| findstr /i "Status:"') do set "TS=%%S"
echo   %TS%
echo %TS% | findstr /i "Running" >nul
if %ERRORLEVEL%==0 (
  if %WAIT_SECS% LEQ 0 goto :WAIT_DONE
  timeout /t 5 /nobreak >nul
  set /a WAIT_SECS-=5
  goto :WAIT_LOOP
)

:WAIT_DONE
echo.
schtasks /Query /TN "%TASK_NAME%" /V /FO LIST

echo [INFO] Cleaning up temporary task...
schtasks /Delete /TN "%TASK_NAME%" /F >nul 2>&1

echo.
echo Done. Check the log folder:
echo   %TEMP%\Restore-AppX
echo   C:\Windows\Temp\Restore-AppX
if not defined NO_PAUSE pause
exit /b 0
