@echo off
setlocal
cd /d "%~dp0"
set "HOST=%~1"
if not defined HOST set /p "HOST=Host LAN IPv4 or hostname: "
if not defined HOST exit /b 2
set "SANCTUARY_ONLINE=1"
set "SANCTUARY_ONLINE_SERVER=%HOST%"
set "SANCTUARY_ONLINE_NAME=PlayerTwo"
if not "%~2"=="" set "SANCTUARY_ONLINE_NAME=%~2"
set "SANCTUARY_PATCH_DIR="
set "SANCTUARY_PATCHES_DIR="
set "SANCTUARY_PATCHES=Offline Seasons - Season 30"
if /I "%SANCTUARY_ONLINE_NAME%"=="PlayerOne" set "SANCTUARY_PATCHES=Offline Seasons - Season 30;Event: Challenge Rifts"
set "SANCTUARY_DATA_DIR=%~dp0PlayerTwoData"
if /I "%SANCTUARY_ONLINE_NAME%"=="PlayerOne" set "SANCTUARY_DATA_DIR=%~dp0PlayerData"
set "SANCTUARY_USER_DIR=%SANCTUARY_DATA_DIR%\user"
set "SANCTUARY_CONFIG=%SANCTUARY_DATA_DIR%\sanctuary.ini"
set "SANCTUARY_PROBE=%~dp0bin\sanctuary-probe.exe"
if not defined SANCTUARY_GAME_DIR set "SANCTUARY_GAME_DIR=%~dp0CUSA00242"
set "PATH=%~dp0bin;%PATH%"
"%~dp0python\python.exe" -u "%~dp0run.py"
if errorlevel 1 pause
