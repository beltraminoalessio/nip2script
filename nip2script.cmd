@echo off
setlocal DisableDelayedExpansion
set "_N2S_PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if defined PROCESSOR_ARCHITEW6432 set "_N2S_PS=%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe"
"%_N2S_PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0nip2script.ps1" %*
exit /b %ERRORLEVEL%
