@echo off
title HeadsetBridge Configuration Wizard
set "SCRIPT_DIR=%~dp0"
set "SELF_PATH=%~f0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8; $raw = [System.IO.File]::ReadAllText($env:SELF_PATH, [System.Text.Encoding]::UTF8); $marker = '# === PS_' + 'START ==='; $idx = $raw.IndexOf($marker); Invoke-Expression $raw.Substring($idx + $marker.Length) } catch { Write-Host $_ -ForegroundColor Red; Read-Host 'Press ENTER to exit' }"
exit /b

# === PS_START ===
$ErrorActionPreference = 'Stop'
$scriptDir = $env:SCRIPT_DIR
$svvPath   = Join-Path $scriptDir 'SoundVolumeView.exe'
$cfgPath   = Join-Path $scriptDir 'config.json'

if (-not (Test-Path $svvPath)) {
    Write-Host "[ERROR] SoundVolumeView.exe not found in: $scriptDir" -ForegroundColor Red
    Read-Host "Press ENTER to exit"
    exit 1
}

$wSpeakers = -join ([char[]](0x0414,0x0438,0x043D,0x0430,0x043C,0x0438,0x043A,0x0438))
$wMic      = -join ([char[]](0x041C,0x0438,0x043A,0x0440,0x043E,0x0444,0x043E,0x043D))

$cfg = [ordered]@{
    connectOutputSwitch     = $true
    disconnectOutputSwitch  = $true
    connectMicSwitch        = $true
    disconnectMicSwitch     = $true
    switchMicButton         = $true
    syncHardwareMute        = $true
    showNotifications       = $true
    showMicIndicator        = "connected"
    indicatorRipple         = $true
    indicatorAnchor         = "TopLeft"
    indicatorOffsetX        = 12
    indicatorOffsetY        = 12
    indicatorSize           = 18
    indicatorOpacity        = 0.6
    trayMicIcon             = "connected"
    trayBatteryIcon         = $true
    lowBatteryWarning       = $true
    lowBatteryThreshold     = 15
    batteryCheckIntervalSec = 300
    headsetOutId            = "HyperX Cloud III S Wireless\Device\$wSpeakers\Render"
    speakersOutId           = "Realtek(R) Audio\Device\$wSpeakers\Render"
    headsetMicId            = "HyperX Cloud III S Wireless\Device\$wMic\Capture"
    defaultMicId            = "5- USB PnP Audio Device\Device\$wMic\Capture"
}

function Save-Cfg {
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    $json = $cfg | ConvertTo-Json -Depth 3
    [System.IO.File]::WriteAllText($cfgPath, $json, $utf8NoBom)
}

