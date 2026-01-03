@echo off
setlocal EnableExtensions EnableDelayedExpansion

rem Task-Prep-OnBoot.cmd
rem Runs Restore-AppX Prep, then removes the scheduled task (one-shot behavior).

set "SCRIPT_DIR=%~dp0"
for %%I in ("%SCRIPT_DIR%..") do set "REPO_ROOT=%%~fI"
set "SRC_DIR=%REPO_ROOT%\src"
set "PS_EXE=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
set "TASK_NAME=RestoreAppX_Prep"

"%PS_EXE%" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%SRC_DIR%\Restore-AppX.ps1" -Prep -Verbose
set "RC=%ERRORLEVEL%"

rem Delete task after run (best-effort)
schtasks /Delete /TN "%TASK_NAME%" /F >nul 2>&1

exit /b %RC%
