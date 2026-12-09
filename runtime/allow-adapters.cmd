@echo off
setlocal
rem Change only this RAM session. The build places this policy in the offline SOFTWARE hive.
set "restrictions=HKLM\SOFTWARE\Policies\Microsoft\Windows\DeviceInstall\Restrictions"
reg add "%restrictions%" /v DenyDeviceClasses /t REG_DWORD /d 0 /f
if errorlevel 1 exit /b 1
pnputil /scan-devices
if errorlevel 1 exit /b 1
exit /b 0
