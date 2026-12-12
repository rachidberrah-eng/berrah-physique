@echo off
rem Read-only test: shows the oEcole database, columns and last receipts (nothing is uploaded)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0oecole-bridge.ps1" -Inspect
pause
