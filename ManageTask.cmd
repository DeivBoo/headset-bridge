@echo off
title HeadsetBridge Task Manager

set "TASK_NAME=HeadsetBridge"
set "SCRIPT_PATH=%~dp0HeadsetBridge.ps1"

:LOOP
cls
echo ========================================================
echo           HeadsetBridge Autostart Management
echo ========================================================
echo.

schtasks /query /tn "%TASK_NAME%" >nul 2>&1
if %errorlevel% equ 0 (
    set "EXISTS=1"
    echo  Current status: [ TASK INSTALLED ]
    echo.
    echo  Press ENTER to STOP the script and REMOVE the task,
    echo  or close this window ^(or type anything + ENTER^) to exit.
) else (
    set "EXISTS=0"
    echo  Current status: [ TASK NOT FOUND ]
    echo.
    echo  Press ENTER to CREATE and START the task in background,
    echo  or close this window ^(or type anything + ENTER^) to exit.
)
echo.

set "INPUT="
set /p "INPUT=> "
if defined INPUT exit /b

if "%EXISTS%"=="0" goto CREATE_TASK
goto REMOVE_TASK

:CREATE_TASK
echo.
if not exist "%SCRIPT_PATH%" (
    echo [ERROR] File not found: "%SCRIPT_PATH%"
    timeout /t 3 /nobreak >nul
    goto LOOP
)
echo Creating and starting the task in the background...
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command ^
    "$ErrorActionPreference = 'Stop';" ^
    "try {" ^
    "  Stop-ScheduledTask -TaskName $env:TASK_NAME -ErrorAction SilentlyContinue;" ^
    "  Get-CimInstance Win32_Process -Filter \"Name = 'powershell.exe'\" -ErrorAction SilentlyContinue | Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -like '*HeadsetBridge.ps1*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue };" ^
    "  Start-Sleep -Milliseconds 300;" ^
    "  $userId = \"$env:USERDOMAIN\$env:USERNAME\";" ^
    "  $arg = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File \"' + $env:SCRIPT_PATH + '\"';" ^
    "  $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $arg;" ^
    "  $trigger = New-ScheduledTaskTrigger -AtLogOn -User $userId;" ^
    "  $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Days 0) -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1);" ^
    "  Register-ScheduledTask -TaskName $env:TASK_NAME -Action $action -Trigger $trigger -Settings $settings -Force | Out-Null;" ^
    "  Start-ScheduledTask -TaskName $env:TASK_NAME;" ^
    "} catch { Write-Host $_.Exception.Message -ForegroundColor Red; exit 1 }"

if %errorlevel% equ 0 (
    echo [OK] Task created and script started in the background!
) else (
    echo [ERROR] Failed to create the task. Try running ManageTask.cmd as administrator.
)
timeout /t 2 /nobreak >nul
goto LOOP

:REMOVE_TASK
echo.
echo Stopping PowerShell process and removing the task...
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command ^
    "$ErrorActionPreference = 'Stop';" ^
    "try {" ^
    "  Stop-ScheduledTask -TaskName $env:TASK_NAME -ErrorAction SilentlyContinue;" ^
    "  Get-CimInstance Win32_Process -Filter \"Name = 'powershell.exe'\" -ErrorAction SilentlyContinue | Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -like '*HeadsetBridge.ps1*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue };" ^
    "  if (Get-ScheduledTask -TaskName $env:TASK_NAME -ErrorAction SilentlyContinue) {" ^
    "    Unregister-ScheduledTask -TaskName $env:TASK_NAME -Confirm:$false;" ^
    "  }" ^
    "} catch { Write-Host $_.Exception.Message -ForegroundColor Red; exit 1 }"

if %errorlevel% equ 0 (
    echo [OK] Script stopped and task removed from Task Scheduler.
) else (
    echo [ERROR] Failed to remove the task. Try running ManageTask.cmd as administrator.
)
timeout /t 2 /nobreak >nul
goto LOOP
