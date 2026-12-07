@echo off
chcp 65001 >nul
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0cb-auto-approve.ps1" -DryRun
pause
