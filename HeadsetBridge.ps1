# ==============================================================================
# SINGLE INSTANCE GUARD
# ==============================================================================
$appMutex = New-Object System.Threading.Mutex($false, "Local\HeadsetBridge_SingleInstance_Mutex")
$hasMutex = $false
try {
    $hasMutex = $appMutex.WaitOne(500, $false)
} catch [System.Threading.AbandonedMutexException] {
    $hasMutex = $true
}
if (-not $hasMutex) {
    if ($null -ne $appMutex) { $appMutex.Dispose() }
    exit 0
}

# === PATHS ===
$svvPath    = Join-Path $PSScriptRoot "SoundVolumeView.exe"
$csPath     = Join-Path $PSScriptRoot "HeadsetBridge.cs"
$configPath = Join-Path $PSScriptRoot "config.json"

if (-not (Test-Path $svvPath) -or -not (Test-Path $csPath)) {
    try { $appMutex.ReleaseMutex() } catch {}
    $appMutex.Dispose()
    exit 1
}

# ==============================================================================
# CONFIGURATION (Auto-generate & Hot-Reload config.json)
# ==============================================================================
$wSpeakers = -join ([char[]](0x0414,0x0438,0x043D,0x0430,0x043C,0x0438,0x043A,0x0438))
$wMic      = -join ([char[]](0x041C,0x0438,0x043A,0x0440,0x043E,0x0444,0x043E,0x043D))

