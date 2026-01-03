@echo off
setlocal EnableExtensions EnableDelayedExpansion

rem Task-Rebuild-OnBoot.cmd
rem Runs Restore-AppX Rebuild (as SYSTEM), then removes the scheduled task (one-shot behavior).

set "SCRIPT_DIR=%~dp0"
for %%I in ("%SCRIPT_DIR%..") do set "REPO_ROOT=%%~fI"
set "SRC_DIR=%REPO_ROOT%\src"
set "PS_EXE=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
set "TASK_NAME=RestoreAppX_RebuildOnBoot"

set "LOG_DIR=%SystemRoot%\Temp\Restore-AppX"
if not exist "%LOG_DIR%" mkdir "%LOG_DIR%" >nul 2>&1
set "LOG_FILE=%LOG_DIR%\Task-Rebuild-OnBoot.log"

>>"%LOG_FILE%" echo =====================================================================
>>"%LOG_FILE%" echo Task-Rebuild-OnBoot starting
>>"%LOG_FILE%" echo Time: %DATE% %TIME%
>>"%LOG_FILE%" echo Repo: %REPO_ROOT%
>>"%LOG_FILE%" echo =====================================================================

"%PS_EXE%" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%SRC_DIR%\Restore-AppX.ps1" -Rebuild -Force -Verbose >>"%LOG_FILE%" 2>&1
set "RC=%ERRORLEVEL%"

>>"%LOG_FILE%" echo =====================================================================
>>"%LOG_FILE%" echo Task-Rebuild-OnBoot exit code: %RC%
>>"%LOG_FILE%" echo =====================================================================

rem Delete task after run (best-effort)
schtasks /Delete /TN "%TASK_NAME%" /F >nul 2>&1

exit /b %RC%
