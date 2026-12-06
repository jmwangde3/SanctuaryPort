@echo off
setlocal
start "" powershell.exe -NoProfile -STA -WindowStyle Hidden -File "%~dp0Online-Launcher.ps1" -Main
