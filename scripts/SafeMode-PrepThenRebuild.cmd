@echo off
setlocal EnableExtensions

set "NO_PAUSE="
if /I "%~1"=="--nopause" set "NO_PAUSE=1"

rem Always log to a temp file so output is recoverable even if the window closes.
set "LOG_DIR=%TEMP%\Restore-AppX"
if not exist "%LOG_DIR%" mkdir "%LOG_DIR%" >nul 2>&1
set "LOG_FILE=%LOG_DIR%\SafeMode-PrepThenRebuild.log"
echo [INFO] Logging to: "%LOG_FILE%"
>>"%LOG_FILE%" echo =====================================================================
>>"%LOG_FILE%" echo SafeMode-PrepThenRebuild starting
>>"%LOG_FILE%" echo =====================================================================

rem SafeMode-PrepThenRebuild.cmd
rem Invoked via HKLM RunOnce after booting into Safe Mode.
rem Runs Restore-AppX Prep (Safe Mode-friendly), then disables safeboot,
rem schedules a normal-mode Rebuild via RunOnce, and reboots.

set "SCRIPT_DIR=%~dp0"
pushd "%SCRIPT_DIR%.." >nul 2>&1
set "REPO_ROOT=%CD%"
popd >nul 2>&1
set "SRC_PS1=%REPO_ROOT%\src\Restore-AppX.ps1"
set "PREP_ELEV=%REPO_ROOT%\scripts\Run-Prep-Elevated.cmd"
set "REBUILD_ELEV=%REPO_ROOT%\scripts\Run-Rebuild-Elevated.cmd"
set "TASK_REBUILD_RUNNER=%REPO_ROOT%\scripts\Task-Rebuild-OnBoot.cmd"
set "TASK_REBUILD_NAME=RestoreAppX_RebuildOnBoot"
set "TASK_REBUILD_LOGON_RUNNER=%REPO_ROOT%\scripts\Task-Rebuild-OnLogon.cmd"
set "TASK_REBUILD_LOGON_NAME=RestoreAppX_RebuildOnLogon"

if not exist "%SRC_PS1%" goto :MissingRestoreAppX
if not exist "%PREP_ELEV%" goto :MissingPrep
if not exist "%REBUILD_ELEV%" goto :MissingRebuild
if not exist "%TASK_REBUILD_RUNNER%" goto :MissingTaskRebuild
if not exist "%TASK_REBUILD_LOGON_RUNNER%" goto :MissingTaskRebuildLogon

rem Detect elevation in a Safe Mode-friendly way.
whoami /groups | findstr /i "S-1-16-12288" >nul
if errorlevel 1 goto :NotElevated

echo =====================================================================
echo Restore-AppX Safe Mode Runner
echo Repo root: "%REPO_ROOT%"
echo =====================================================================
echo.
echo [INFO] Running Restore-AppX Prep (Safe Mode-friendly repairs)...
echo [INFO] Running Restore-AppX Prep...>>"%LOG_FILE%" 2>&1
if not errorlevel 1 (
	rem (no-op placeholder)
)

rem If we're already elevated, run the PowerShell directly to avoid triggering UAC/shell components.
rem Otherwise fall back to the existing elevated helper.
set "IS_ELEVATED="
whoami /groups | findstr /i "S-1-16-12288" >nul
if not errorlevel 1 set "IS_ELEVATED=1"

if defined IS_ELEVATED (
	"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%SRC_PS1%" -Prep -Verbose >>"%LOG_FILE%" 2>&1
) else (
	call "%PREP_ELEV%" --nopause >>"%LOG_FILE%" 2>&1
)

set "PREP_RC=%ERRORLEVEL%"
echo [INFO] Prep exit code: %PREP_RC%>>"%LOG_FILE%" 2>&1
if not "%PREP_RC%"=="0" goto :PrepFailed

echo.
echo [INFO] Disabling Safe Mode boot flag...
bcdedit /deletevalue {current} safeboot >>"%LOG_FILE%" 2>&1
if errorlevel 1 call :WarnBcdDelete

echo [INFO] Disabling Safe Mode alternate shell flag...
bcdedit /deletevalue {current} safebootalternateshell >>"%LOG_FILE%" 2>&1
rem best-effort; don't fail the whole flow if this doesn't exist

echo [INFO] Scheduling normal-mode Rebuild...

