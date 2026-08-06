@echo off
setlocal
chcp 65001 >nul
"C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\manage_hybrid_model.ps1" -Action Disable
echo.
pause
