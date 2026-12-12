@echo off
rem Sends the late-payment list and the receipts to berrah.app once (same as the scheduled task)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0oecole-bridge.ps1"
schtasks /Query /TN BerrahOecoleBridge /V /FO LIST > "%~dp0task-status.txt" 2>&1
pause
