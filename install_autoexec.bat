@echo off
rem Installs the ACX autoexec loader into Volt (needed for Auto Raid). Remove: install_autoexec.bat remove
if /i "%~1"=="remove" (
    powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install_autoexec.ps1" -Remove
) else (
    powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install_autoexec.ps1"
)
pause