$defaultConfig = [ordered]@{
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

function Save-ConfigFile([System.Collections.IDictionary]$cfgData) {
    try {
        $json = $cfgData | ConvertTo-Json -Depth 3
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText($configPath, $json, $utf8NoBom)
    } catch {}
}

function Set-ConfigValue([string]$key, $val) {
    $cfg = [ordered]@{}
    foreach ($k in $defaultConfig.Keys) { $cfg[$k] = $defaultConfig[$k] }
    try {
        if (Test-Path $configPath) {
            $rawJson = [System.IO.File]::ReadAllText($configPath, [System.Text.Encoding]::UTF8)
            $loaded = $rawJson | ConvertFrom-Json
            foreach ($k in $defaultConfig.Keys) {
                $prop = $loaded.PSObject.Properties[$k]
                if ($null -ne $prop) { $cfg[$k] = $prop.Value }
            }
        }
    } catch {}
    $cfg[$key] = $val
    Save-ConfigFile $cfg
}

$script:lastConfigWriteUtc = [DateTime]::MinValue
$script:winFormsLoaded     = $false
$notify                    = $null
$hideTrayAt                = [DateTime]::MaxValue
$indicator                 = $null
$micTray                   = $null
$batTray                   = $null
$script:lastMicTraySig     = ""
$script:lastBatTraySig     = ""
$script:knownBatteryPct    = -1

function Parse-TriMode($rawVal, [string]$fallback) {
    if ($null -eq $rawVal) { return $fallback }
    $s = ([string]$rawVal).Trim().ToLowerInvariant()
    switch ($s) {
        "true"      { return "always" }
        "always"    { return "always" }
        "connected" { return "connected" }
        "false"     { return "never" }
        "never"     { return "never" }
        default     { return $fallback }
    }
}

function Sync-Config([bool]$isBoot) {
    if (-not (Test-Path $configPath)) {
        if ($isBoot) {
            $initCfg = [ordered]@{}
            foreach ($k in $defaultConfig.Keys) { $initCfg[$k] = $defaultConfig[$k] }
            Save-ConfigFile $initCfg
        } else {
            return $false
        }
    }

    $writeUtc = [System.IO.File]::GetLastWriteTimeUtc($configPath)
    if (-not $isBoot -and $writeUtc -eq $script:lastConfigWriteUtc) { return $false }

    $cfg = [ordered]@{}
    foreach ($k in $defaultConfig.Keys) { $cfg[$k] = $defaultConfig[$k] }

    try {
        $rawJson = [System.IO.File]::ReadAllText($configPath, [System.Text.Encoding]::UTF8)
        $loaded = $rawJson | ConvertFrom-Json
        foreach ($k in $defaultConfig.Keys) {
            $prop = $loaded.PSObject.Properties[$k]
            if ($null -ne $prop) { $cfg[$k] = $prop.Value }
        }
        $script:lastConfigWriteUtc = $writeUtc
    } catch {
        if (-not $isBoot) { return $false }
    }

    $script:connectOutputSwitch     = [bool]$cfg.connectOutputSwitch
    $script:disconnectOutputSwitch  = [bool]$cfg.disconnectOutputSwitch
    $script:connectMicSwitch        = [bool]$cfg.connectMicSwitch
    $script:disconnectMicSwitch     = [bool]$cfg.disconnectMicSwitch
    $script:switchMicButton         = [bool]$cfg.switchMicButton
    $script:syncHardwareMute        = [bool]$cfg.syncHardwareMute
    $script:showNotifications       = [bool]$cfg.showNotifications
    $script:showMicIndicator        = Parse-TriMode $cfg.showMicIndicator "connected"
    $script:indicatorRipple         = [bool]$cfg.indicatorRipple
    $script:indicatorAnchor         = [string]$cfg.indicatorAnchor
    $script:indicatorOffsetX        = [int]$cfg.indicatorOffsetX
    $script:indicatorOffsetY        = [int]$cfg.indicatorOffsetY
    $script:indicatorSize           = [int]$cfg.indicatorSize
    $script:indicatorOpacity        = [Math]::Max(0.1, [Math]::Min(1.0, [double]$cfg.indicatorOpacity))
    $script:trayMicIcon             = Parse-TriMode $cfg.trayMicIcon "connected"
    $script:trayBatteryIcon         = [bool]$cfg.trayBatteryIcon
    $script:lowBatteryWarning       = [bool]$cfg.lowBatteryWarning
    $script:lowBatteryThreshold     = [int]$cfg.lowBatteryThreshold
    $script:batteryCheckIntervalSec = [Math]::Max(30, [int]$cfg.batteryCheckIntervalSec)
    $script:headsetOutId            = [string]$cfg.headsetOutId
    $script:speakersOutId           = [string]$cfg.speakersOutId
    $script:headsetMicId            = [string]$cfg.headsetMicId
    $script:defaultMicId            = [string]$cfg.defaultMicId

    $needNotify = ($script:showNotifications -or $script:lowBatteryWarning)
    $needUi = ($needNotify -or ($script:showMicIndicator -ne "never") -or ($script:trayMicIcon -ne "never") -or $script:trayBatteryIcon)
    if ($needUi -and -not $script:winFormsLoaded) {
        Add-Type -AssemblyName System.Windows.Forms
        Add-Type -AssemblyName System.Drawing
        $script:winFormsLoaded = $true
    }

    if ($needNotify) {
        if ($null -eq $script:notify) {
            $script:notify = New-Object System.Windows.Forms.NotifyIcon
            $script:notify.Icon = [System.Drawing.SystemIcons]::Information
            $script:notify.Visible = $false
        }
    } elseif ($null -ne $script:notify) {
        $script:notify.Visible = $false
        $script:notify.Dispose()
        $script:notify = $null
        $script:hideTrayAt = [DateTime]::MaxValue
    }

    return $true
}

[void](Sync-Config $true)

function Show-Popup([string]$title, [string]$text) {
    if ($null -eq $notify -or [string]::IsNullOrWhiteSpace($text)) { return }
    try {
        $notify.BalloonTipTitle = $title
        $notify.BalloonTipText = $text
        $notify.Visible = $true
        $notify.ShowBalloonTip(2500)
        [System.Windows.Forms.Application]::DoEvents()
        $script:hideTrayAt = (Get-Date).AddSeconds(3)
    } catch {
        try { $notify.Visible = $false } catch {}
        $script:hideTrayAt = [DateTime]::MaxValue
    }
}

function Invoke-SvvSetDefault([string]$targetId) {
    if ([string]::IsNullOrWhiteSpace($targetId)) { return }
    try {
        $p = Start-Process -FilePath $svvPath -ArgumentList "/SetDefault `"$targetId`" all" -NoNewWindow -PassThru
        if ($null -ne $p) {
            [void]$p.WaitForExit(500)
            $p.Dispose()
        }
    } catch {}
}

function Set-DefaultAudioDevice([string]$deviceId) {
    if ([string]::IsNullOrWhiteSpace($deviceId)) { return }
    Invoke-SvvSetDefault $deviceId

    $parts = $deviceId -split "\\"
    if ($parts.Count -ge 3) {
        $rawAdapter = $parts[0]
        $baseAdapter = $rawAdapter -replace '^\d+-\s*', ''
        if ($baseAdapter -like "*HyperX Cloud III S*" -or $rawAdapter -ne $baseAdapter) {
            $dir = $parts[$parts.Count - 1]
            $isRender = ($dir -ieq "Render")
            $beforeId = if ($isRender) { [HyperXStatus]::GetDefaultRenderEndpointId() } else { (@([HyperXStatus]::GetDefaultCaptureDeviceIds()) | Select-Object -First 1) }

            for ($i = 2; $i -le 16; $i++) {
                $altId = "$i- $baseAdapter\$($parts[1])\$($parts[2])"
                if ($altId -ieq $deviceId) { continue }
                Invoke-SvvSetDefault $altId
                $afterId = if ($isRender) { [HyperXStatus]::GetDefaultRenderEndpointId() } else { (@([HyperXStatus]::GetDefaultCaptureDeviceIds()) | Select-Object -First 1) }
                if (-not [string]::IsNullOrEmpty($afterId) -and $afterId -ne $beforeId) {
                    break
                }
            }
        }
    }
}

$script:adapterNameCache = @{}
function Get-CaptureDeviceAdapterName([string]$endpointId) {
    if ([string]::IsNullOrWhiteSpace($endpointId)) { return "" }
    if ($script:adapterNameCache.ContainsKey($endpointId)) {
        return $script:adapterNameCache[$endpointId]
    }
    if ($endpointId -match "\}\.\{([0-9a-fA-F\-]+)\}$") {
        $guid = "{$($matches[1])}"
        $regPath = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\Capture\$guid\Properties"
        if (Test-Path $regPath) {
            $props = Get-ItemProperty -Path $regPath -ErrorAction SilentlyContinue
            if ($null -ne $props) {
                $p1 = $props.PSObject.Properties["{b3f8fa53-0004-438e-9003-51a46e139bfc},6"]
                $name = if ($null -ne $p1) { [string]$p1.Value } else { "" }
                if ([string]::IsNullOrWhiteSpace($name)) {
                    $p2 = $props.PSObject.Properties["{a45c254e-df1c-4efd-8020-67d146a850e0},14"]
                    $name = if ($null -ne $p2) { [string]$p2.Value } else { "" }
                }
                if (-not [string]::IsNullOrWhiteSpace($name)) {
                    if ($script:adapterNameCache.Count -ge 32) { $script:adapterNameCache.Clear() }
                    $script:adapterNameCache[$endpointId] = $name
                }
                return $name
            }
        }
    }
    return ""
}

function Get-FriendlyMicLabel([string]$endpointId) {
    $adapter = Get-CaptureDeviceAdapterName $endpointId
    if ($adapter -like "*HyperX Cloud III S*") { return "Headset mic" }
    if ($adapter -like "*USB PnP Audio*") { return "Default PC mic" }
    if (-not [string]::IsNullOrWhiteSpace($adapter)) { return "$adapter mic" }
    return "Active mic"
}

function Get-CombinedMicLabel([string[]]$endpointIds) {
    $labels = @()
    foreach ($id in $endpointIds) {
        $lbl = Get-FriendlyMicLabel $id
        if ($labels -notcontains $lbl) { $labels += $lbl }
    }
    if ($labels.Count -eq 0) { return "Active mic" }
    return ($labels -join " & ")
}

function Get-ActiveMicHardwareTitle([string[]]$endpointIds) {
    $names = @()
    foreach ($id in $endpointIds) {
        $adapter = Get-CaptureDeviceAdapterName $id
        if (-not [string]::IsNullOrWhiteSpace($adapter) -and $names -notcontains $adapter) {
            $names += $adapter
        }
    }
    if ($names.Count -eq 0) { return "Microphone" }
    return ($names -join " & ")
}

function Get-HeadsetCaptureEndpointId {
    if ([string]::IsNullOrWhiteSpace($headsetMicId)) { return "" }
    $ids = @([HyperXStatus]::GetActiveCaptureDeviceIds())
    $headsetPrefix = (($headsetMicId -split "\\")[0]) -replace '^\d+-\s*', ''
    foreach ($id in $ids) {
        if ($id -ieq $headsetMicId) { return $id }
        $adapter = Get-CaptureDeviceAdapterName $id
        if ($adapter -ilike "*HyperX Cloud III S*") { return $id }
        if (-not [string]::IsNullOrWhiteSpace($headsetPrefix) -and $adapter -ilike "*$headsetPrefix*") { return $id }
    }
    return ""
}

function Test-IsHeadsetMicActive {
    $hsId = Get-HeadsetCaptureEndpointId
    if ([string]::IsNullOrEmpty($hsId)) { return $false }
    $defaultIds = @([HyperXStatus]::GetDefaultCaptureDeviceIds())
    return ($defaultIds -contains $hsId)
}

function Set-TrayTooltip([System.Windows.Forms.NotifyIcon]$ni, [string]$text) {
    if ($null -eq $ni) { return }
    if ($text.Length -gt 63) { $text = $text.Substring(0, 60) + "..." }
    $ni.Text = $text
}

function Dispose-TrayIcon([System.Windows.Forms.NotifyIcon]$ni) {
    if ($null -eq $ni) { return }
    try {
        $ni.Visible = $false
        if ($null -ne $ni.ContextMenuStrip) { $ni.ContextMenuStrip.Dispose() }
        if ($null -ne $ni.Icon) { $ni.Icon.Dispose() }
        $ni.Dispose()
    } catch {}
}

function New-TrayContextMenu([string]$targetType) {
    $menu = New-Object System.Windows.Forms.ContextMenuStrip
    $menu.ShowImageMargin = $false
    $itemSettings = $menu.Items.Add("Settings")
    $itemManage   = $menu.Items.Add("ManageTask")
    [void]$menu.Items.Add("-")
    $itemHide     = $menu.Items.Add("Hide")

    $scriptRootCopy = $PSScriptRoot
    $itemSettings.Add_Click({
        $cmd = Join-Path $scriptRootCopy "SetupConfig.cmd"
        if (Test-Path $cmd) { Start-Process -FilePath "cmd.exe" -ArgumentList "/c `"$cmd`"" -WorkingDirectory $scriptRootCopy }
    }.GetNewClosure())

    $itemManage.Add_Click({
        $cmd = Join-Path $scriptRootCopy "ManageTask.cmd"
        if (Test-Path $cmd) { Start-Process -FilePath "cmd.exe" -ArgumentList "/c `"$cmd`"" -WorkingDirectory $scriptRootCopy }
    }.GetNewClosure())

    $itemHide.Add_Click({
        if ($targetType -eq "mic") {
            $script:trayMicIcon = "never"
            Set-ConfigValue "trayMicIcon" "never"
            if ($null -ne $script:micTray) {
                Dispose-TrayIcon $script:micTray
                $script:micTray = $null
                $script:lastMicTraySig = ""
            }
        } elseif ($targetType -eq "battery") {
            $script:trayBatteryIcon = $false
            Set-ConfigValue "trayBatteryIcon" $false
            if ($null -ne $script:batTray) {
                Dispose-TrayIcon $script:batTray
                $script:batTray = $null
                $script:lastBatTraySig = ""
            }
        }
    }.GetNewClosure())

    return $menu
}

function Test-ShouldShowIndicator {
    if ($script:showMicIndicator -eq "always") { return $true }
    if ($script:showMicIndicator -eq "connected") { return ($script:lastConnected -eq $true) }
    return $false
}

function Test-ShouldShowMicTray {
    if ($script:trayMicIcon -eq "always") { return $true }
    if ($script:trayMicIcon -eq "connected") { return ($script:lastConnected -eq $true) }
    return $false
}

function Test-ShouldShowBatteryTray {
    return ($script:trayBatteryIcon -and ($script:lastConnected -eq $true))
}

function Test-AnyTrayMenuOpen {
    if ($null -ne $script:micTray -and $null -ne $script:micTray.ContextMenuStrip -and $script:micTray.ContextMenuStrip.Visible) { return $true }
    if ($null -ne $script:batTray -and $null -ne $script:batTray.ContextMenuStrip -and $script:batTray.ContextMenuStrip.Visible) { return $true }
    return $false
}

function Update-IndicatorInstance([bool]$forceRecreate) {
    if (Test-ShouldShowIndicator) {
        if ($forceRecreate -and $null -ne $script:indicator) {
            if (-not $script:indicator.IsDisposed) { $script:indicator.Close(); $script:indicator.Dispose() }
            $script:indicator = $null
        }
        if ($null -eq $script:indicator) {
            $script:indicator = New-Object MicIndicatorForm($script:indicatorAnchor, $script:indicatorOffsetX, $script:indicatorOffsetY, $script:indicatorSize, $script:indicatorOpacity, $script:indicatorRipple)
            $script:indicator.SetMuteVisual([HyperXStatus]::GetActualMicMuteState())
            [System.Windows.Forms.Application]::DoEvents()
        }
    } elseif ($null -ne $script:indicator) {
        if (-not $script:indicator.IsDisposed) { $script:indicator.Close(); $script:indicator.Dispose() }
        $script:indicator = $null
    }
}

function Update-TrayIcons {
    if (Test-ShouldShowMicTray) {
        if ($null -eq $script:micTray) {
            $script:micTray = New-Object System.Windows.Forms.NotifyIcon
            $script:micTray.ContextMenuStrip = New-TrayContextMenu "mic"
            $script:lastMicTraySig = ""
        }
        $mState = [HyperXStatus]::GetActualMicMuteState()
        $defIds = @([HyperXStatus]::GetDefaultCaptureDeviceIds())
        $hwTitle = Get-ActiveMicHardwareTitle $defIds
        $statusWord = if ($mState -eq 1) { "Muted" } elseif ($mState -eq 0) { "Active" } else { "Unknown" }
        $tip = "${hwTitle}: $statusWord"
        $sig = "$mState|$tip"
        if ($sig -ne $script:lastMicTraySig) {
            [TrayIconFactory]::UpdateMicIcon($script:micTray, $mState)
            Set-TrayTooltip $script:micTray $tip
            $script:lastMicTraySig = $sig
        }
        if (-not $script:micTray.Visible) { $script:micTray.Visible = $true }
    } elseif ($null -ne $script:micTray) {
        Dispose-TrayIcon $script:micTray
        $script:micTray = $null
        $script:lastMicTraySig = ""
    }

    if (Test-ShouldShowBatteryTray) {
        if ($null -eq $script:batTray) {
            $script:batTray = New-Object System.Windows.Forms.NotifyIcon
            $script:batTray.ContextMenuStrip = New-TrayContextMenu "battery"
            $script:lastBatTraySig = ""
        }
        $pct = $script:knownBatteryPct
        $tip = if ($pct -ge 0) { "HyperX Cloud III S Wireless`n$pct% Battery" } else { "HyperX Cloud III S Wireless`nChecking battery..." }
        $sig = "$pct|$($script:lowBatteryThreshold)"
        if ($sig -ne $script:lastBatTraySig) {
            [TrayIconFactory]::UpdateBatteryIcon($script:batTray, $pct, $script:lowBatteryThreshold)
            Set-TrayTooltip $script:batTray $tip
            $script:lastBatTraySig = $sig
        }
        if (-not $script:batTray.Visible) { $script:batTray.Visible = $true }
    } elseif ($null -ne $script:batTray) {
        Dispose-TrayIcon $script:batTray
        $script:batTray = $null
        $script:lastBatTraySig = ""
    }
}

$donglePath = $null
$dongleEverFound = $false
$nextDongleSearchTime = [DateTime]::MinValue
$lastConnected = $null
$cleanOffStreak = 0
$usbLostStreak = 0

$prevHwMuteState = $null
$lastMuteToggleTime = [DateTime]::MinValue
$lastAppliedMuteState = $null
$lastActiveCaptureIds = @()
$ignoreHwMuteUntil = [DateTime]::MinValue
$pendingHsResync = $false

$nextBatteryCheckTime = [DateTime]::MinValue
$lastLowBatAlertTime  = [DateTime]::MinValue

try {
    if (-not $script:winFormsLoaded) {
        Add-Type -AssemblyName System.Windows.Forms
        Add-Type -AssemblyName System.Drawing
        $script:winFormsLoaded = $true
    }
    if (-not ([System.Management.Automation.PSTypeName]'HyperXStatus').Type) {
        Add-Type -Path $csPath -ReferencedAssemblies System.Windows.Forms, System.Drawing
    }
    [HyperXStatus]::Cleanup()
    Update-IndicatorInstance $false
    Update-TrayIcons

    while ($true) {
        try {
            $now = Get-Date
            $prevHsOut = $headsetOutId; $prevSpkOut = $speakersOutId
            $prevHsMic = $headsetMicId; $prevDefMic = $defaultMicId

            if (Sync-Config $false) {
                Update-IndicatorInstance $true
                Update-TrayIcons
                if ($lowBatteryWarning -or $trayBatteryIcon) {
                    $nextBatteryCheckTime = $now.AddSeconds(2)
                } else {
                    $nextBatteryCheckTime = [DateTime]::MaxValue
                    $lastLowBatAlertTime  = [DateTime]::MinValue
                }

                if ($lastConnected -eq $true) {
                    if ($connectOutputSwitch -and $headsetOutId -ne $prevHsOut) { Set-DefaultAudioDevice $headsetOutId }
                    if ($connectMicSwitch -and $headsetMicId -ne $prevHsMic) { Set-DefaultAudioDevice $headsetMicId }
                } elseif ($lastConnected -eq $false) {
                    if ($disconnectOutputSwitch -and $speakersOutId -ne $prevSpkOut) { Set-DefaultAudioDevice $speakersOutId }
                    if ($disconnectMicSwitch -and $defaultMicId -ne $prevDefMic) { Set-DefaultAudioDevice $defaultMicId }
                }
            }

            if ($null -ne $notify -and $notify.Visible -and $now -ge $hideTrayAt) {
                $notify.BalloonTipText = ""
                $notify.Visible = $false
                [System.Windows.Forms.Application]::DoEvents()
                $hideTrayAt = [DateTime]::MaxValue
            }

            if (-not $donglePath -and $now -ge $nextDongleSearchTime) {
                $devs = @(Get-PnpDevice -Class HIDClass -Status OK -ErrorAction SilentlyContinue |
                          Where-Object { $_.InstanceId -like "HID\VID_03F0&PID_06BE*COL05*" })
                foreach ($d in $devs) {
                    $candPath = "\\?\" + ($d.InstanceId -replace "\\", "#") + "#{4d1e55b2-f16f-11cf-88cb-001111000030}"
                    if ([HyperXStatus]::CanOpenHidPath($candPath)) {
                        $donglePath = $candPath
                        $dongleEverFound = $true
                        break
                    }
                }
                if (-not $donglePath) {
                    $nextDongleSearchTime = $now.AddMilliseconds(1500)
                }
            }

            $needBattery = ($lowBatteryWarning -or $trayBatteryIcon)
            $checkMute = ($switchMicButton -or $syncHardwareMute)
            $doBatCheck = ($needBattery -and $lastConnected -eq $true -and $now -ge $nextBatteryCheckTime)
            $poll = [HyperXStatus]::PollDongle($donglePath, $checkMute, $doBatCheck)
            $state = $poll[0]
            $batLevel = $poll[1]

            $targetConnected = $lastConnected
            $desiredWindowsMute = $lastAppliedMuteState
            $buttonDoublePressed = $false
            $hwMuteChanged = $false

            if ($state -eq 0) {
                $usbLostStreak = 0
                $cleanOffStreak++
                if ($cleanOffStreak -ge 2) {
                    $targetConnected = $false
                    $prevHwMuteState = $null
                    $lastMuteToggleTime = [DateTime]::MinValue
                    $desiredWindowsMute = $false
                    $ignoreHwMuteUntil = [DateTime]::MinValue
                    $pendingHsResync = $false
                }
            } elseif ($state -eq -3 -or $state -eq -1) {
                $cleanOffStreak = 0
                $usbLostStreak++
                if ($state -eq -3 -or $usbLostStreak -ge 3) {
                    $donglePath = $null
                    $nextDongleSearchTime = $now.AddMilliseconds(500)
                }
                $neededUsbStreak = if ($null -eq $lastConnected) { if ($dongleEverFound) { 2 } else { 4 } } else { 8 }
                if ($usbLostStreak -ge $neededUsbStreak) {
                    $targetConnected = $false
                    $prevHwMuteState = $null
                    $lastMuteToggleTime = [DateTime]::MinValue
                    $desiredWindowsMute = $false
                    $ignoreHwMuteUntil = [DateTime]::MinValue
                    $pendingHsResync = $false
                }
            } elseif ($state -eq -2) {
            } else {
                $cleanOffStreak = 0
                $usbLostStreak = 0
                $targetConnected = $true
                $isEchoFromUsb = ($now -lt $ignoreHwMuteUntil)

                if ($isEchoFromUsb) {
                    $prevHwMuteState = $state
                } else {
                    if ($pendingHsResync -and $null -ne $lastAppliedMuteState -and (($state -eq 2) -ne $lastAppliedMuteState)) {
                        $hsCapId = Get-HeadsetCaptureEndpointId
                        if (-not [string]::IsNullOrEmpty($hsCapId)) {
                            [HyperXStatus]::SetEndpointMute($hsCapId, [bool]$lastAppliedMuteState)
                        }
                        $ignoreHwMuteUntil = $now.AddMilliseconds(1200)
                        $pendingHsResync = $false
                        $prevHwMuteState = $state
                    } else {
                        $pendingHsResync = $false
                        $hwMuteChanged = ($null -ne $prevHwMuteState -and $state -ne $prevHwMuteState)
                        if ($null -eq $prevHwMuteState -or $hwMuteChanged) {
                            $desiredWindowsMute = ($state -eq 2)
                        }

                        if ($switchMicButton -and $hwMuteChanged) {
                            $deltaMs = ($now - $lastMuteToggleTime).TotalMilliseconds
                            if ($deltaMs -ge 0 -and $deltaMs -le 2000) {
                                $buttonDoublePressed = $true
                                $lastMuteToggleTime = [DateTime]::MinValue
                            } else {
                                $lastMuteToggleTime = $now
                            }
                        }
                        $prevHwMuteState = $state
                    }
                }
            }
            $isInitialBoot = ($null -eq $lastConnected)
            $msgs = @()

            $connectionChanged = ($null -ne $targetConnected -and $targetConnected -ne $lastConnected)
            if ($connectionChanged) {
                $lastConnected = $targetConnected
                Update-IndicatorInstance $false
                $lastMuteToggleTime = [DateTime]::MinValue
                if ($targetConnected) {
                    Start-Sleep -Milliseconds 250
                    $nextBatteryCheckTime = if ($lowBatteryWarning -or $trayBatteryIcon) { (Get-Date).AddSeconds(5) } else { [DateTime]::MaxValue }
                } else {
                    $lastLowBatAlertTime = [DateTime]::MinValue
                    $script:knownBatteryPct = -1
                }
                if (-not $isInitialBoot -or $targetConnected) {
                    $msgs += if ($targetConnected) { "Headset connected" } else { "Headset disconnected" }
                }

                if ($targetConnected -and $connectOutputSwitch) {
                    Set-DefaultAudioDevice $headsetOutId
                } elseif (-not $targetConnected -and $disconnectOutputSwitch) {
                    Set-DefaultAudioDevice $speakersOutId
                }
            }

            $micAction = $null
            if ($connectionChanged) {
                if ($targetConnected -and $connectMicSwitch) {
                    $micAction = "headset"
                } elseif (-not $targetConnected -and $disconnectMicSwitch) {
                    $micAction = "default"
                }
            }
            if ($buttonDoublePressed -and $switchMicButton) {
                $currentlyHeadset = if ($null -ne $micAction) { ($micAction -eq "headset") } else { Test-IsHeadsetMicActive }
                $micAction = if ($currentlyHeadset) { "default" } else { "headset" }
            }

            if ($null -ne $micAction) {
                $useHeadset = ($micAction -eq "headset")
                $micId = if ($useHeadset) { $headsetMicId } else { $defaultMicId }
                if (-not [string]::IsNullOrWhiteSpace($micId)) {
                    Set-DefaultAudioDevice $micId
                    for ($w = 0; $w -lt 8; $w++) {
                        Start-Sleep -Milliseconds 25
                        $isNowHeadset = Test-IsHeadsetMicActive
                        if (($useHeadset -and $isNowHeadset) -or (-not $useHeadset -and -not $isNowHeadset)) { break }
                    }
                    if (-not $isInitialBoot -or $targetConnected -or $buttonDoublePressed) {
                        $msgs += if ($useHeadset) { "Headset mic active" } else { "Default PC mic active" }
                    }
                }
            }

            if ($syncHardwareMute) {
                if ($targetConnected -eq $true) {
                    $currentIds = @([HyperXStatus]::GetDefaultCaptureDeviceIds())
                    $actualWinMute = [HyperXStatus]::GetActualMicMuteState()
                    $winUiChanged = (-not $hwMuteChanged -and -not $connectionChanged -and $null -ne $lastAppliedMuteState -and $actualWinMute -ne -1 -and (($actualWinMute -eq 1) -ne $lastAppliedMuteState))

                    if ($winUiChanged) {
                        $desiredWindowsMute = ($actualWinMute -eq 1)
                        $ignoreHwMuteUntil = (Get-Date).AddMilliseconds(2600)
                        $lastMuteToggleTime = [DateTime]::MinValue
                        $pendingHsResync = $true
                    }

                    if ($currentIds.Count -gt 0 -and $null -ne $desiredWindowsMute) {
                        $muteStateChanged = ($desiredWindowsMute -ne $lastAppliedMuteState)
                        $captureDevChanged = (($currentIds -join "|") -ne ($lastActiveCaptureIds -join "|"))

                        if ($muteStateChanged -or $captureDevChanged) {
                            foreach ($oldId in $lastActiveCaptureIds) {
                                if ($currentIds -notcontains $oldId) {
                                    [HyperXStatus]::SetEndpointMute($oldId, $false)
                                }
                            }

                            foreach ($cid in $currentIds) {
                                [HyperXStatus]::SetEndpointMute($cid, [bool]$desiredWindowsMute)
                            }

                            $hsCapId = Get-HeadsetCaptureEndpointId
                            if (-not [string]::IsNullOrEmpty($hsCapId) -and $currentIds -notcontains $hsCapId) {
                                [HyperXStatus]::SetEndpointMute($hsCapId, [bool]$desiredWindowsMute)
                            }

                            $suppressUnmuteOnConnect = ($connectionChanged -and -not $desiredWindowsMute)
                            if (-not $isInitialBoot -or $desiredWindowsMute) {
                                if (($muteStateChanged -or $desiredWindowsMute) -and -not $suppressUnmuteOnConnect -and -not ($buttonDoublePressed -and -not $desiredWindowsMute)) {
                                    $micLabel = Get-CombinedMicLabel $currentIds
                                    $muteWord = if ($desiredWindowsMute) { "muted" } else { "unmuted" }
                                    $msgs += "$micLabel $muteWord"
                                }
                            }

                            $lastAppliedMuteState = $desiredWindowsMute
                            $lastActiveCaptureIds = $currentIds
                        }
                    }
                } elseif ($connectionChanged -and $targetConnected -eq $false) {
                    $currentIds = @([HyperXStatus]::GetDefaultCaptureDeviceIds())
                    $allToUnmute = @($lastActiveCaptureIds + $currentIds | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique)
                    foreach ($uid in $allToUnmute) {
                        [HyperXStatus]::SetEndpointMute($uid, $false)
                    }
                    $lastAppliedMuteState = $false
                    $lastActiveCaptureIds = @()
                }
            }

            $outMsgs = @()
            if ($showNotifications -and $msgs.Count -gt 0) {
                $outMsgs += $msgs
            }

            if ($needBattery -and $doBatCheck) {
                if ($batLevel -lt 0) {
                    $nextBatteryCheckTime = (Get-Date).AddSeconds(60)
                } else {
                    $script:knownBatteryPct = $batLevel
                    $nextBatteryCheckTime = (Get-Date).AddSeconds($batteryCheckIntervalSec)
                    if ($lowBatteryWarning) {
                        if ($batLevel -le $lowBatteryThreshold) {
                            if (((Get-Date) - $lastLowBatAlertTime).TotalMinutes -ge 15) {
                                $outMsgs += "Low battery: $batLevel%"
                                $lastLowBatAlertTime = Get-Date
                            }
                        } else {
                            $lastLowBatAlertTime = [DateTime]::MinValue
                        }
                    }
                }
            }

            if ($outMsgs.Count -gt 0) {
                Show-Popup "HeadsetBridge" ($outMsgs -join "`n")
            }

            if ((Test-ShouldShowIndicator) -and $null -ne $indicator) {
                $indicator.SetMuteVisual([HyperXStatus]::GetActualMicMuteState())
            }
            Update-TrayIcons
            if ($script:winFormsLoaded) {
                [System.Windows.Forms.Application]::DoEvents()
            }
        } catch {
            $donglePath = $null
            $nextDongleSearchTime = (Get-Date).AddMilliseconds(2000)
        }

        $isAnimating = ((Test-ShouldShowIndicator) -and $null -ne $indicator -and $indicator.IsAnimating)
        $isMenuOpen  = (Test-AnyTrayMenuOpen)

        if ($isAnimating -or $isMenuOpen) {
            $waitUntil = (Get-Date).AddMilliseconds(650)
            while ((Get-Date) -lt $waitUntil) {
                [System.Windows.Forms.Application]::DoEvents()
                $stillAnim = ((Test-ShouldShowIndicator) -and $null -ne $indicator -and $indicator.IsAnimating)
                $stillMenu = (Test-AnyTrayMenuOpen)
                if (-not $stillAnim -and -not $stillMenu) {
                    $remMs = [int]($waitUntil - (Get-Date)).TotalMilliseconds
                    if ($remMs -gt 0) { Start-Sleep -Milliseconds $remMs }
                    break
                }
                Start-Sleep -Milliseconds 16
            }
        } else {
            Start-Sleep -Milliseconds 650
        }
    }
} finally {
    if ($null -ne $notify) { $notify.Visible = $false; $notify.Dispose() }
    Dispose-TrayIcon $script:micTray
    Dispose-TrayIcon $script:batTray
    if ($null -ne $indicator -and -not $indicator.IsDisposed) { $indicator.Close(); $indicator.Dispose() }
    [HyperXStatus]::Cleanup()
    if ($null -ne $appMutex) {
        try { $appMutex.ReleaseMutex() } catch {}
        $appMutex.Dispose()
    }
}
