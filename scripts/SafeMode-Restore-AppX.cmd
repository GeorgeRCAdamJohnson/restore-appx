@echo off
setlocal EnableExtensions EnableDelayedExpansion

rem SafeMode-Restore-AppX.cmd
rem Runs Restore-AppX from CMD (useful in Safe Mode where profiles/policies can be annoying).
rem Default: -Diagnose -Verbose
rem You can pass any Restore-AppX.ps1 arguments after the script name.
rem Tip (Safe Mode): use "-Prep" to fix registry/permissions without AppX registration.

set "SCRIPT_DIR=%~dp0"
for %%I in ("%SCRIPT_DIR%..") do set "REPO_ROOT=%%~fI"
set "SRC_DIR=%REPO_ROOT%\src"
set "PS_EXE=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"

if not exist "%PS_EXE%" (
  echo [ERROR] powershell.exe not found at: "%PS_EXE%"
  exit /b 1
)

if not exist "%SRC_DIR%\Restore-AppX.ps1" (
  echo [ERROR] Restore-AppX.ps1 not found at: "%SRC_DIR%\Restore-AppX.ps1"
  echo         This .cmd must live in the repo scripts\ folder.
  exit /b 1
)

if "%~1"=="" (
  rem In Safe Mode, AppX services usually cannot start (0x8007043C), so default to diagnostics.
  set "ARGS=-Diagnose -Verbose"
) else (
  set "ARGS=%*"
)

echo =====================================================================
echo Restore-AppX Safe Mode Wrapper
echo Repo root:  "%REPO_ROOT%"
echo Script:     "%SRC_DIR%\Restore-AppX.ps1"
echo Args:       %ARGS%
echo =====================================================================
echo.

"%PS_EXE%" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%SRC_DIR%\Restore-AppX.ps1" %ARGS%
set "EXITCODE=%ERRORLEVEL%"

echo.
echo Restore-AppX exit code: %EXITCODE%
echo.
echo Tip: the detailed log file path is printed in the script's summary.
echo.
pause
exit /b %EXITCODE%
