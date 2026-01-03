@echo off
setlocal EnableExtensions

rem Unschedule-NextBoot-Prep.cmd
rem Removes the scheduled Restore-AppX Prep task.

set "TASK_NAME=RestoreAppX_Prep"
set "RUNONCE_NAME=RestoreAppX_PrepAsSystem"

echo [INFO] Removing scheduled task: %TASK_NAME%
schtasks /Delete /TN "%TASK_NAME%" /F
reg delete "HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce" /v "%RUNONCE_NAME%" /f >nul 2>&1
exit /b %ERRORLEVEL%
