@echo off
REM Start a WSL-backed p@h worker on this PC.
REM Assumes the repo is already bootstrapped (pah.conf present, worker image built).
REM First-time setup on a new laptop: use the one-liner printed by start_cluster.bat instead.
REM Stop with: powershell -ExecutionPolicy Bypass -File tools\pah\stop-wsl-worker.ps1

setlocal
cd /d "%~dp0"

powershell -NoProfile -ExecutionPolicy Bypass -File "tools\pah\start-wsl-worker.ps1" -Cores 0 -Memory 0 %*
