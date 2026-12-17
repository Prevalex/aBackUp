@echo off
setlocal EnableExtensions DisableDelayedExpansion
rem Keep the caller's current directory for relative .MyF paths.
set "script=%~dp0aBackUp.ps1"
if not exist "%script%" (
    echo aBackUp: PowerShell script not found: "%script%" 1>&2
    exit /b 2
)

rem Prefer PowerShell 7 and fall back to Windows PowerShell 5.1.
set "engine=%ProgramFiles%\PowerShell\7\pwsh.exe"
if not exist "%engine%" set "engine=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if not exist "%engine%" (
    echo aBackUp: PowerShell 7 or Windows PowerShell 5.1 is required. 1>&2
    exit /b 2
)

if "%~1"=="" goto Help
if "%~1"=="/?" goto Help
rem aBackUp.ps1 understands both /D /F and -WhatIf -Profile.
"%engine%" -NoProfile -File "%script%" %*
exit /b %errorlevel%

:Help
"%engine%" -NoProfile -File "%script%" -Help
exit /b %errorlevel%