rem IMPORTANT: Rebuild can't be performed as SYSTEM for many packages (0x80073CF9).
rem Prefer an elevated on-logon task under the interactive user (no UAC prompt).
schtasks /Delete /TN "%TASK_REBUILD_LOGON_NAME%" /F >nul 2>&1
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -Command "$taskName='%TASK_REBUILD_LOGON_NAME%'; $cmdPath='%TASK_REBUILD_LOGON_RUNNER%'; $action=New-ScheduledTaskAction -Execute 'cmd.exe' -Argument ('/c ""{0}""' -f $cmdPath); $trigger=New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME; $principal=New-ScheduledTaskPrincipal -UserId $env:USERNAME -LogonType Interactive -RunLevel Highest; Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger -Principal $principal -Force | Out-Null" >>"%LOG_FILE%" 2>&1
if errorlevel 1 (
	echo [WARNING] Failed to create elevated on-logon task for Rebuild. Falling back to RunOnce (may prompt UAC).>>"%LOG_FILE%" 2>&1
	reg add "HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce" /v "RestoreAppX_NormalRebuild" /t REG_SZ /d "%REBUILD_ELEV%" /f >>"%LOG_FILE%" 2>&1
	if errorlevel 1 call :WarnRunOnceRebuild
)

echo.
echo [OK] Safe Mode phase complete.
echo [OK] Safe Mode phase complete.>>"%LOG_FILE%" 2>&1
echo [INFO] Log file: "%LOG_FILE%"
echo Rebooting to normal mode now...
echo [INFO] Rebooting to normal mode now...>>"%LOG_FILE%" 2>&1
shutdown /r /t 5 >>"%LOG_FILE%" 2>&1
exit /b 0

:MissingPrep
echo [ERROR] Missing: "%PREP_ELEV%"
>>"%LOG_FILE%" echo [ERROR] Missing: "%PREP_ELEV%"
if not defined NO_PAUSE pause
exit /b 1

:MissingRebuild
echo [ERROR] Missing: "%REBUILD_ELEV%"
>>"%LOG_FILE%" echo [ERROR] Missing: "%REBUILD_ELEV%"
if not defined NO_PAUSE pause
exit /b 1

:MissingRestoreAppX
echo [ERROR] Missing: "%SRC_PS1%"
>>"%LOG_FILE%" echo [ERROR] Missing: "%SRC_PS1%"
if not defined NO_PAUSE pause
exit /b 1

:MissingTaskRebuild
echo [ERROR] Missing: "%TASK_REBUILD_RUNNER%"
>>"%LOG_FILE%" echo [ERROR] Missing: "%TASK_REBUILD_RUNNER%"
if not defined NO_PAUSE pause
exit /b 1

:MissingTaskRebuildLogon
echo [ERROR] Missing: "%TASK_REBUILD_LOGON_RUNNER%"
>>"%LOG_FILE%" echo [ERROR] Missing: "%TASK_REBUILD_LOGON_RUNNER%"
if not defined NO_PAUSE pause
exit /b 1

:NotElevated
echo [INFO] Requesting elevation (UAC prompt)...
>>"%LOG_FILE%" echo [INFO] Requesting elevation (UAC prompt)...
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath $env:ComSpec -Verb RunAs -ArgumentList '/c','%~f0'"
exit /b 0

:PrepFailed
echo [ERROR] Restore-AppX Prep failed with exit code: %PREP_RC%
>>"%LOG_FILE%" echo [ERROR] Restore-AppX Prep failed with exit code: %PREP_RC%
echo [INFO] Log file: "%LOG_FILE%"
if not defined NO_PAUSE pause
exit /b %PREP_RC%

:WarnBcdDelete
set "RC=%ERRORLEVEL%"
echo [WARNING] Failed to delete safeboot value. You may need to run:
echo          bcdedit /deletevalue {current} safeboot
>>"%LOG_FILE%" echo [WARNING] Failed to delete safeboot value. ExitCode=%RC%
exit /b 0

:WarnRunOnceRebuild
set "RC=%ERRORLEVEL%"
echo [WARNING] Failed to set normal-mode RunOnce Rebuild entry.
echo          You can run Rebuild manually after reboot:
echo          "%REBUILD_ELEV%"
>>"%LOG_FILE%" echo [WARNING] Failed to set normal-mode RunOnce Rebuild entry. ExitCode=%RC%
exit /b 0
