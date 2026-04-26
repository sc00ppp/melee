@echo off
REM Start p@h controller (detached) and serve the LAN worker kit.
REM Run on the controller PC. Ctrl+C exits the kit server; controller stays up.
REM Stop the controller later with: powershell -ExecutionPolicy Bypass -File tools\pah\stop-controller.ps1

setlocal
cd /d "%~dp0"

powershell -NoProfile -ExecutionPolicy Bypass -File "tools\pah\start-controller.ps1" -Detach
if errorlevel 1 (
    echo Failed to start controller.
    exit /b 1
)

powershell -NoProfile -ExecutionPolicy Bypass -File "tools\pah\serve-worker-kit.ps1" %*
