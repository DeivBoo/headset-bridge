@echo off
title HeadsetBridge Configuration Wizard

set "SCRIPT_DIR=%~dp0"
set "SVV_PATH=%SCRIPT_DIR%SoundVolumeView.exe"
set "CONFIG_PATH=%SCRIPT_DIR%config.json"

if not exist "%SVV_PATH%" (
    echo [ERROR] SoundVolumeView.exe not found in "%SCRIPT_DIR%"
    pause
    exit /b 1
)

powershell.exe -NoProfile -ExecutionPolicy Bypass -Command ^
    "$ErrorActionPreference = 'Stop';" ^
    "$svv = $env:SVV_PATH;" ^
    "$cfgPath = $env:CONFIG_PATH;" ^
    "$tmpJson = Join-Path $env:TEMP ('svv_' + [Guid]::NewGuid().ToString('N') + '.json');" ^
    "try {" ^
    "  $p = Start-Process -FilePath $svv -ArgumentList '/sjson', $tmpJson -NoNewWindow -PassThru;" ^
    "  $p.WaitForExit(3000) | Out-Null;" ^
    "  $raw = [System.IO.File]::ReadAllText($tmpJson, [System.Text.Encoding]::Unicode);" ^
    "  $items = $raw | ConvertFrom-Json;" ^
    "} finally { if (Test-Path $tmpJson) { Remove-Item $tmpJson -Force -ErrorAction SilentlyContinue } }" ^
    "$render = @($items | Where-Object { $_.Type -eq 'Device' -and $_.Direction -eq 'Render' -and $_.'Command-Line Friendly ID' });" ^
    "$capture = @($items | Where-Object { $_.Type -eq 'Device' -and $_.Direction -eq 'Capture' -and $_.'Command-Line Friendly ID' });" ^
    "function Pick-Device($list, $title, $currentVal) {" ^
    "  Write-Host ''; Write-Host ('=== ' + $title + ' ===') -ForegroundColor Cyan;" ^
    "  Write-Host ('Current: ' + $currentVal) -ForegroundColor DarkGray;" ^
    "  for ($i = 0; $i -lt $list.Count; $i++) {" ^
    "    $d = $list[$i];" ^
    "    Write-Host ('  [' + ($i + 1) + '] ' + $d.Name + ' (' + $d.'Device Name' + ') -> ' + $d.'Command-Line Friendly ID');" ^
    "  }" ^
    "  while ($true) {" ^
    "    $ans = Read-Host 'Select number (or press ENTER to keep current)';" ^
    "    if ([string]::IsNullOrWhiteSpace($ans)) { return $currentVal }" ^
    "    $idx = 0; if ([int]::TryParse($ans, [ref]$idx) -and $idx -ge 1 -and $idx -le $list.Count) { return $list[$idx - 1].'Command-Line Friendly ID' }" ^
    "    Write-Host 'Invalid choice, try again.' -ForegroundColor Yellow;" ^
    "  }" ^
    "}" ^
    "$wSpeakers = -join ([char[]](0x0414,0x0438,0x043D,0x0430,0x043C,0x0438,0x043A,0x0438));" ^
    "$wMic = -join ([char[]](0x041C,0x0438,0x043A,0x0440,0x043E,0x0444,0x043E,0x043D));" ^
    "$cfg = [ordered]@{ connectOutputSwitch=$true; disconnectOutputSwitch=$true; connectMicSwitch=$true; disconnectMicSwitch=$true; switchMicButton=$true; syncHardwareMute=$true; showNotifications=$true; showMicIndicator=$true; indicatorRipple=$true; indicatorAnchor='TopRight'; indicatorOffsetX=12; indicatorOffsetY=12; indicatorSize=16; indicatorOpacity=0.95; lowBatteryWarning=$true; lowBatteryThreshold=15; batteryCheckIntervalSec=300; headsetOutId=\"HyperX Cloud III S Wireless\Device\$wSpeakers\Render\"; speakersOutId=\"Realtek(R) Audio\Device\$wSpeakers\Render\"; headsetMicId=\"HyperX Cloud III S Wireless\Device\$wMic\Capture\"; defaultMicId=\"5- USB PnP Audio Device\Device\$wMic\Capture\" };" ^
    "if (Test-Path $cfgPath) {" ^
    "  try { $old = ([System.IO.File]::ReadAllText($cfgPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json); foreach ($k in @($cfg.Keys)) { if ($null -ne $old.PSObject.Properties[$k]) { $cfg[$k] = $old.$k } } } catch {}" ^
    "}" ^
    "$cfg.headsetOutId = Pick-Device $render '1/4: Headset Playback Output (Render)' $cfg.headsetOutId;" ^
    "$cfg.speakersOutId = Pick-Device $render '2/4: Default Speakers Output (Render)' $cfg.speakersOutId;" ^
    "$cfg.headsetMicId = Pick-Device $capture '3/4: Headset Microphone (Capture)' $cfg.headsetMicId;" ^
    "$cfg.defaultMicId = Pick-Device $capture '4/4: Default PC Microphone (Capture)' $cfg.defaultMicId;" ^
    "$utf8NoBom = New-Object System.Text.UTF8Encoding($false);" ^
    "[System.IO.File]::WriteAllText($cfgPath, ($cfg | ConvertTo-Json -Depth 3), $utf8NoBom);" ^
    "Write-Host ''; Write-Host '[OK] Saved to config.json! Changes apply automatically.' -ForegroundColor Green;"

echo.
pause
