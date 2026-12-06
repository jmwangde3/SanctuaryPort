@echo off
rem Install beside d3master.exe, d3demonware.exe and the LAN d3demonware.json.
setlocal
cd /d "%~dp0" || goto failed
title SanctuaryPort LAN server startup

for %%F in (d3master.exe d3demonware.exe d3demonware.json) do (
    if not exist "%%F" (
        echo Missing file: %%F
        goto failed
    )
)
if /I "%~1"=="--check" (
    echo OK: server binaries and local configuration found.
    exit /b 0
)

call :startIfStopped d3master.exe -plaintext
if errorlevel 1 goto failed
powershell.exe -NoProfile -NonInteractive -Command "$path=Join-Path (Get-Location) 'd3master.exe'; $until=(Get-Date).AddSeconds(12); do { $p=Get-Process d3master -ErrorAction SilentlyContinue | Where-Object Path -EQ $path; if($p -and (Get-NetTCPConnection -State Listen -LocalPort 31315 -OwningProcess $p.Id -ErrorAction SilentlyContinue)){exit 0}; Start-Sleep -Milliseconds 300 } while((Get-Date) -lt $until); exit 1"
if errorlevel 1 (
    echo PSN master did not start listening on TCP 31315.
    goto failed
)

call :startIfStopped d3demonware.exe -config d3demonware.json
if errorlevel 1 goto failed
powershell.exe -NoProfile -NonInteractive -Command "$until=(Get-Date).AddSeconds(12); do { try { $h=Invoke-RestMethod 'http://127.0.0.1:31316/healthz' -TimeoutSec 2; if($h.ready -and $h.service -eq 'd3demonware'){exit 0} } catch {}; Start-Sleep -Milliseconds 300 } while((Get-Date) -lt $until); exit 1"
if errorlevel 1 (
    echo Demonware did not become ready on 127.0.0.1:31316.
    goto failed
)

powershell.exe -NoProfile -NonInteractive -Command "$path=Join-Path (Get-Location) 'd3demonware.exe'; $p=Get-Process d3demonware -ErrorAction SilentlyContinue | Where-Object Path -EQ $path; if($p -and (Get-NetTCPConnection -State Listen -LocalPort 31316 -OwningProcess $p.Id -ErrorAction SilentlyContinue | Where-Object LocalAddress -NE '127.0.0.1')){exit 0}; exit 1"
if errorlevel 1 (
    echo Demonware is listening on localhost only. Close it and run this LAN launcher again.
    goto failed
)

echo LAN server ready. Enter this PC's LAN IPv4 in both clients.
exit /b 0

:startIfStopped
set "SP_SERVER_EXE=%~1"
powershell.exe -NoProfile -NonInteractive -Command "$ErrorActionPreference='Stop'; $name=$env:SP_SERVER_EXE; $path=Join-Path (Get-Location) $name; $running=@(Get-CimInstance Win32_Process -Filter ('Name=' + [char]39 + $name + [char]39)); if($running.Count -eq 0){exit 3}; if($running.Count -eq 1 -and $running[0].ExecutablePath -eq $path){exit 0}; exit 2"
if errorlevel 4 exit /b 1
if errorlevel 3 (
    ver >nul
    start "%~1" "%CD%\%~1" %2 %3 || exit /b 1
    exit /b 0
)
if errorlevel 1 (
    echo Could not confirm ownership of %~1. Check for another instance.
    exit /b 1
)
echo %~1 is already running.
exit /b 0

:failed
echo Startup failed. Check the server windows for details.
pause
exit /b 1
