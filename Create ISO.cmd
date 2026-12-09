@echo off
setlocal
pushd "%~dp0" || exit /b 1
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -ExecutionPolicy Bypass -File ".\scripts\Build.ps1"
set "result=%ERRORLEVEL%"
popd
if not "%result%"=="0" pause
exit /b %result%