function Load-Cfg {
    if (-not (Test-Path $cfgPath)) { return }
    try {
        $old = [System.IO.File]::ReadAllText($cfgPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        foreach ($k in @($cfg.Keys)) {
            if ($null -ne $old.PSObject.Properties[$k]) { $cfg[$k] = $old.$k }
        }
        if ($cfg.showMicIndicator -is [bool]) {
            $cfg.showMicIndicator = if ($cfg.showMicIndicator) { "always" } else { "never" }
        }
        if ($cfg.trayMicIcon -is [bool]) {
            $cfg.trayMicIcon = if ($cfg.trayMicIcon) { "always" } else { "never" }
        }
    } catch {}
}

function Apply-CfgChange([string]$key, $val) {
    Load-Cfg
    $cfg[$key] = $val
    Save-Cfg
}

if (Test-Path $cfgPath) {
    Load-Cfg
} else {
    Save-Cfg
}

$lang = "en"
$ui = @{
    en = @{
        Title       = "HeadsetBridge — Configuration Wizard"
        Desc        = "Description"
        Current     = "Current value"
        OptTrue     = "true  (Enabled)"
        OptFalse    = "false (Disabled)"
        PickOpt     = "Select option number (or ENTER to cancel)"
        PickDev     = "Select device number (or ENTER to cancel)"
        EnterInt    = "Enter an integer from {0} to {1} (or ENTER to cancel)"
        EnterFloat  = "Enter a number from {0} to {1}, e.g. 0.6 (or ENTER to cancel)"
        RefreshHint = "[R] Refresh values from config.json"
        LangSwitch  = "[L] Язык интерфейса: Русский"
        ExitHint    = "[0] Exit (all changes are saved to config.json automatically)"
        MainPrompt  = "Enter parameter number to edit (R = refresh, L = Russian, 0 = exit)"
    }
    ru = @{
        Title       = "HeadsetBridge — Настройка параметров"
        Desc        = "Описание"
        Current     = "Текущее значение"
        OptTrue     = "true  (Включено)"
        OptFalse    = "false (Выключено)"
        PickOpt     = "Выберите номер варианта (или ENTER для отмены)"
        PickDev     = "Выберите номер устройства (или ENTER для отмены)"
        EnterInt    = "Введите целое число от {0} до {1} (или ENTER для отмены)"
        EnterFloat  = "Введите число от {0} до {1}, например 0.6 (или ENTER для отмены)"
        RefreshHint = "[R] Обновить значения из config.json"
        LangSwitch  = "[L] Interface language: English"
        ExitHint    = "[0] Выход (все изменения сохраняются в config.json автоматически)"
        MainPrompt  = "Введите номер параметра (R = обновить, L = English, 0 = выход)"
    }
}

function Get-AudioDevices([string]$direction) {
    $tmp = Join-Path $env:TEMP ('svv_' + [Guid]::NewGuid().ToString('N') + '.json')
    try {
        $p = Start-Process -FilePath $svvPath -ArgumentList '/sjson', $tmp -NoNewWindow -PassThru
        [void]$p.WaitForExit(3000)
        $raw = [System.IO.File]::ReadAllText($tmp, [System.Text.Encoding]::Unicode)
        $parsed = $raw | ConvertFrom-Json
        $filtered = New-Object System.Collections.Generic.List[object]
        foreach ($item in $parsed) {
            if ($item.Type -eq 'Device' -and $item.Direction -eq $direction -and -not [string]::IsNullOrWhiteSpace($item.'Command-Line Friendly ID')) {
                $filtered.Add($item)
            }
        }
        return ,$filtered
    } finally {
        if (Test-Path $tmp) { Remove-Item $tmp -Force -ErrorAction SilentlyContinue }
    }
}

$schema = @(
    @{ Key="headsetOutId";            Type="render";  NameEn="Playback Output: Headset";      NameRu="Устройство вывода: Наушники";     DescEn="Target playback device when the headset powers on.";                DescRu="Куда переключать звук при включении гарнитуры." },
    @{ Key="speakersOutId";           Type="render";  NameEn="Playback Output: Speakers";     NameRu="Устройство вывода: Колонки";      DescEn="Fallback playback device when the headset powers off.";             DescRu="Куда возвращать звук при выключении гарнитуры." },
    @{ Key="headsetMicId";            Type="capture"; NameEn="Microphone: Headset";           NameRu="Микрофон: Гарнитура";             DescEn="Headset microphone selected automatically on connect.";             DescRu="Микрофон гарнитуры для автоматического выбора." },
    @{ Key="defaultMicId";            Type="capture"; NameEn="Microphone: Default PC";        NameRu="Микрофон: ПК по умолчанию";       DescEn="Desktop microphone restored when the headset powers off.";          DescRu="Настольный микрофон при выключении гарнитуры." },
    @{ Key="connectOutputSwitch";     Type="bool";    NameEn="Auto-switch to headset output"; NameRu="Автовывод на наушники";           DescEn="Switch Windows playback to the headset when turned on.";            DescRu="Переключать звук на гарнитуру при её включении." },
    @{ Key="disconnectOutputSwitch";  Type="bool";    NameEn="Auto-revert to speakers";       NameRu="Автовозврат на колонки";          DescEn="Switch Windows playback back to speakers when turned off.";         DescRu="Возвращать звук на колонки при выключении гарнитуры." },
    @{ Key="connectMicSwitch";        Type="bool";    NameEn="Auto-switch to headset mic";    NameRu="Автовыбор микрофона гарнитуры";   DescEn="Set headset microphone as default when connected.";                 DescRu="Включать микрофон гарнитуры при её подключении." },
    @{ Key="disconnectMicSwitch";     Type="bool";    NameEn="Auto-revert to PC mic";         NameRu="Автовозврат микрофона ПК";        DescEn="Restore default PC microphone when disconnected.";                  DescRu="Возвращать микрофон ПК при отключении гарнитуры." },
    @{ Key="switchMicButton";         Type="bool";    NameEn="Toggle mic via Mute button";    NameRu="Смена микрофона кнопкой Mute";    DescEn="Double-pressing Mute (within 2s) toggles headset/PC mic.";          DescRu="Двойное нажатие Mute (за 2 сек) меняет активный микрофон." },
    @{ Key="syncHardwareMute";        Type="bool";    NameEn="Two-way Mute sync";             NameRu="Двусторонняя синхронизация Mute"; DescEn="Sync Mute state between headset button and Windows UI.";            DescRu="Синхронизирует состояние Mute между кнопкой и Windows." },
    @{ Key="showNotifications";       Type="bool";    NameEn="Tray balloon notifications";    NameRu="Всплывающие уведомления";         DescEn="Show Windows tray popups on connect, mute, or low battery.";        DescRu="Показывать системные уведомления в трее при событиях." },
    @{ Key="showMicIndicator";        Type="enum";    NameEn="Mic indicator overlay mode";    NameRu="Режим оверлей-индикатора";        Options=@("always","connected","never"); OptEn=@("always (Always visible)","connected (Only when headset is connected)","never (Always disabled)"); OptRu=@("always (Всегда включён)","connected (Только при подключённых наушниках)","never (Всегда отключён)"); DescEn="Controls when the on-top microphone status dot is shown."; DescRu="Когда показывать точку статуса микрофона поверх окон." },
    @{ Key="indicatorRipple";         Type="bool";    NameEn="Indicator pulse animation";     NameRu="Анимация пульсации индикатора";   DescEn="Play a smooth 60 FPS ripple wave on Mute state change.";            DescRu="Плавная волна (60 FPS) при переключении Mute." },
    @{ Key="indicatorAnchor";         Type="enum";    NameEn="Indicator screen anchor";       NameRu="Позиция индикатора на экране";    Options=@("TopLeft","TopCenter","TopRight","LeftCenter","Center","RightCenter","BottomLeft","BottomCenter","BottomRight"); DescEn="Screen corner or edge to anchor the indicator dot."; DescRu="Угол или сторона экрана, к которой привязан индикатор." },
    @{ Key="indicatorOffsetX";        Type="int";     NameEn="Indicator X offset (px)";       NameRu="Отступ индикатора по X (px)";     Min=0; Max=2000; DescEn="Horizontal distance from the screen edge in pixels (min 0)."; DescRu="Горизонтальный отступ от края экрана в пикселях (от 0)." },
    @{ Key="indicatorOffsetY";        Type="int";     NameEn="Indicator Y offset (px)";       NameRu="Отступ индикатора по Y (px)";     Min=0; Max=2000; DescEn="Vertical distance from the screen edge in pixels (min 0).";   DescRu="Вертикальный отступ от края экрана в пикселях (от 0)." },
    @{ Key="indicatorSize";           Type="int";     NameEn="Indicator dot size (px)";       NameRu="Размер индикатора (px)";          Min=8; Max=128;  DescEn="Diameter of the indicator dot in pixels (8 to 128).";         DescRu="Диаметр точки индикатора в пикселях (от 8 до 128)." },
    @{ Key="indicatorOpacity";        Type="float";   NameEn="Indicator opacity";             NameRu="Прозрачность индикатора";         Min=0.1; Max=1.0; DescEn="Overlay dot opacity from 0.1 (faint) to 1.0 (solid).";       DescRu="Непрозрачность точки от 0.1 (почти прозрачная) до 1.0." },
    @{ Key="trayMicIcon";             Type="enum";    NameEn="Tray microphone icon mode";     NameRu="Иконка микрофона в трее";         Options=@("always","connected","never"); OptEn=@("always (Always visible in tray)","connected (Only when headset is connected)","never (Disabled)"); OptRu=@("always (Всегда в трее)","connected (Только при подключённых наушниках)","never (Отключена)"); DescEn="Controls green/red mic status icon in the Windows system tray."; DescRu="Показ зелёного/красного круга микрофона в системном трее." },
    @{ Key="trayBatteryIcon";         Type="bool";    NameEn="Tray headset battery icon";     NameRu="Иконка заряда наушников в трее";  DescEn="Show white battery level gauge in tray while headset is on.";       DescRu="Показывать белую шкалу заряда в трее при включённых наушниках." },
    @{ Key="lowBatteryWarning";       Type="bool";    NameEn="Low battery notifications";     NameRu="Уведомления о низком заряде";     DescEn="Alert when headset battery drops below the threshold.";             DescRu="Предупреждать, когда заряд батареи гарнитуры падает." },
    @{ Key="lowBatteryThreshold";     Type="int";     NameEn="Low battery threshold (%)";     NameRu="Порог низкого заряда (%)";        Min=5; Max=95;   DescEn="Battery percentage (5–95%) that triggers a low battery alert.";      DescRu="Процент заряда (5–95%), ниже которого придёт уведомление." },
    @{ Key="batteryCheckIntervalSec"; NameEn="Battery check interval (sec)";  NameRu="Интервал проверки батареи (сек)"; Min=30; Max=3600; DescEn="How often to poll battery level in seconds (min 30).";        DescRu="Как часто проверять заряд гарнитуры (минимум 30 сек)." }
)

function Edit-Item($item) {
    Load-Cfg
    $t = $ui[$lang]
    $k = $item.Key
    $title = if ($lang -eq "ru") { $item.NameRu } else { $item.NameEn }
    $desc  = if ($lang -eq "ru") { $item.DescRu } else { $item.DescEn }

    Clear-Host
    Write-Host "=================================================================" -ForegroundColor Cyan
    Write-Host "  $title [$k]" -ForegroundColor White
    Write-Host "=================================================================" -ForegroundColor Cyan
    Write-Host " $($t.Desc): $desc" -ForegroundColor Gray
    Write-Host " $($t.Current): $($cfg[$k])" -ForegroundColor Yellow
    Write-Host ""

    switch ($item.Type) {
        "bool" {
            Write-Host "  [1] $($t.OptTrue)"
            Write-Host "  [2] $($t.OptFalse)"
            $ans = Read-Host "`n$($t.PickOpt)"
            if ($ans -eq "1") { Apply-CfgChange $k $true }
            elseif ($ans -eq "2") { Apply-CfgChange $k $false }
        }
        "enum" {
            $labels = if ($lang -eq "ru" -and $item.OptRu) { $item.OptRu } elseif ($item.OptEn) { $item.OptEn } else { $item.Options }
            for ($i = 0; $i -lt $item.Options.Count; $i++) {
                Write-Host ("  [{0}] {1}" -f ($i + 1), $labels[$i])
            }
            $ans = Read-Host "`n$($t.PickOpt)"
            $idx = 0
            if ([int]::TryParse($ans, [ref]$idx) -and $idx -ge 1 -and $idx -le $item.Options.Count) {
                Apply-CfgChange $k $item.Options[$idx - 1]
            }
        }
        "int" {
            $ans = Read-Host ($t.EnterInt -f $item.Min, $item.Max)
            $val = 0
            if ([int]::TryParse($ans, [ref]$val)) {
                Apply-CfgChange $k ([Math]::Max($item.Min, [Math]::Min($item.Max, $val)))
            }
        }
        "float" {
            $ans = (Read-Host ($t.EnterFloat -f $item.Min, $item.Max)) -replace ',', '.'
            $val = 0.0
            if ([double]::TryParse($ans, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$val)) {
                Apply-CfgChange $k ([Math]::Round([Math]::Max($item.Min, [Math]::Min($item.Max, $val)), 2))
            }
        }
        { $_ -in @("render", "capture") } {
            $dir = if ($item.Type -eq "render") { "Render" } else { "Capture" }
            $devs = Get-AudioDevices $dir
            for ($i = 0; $i -lt $devs.Count; $i++) {
                $d = $devs[$i]
                Write-Host ("  [{0}] {1} ({2})" -f ($i + 1), $d.Name, $d.'Device Name') -ForegroundColor White
                Write-Host ("      ID: {0}" -f $d.'Command-Line Friendly ID') -ForegroundColor DarkGray
            }
            $ans = Read-Host "`n$($t.PickDev)"
            $idx = 0
            if ([int]::TryParse($ans, [ref]$idx) -and $idx -ge 1 -and $idx -le $devs.Count) {
                Apply-CfgChange $k $devs[$idx - 1].'Command-Line Friendly ID'
            }
        }
    }
}

while ($true) {
    Load-Cfg
    $t = $ui[$lang]
    Clear-Host
    Write-Host "=========================================================================" -ForegroundColor Cyan
    Write-Host ("  {0}" -f $t.Title) -ForegroundColor White
    Write-Host "=========================================================================" -ForegroundColor Cyan
    for ($i = 0; $i -lt $schema.Count; $i++) {
        $it = $schema[$i]
        $name = if ($lang -eq "ru") { $it.NameRu } else { $it.NameEn }
        $valStr = [string]$cfg[$it.Key]
        if ($valStr.Length -gt 38) { $valStr = $valStr.Substring(0, 35) + "..." }
        Write-Host (" [{0,2}] {1,-34} : {2}" -f ($i + 1), $name, $valStr)
    }
    Write-Host "-------------------------------------------------------------------------" -ForegroundColor DarkGray
    Write-Host "  $($t.RefreshHint)" -ForegroundColor Cyan
    Write-Host "  $($t.LangSwitch)" -ForegroundColor Yellow
    Write-Host "  $($t.ExitHint)" -ForegroundColor Green
    $choice = (Read-Host "`n$($t.MainPrompt)").Trim()
    if ([string]::IsNullOrWhiteSpace($choice) -or $choice -eq "0") { break }
    if ($choice -match '^(?i)r$') { continue }
    if ($choice -match '^(?i)l$') {
        $lang = if ($lang -eq "en") { "ru" } else { "en" }
        continue
    }
    $num = 0
    if ([int]::TryParse($choice, [ref]$num) -and $num -ge 1 -and $num -le $schema.Count) {
        Edit-Item $schema[$num - 1]
    }
}
