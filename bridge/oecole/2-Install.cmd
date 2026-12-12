@echo off
rem Creates the config + secret token and the scheduled task (every 2 minutes)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1"
pause
