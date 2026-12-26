# AGENTS.md — Technical Specification & AI Guidelines

## 0. Instruction Precedence

* **Model-Specific Overrides:** A project workspace or user environment may contain a dedicated instruction file tailored to a specific AI model or agent (e.g., `GEMINI.md`, `CLAUDE.md`).
* **Priority Rule:** If a model-specific instruction file is present, its rules take precedence over the general guidelines in `AGENTS.md` (such as workflow, response formatting, or file delivery methods). If no model-specific file exists, `AGENTS.md` serves as the primary authoritative instruction set.

## 1. Project Overview & Repository Structure

**HeadsetBridge** is a Windows 10/11 background companion utility for the **HyperX Cloud III S Wireless** (`VID_03F0&PID_06BE`), built with PowerShell 5.1, C# (`HeadsetBridge.cs`: Win32 HID API, COM Core Audio `IAudioEndpointVolume`, 32-bit Per-Pixel Alpha Layered Window, GDI+ Tray Icon Generator), and NirSoft `SoundVolumeView.exe`.

```text
headset-bridge/
├── media/
│   ├── headset_bridge_demo_1.mp4    # 60 FPS overlay & sync demonstration video
│   └── headset_bridge_image_1.png   # Annotated UI & feature overview screenshot
├── .gitignore                       # Excludes local config, NirSoft binaries, and WIP files
├── AGENTS.md                        # Technical specification, protocol details & AI guidelines
├── HeadsetBridge.cs                 # C# native module (HID I/O, Core Audio COM, Overlay, Tray Icons)
├── HeadsetBridge.ps1                # Main background daemon (config hot-reload, polling loop, tray UI)
├── LICENSE                          # MIT License (generated on GitHub)
├── ManageTask.cmd                   # Non-admin Task Scheduler autostart & lifecycle manager
├── README.md                        # Bilingual (EN/RU) user documentation
├── SetupConfig.cmd                  # Interactive bilingual (EN/RU) CLI configuration wizard
├── config.json                      # [gitignored] Auto-generated hot-reload user configuration
├── SoundVolumeView.exe              # [gitignored] External NirSoft CLI audio routing utility
└── SoundVolumeView.cfg              # [gitignored] Auto-generated NirSoft settings file
```

### File Descriptions

* `HeadsetBridge.cs` — Native C# classes (`HyperXStatus`, `MicIndicatorForm`, `TrayIconFactory`) compiled via `Add-Type -Path` on startup; handles Win32 overlapped HID I/O, HID path probing (`CanOpenHidPath`), Core Audio COM interfaces (default render/capture endpoint queries and mute control), 32-bit layered alpha overlay rendering, and dynamic 32×32 tray icons with `DestroyIcon` cleanup.
* `HeadsetBridge.ps1` — Main polling loop (`650 ms`), auto-generation and hot-reload of `config.json` (`Sync-Config` via `GetLastWriteTimeUtc` with immediate device ID application), USB port-switch resilience (`CanOpenHidPath` enumeration and numeric endpoint prefix probing `2- `..`16- `), single-instance guard (`Local\HeadsetBridge_SingleInstance_Mutex`), adapter name registry cache, and tray `ContextMenuStrip` handlers (`Settings`, `ManageTask`, `Hide`).
* `SetupConfig.cmd` — Interactive bilingual (EN default, switchable to RU via `L`) CLI wizard with descriptions, options, audio device enumeration via `SoundVolumeView.exe /sjson`, and instant `config.json` saving.
* `ManageTask.cmd` — Non-admin Task Scheduler manager (creates, stops, restarts, and removes the background task running in the current user's interactive session).
* `config.json` *(gitignored)* — UTF-8 (no BOM) configuration file (auto-generated on boot, hot-reloaded on modification).
* `SoundVolumeView.exe` *(gitignored)* — External NirSoft CLI tool used for `/SetDefault "<ID>" all` and device enumeration.
* `media/` — Demonstration assets (`headset_bridge_image_1.png`, `headset_bridge_demo_1.mp4`) embedded in `README.md`; working source files in `media/WIP/` are gitignored.
* `README.md` & `AGENTS.md` — Bilingual user guide (`README.md`) and technical specification / AI context prompt (`AGENTS.md`).

## 2. HID Protocol (`VID_03F0&PID_06BE`) & USB Audio Behavior

* **Interface Discovery:** `Get-PnpDevice -Class HIDClass -Status OK` matching `HID\VID_03F0&PID_06BE*COL05*` (`UsagePage: 0x01C0`, `Usage: 0x0001`, `64-byte` reports), iterating all matching nodes and selecting the first path verified openable via `HyperXStatus.CanOpenHidPath` so stale PnP nodes after switching USB ports are skipped.
* **Device Path Format:** `\?\<InstanceId with \ replaced by #>#{4d1e55b2-f16f-11cf-88cb-001111000030}`.
* **64-Byte Report Structure (`Report ID = 0x0C`):**
  * **Connection Status (`op = 0x02`):** `inBuf[6] != 0x00` = connected, `0x00` = powered off / disconnected.
  * **Hardware Mute Status (`op = 0x04`):** `inBuf[6] == 0x01` = muted, `0x00` = unmuted.
  * **Battery Level (`op = 0x06`):** `inBuf[6]` in `0x00..0x64` (`0..100%`), otherwise `-1` (RF link not ready; retry deferred by `60 s`).
* **Single-Session Polling (`HyperXStatus.PollDongle`):** Opens one `SafeFileHandle` per `650 ms` tick and sequentially queries connection (`0x02`), mute (`0x04`), and battery (`0x06`, only when `lowBatteryWarning` or `trayBatteryIcon` is enabled and due) with `15 ms` inter-command delays to prevent dongle controller overload.
* **USB → HID Echo Suppression (`$ignoreHwMuteUntil` & `$pendingHsResync`):** When Windows UI mute changes (`$winUiChanged`), the script propagates mute to the headset capture endpoint (`Get-HeadsetCaptureEndpointId`). `usbaudio2.sys` sends a USB Audio Feature Unit command to the dongle, causing the headset to update its HID `0x04` register after playing voice prompts. To prevent false double-press triggers during rapid Windows UI clicks, `$lastMuteToggleTime` is reset, `$ignoreHwMuteUntil` is set to `2600 ms`, and `$pendingHsResync` triggers a single follow-up `SetEndpointMute` if the headset missed a rapid toggle.

## 3. Critical Implementation Details

* **Overlapped HID I/O (`SendQuery`):** Asynchronous `WriteFile` (`200 ms` timeout) + up to 3 `ReadFile` attempts (`280 ms` / `50 ms` timeouts) filtering by `inBuf[0]==0x0C && inBuf[1]==0x02 && inBuf[5]==op` to discard unsolicited push packets. Buffers are pinned via `GCHandleType.Pinned` / `Marshal.AllocHGlobal`; timeouts call `CancelIoEx` + `GetOverlappedResult(..., true)`.
* **Split Disconnect Debounce & USB Port Migration (`$cleanOffStreak` vs. `$usbLostStreak`):**
  * Explicit dongle report of headset power-off (`$state == 0`) triggers disconnect in `2` ticks (`~1.3 s` at `650 ms` loop interval).
  * USB handle loss (`$state == -3`) immediately clears `$donglePath` for re-discovery, while bus timeouts (`$state == -1`) clear `$donglePath` after `3` consecutive ticks (`$usbLostStreak -ge 3`) to recover from USB port changes; full disconnect requires `8` ticks (`~5.5 s`; `2` or `4` ticks on cold boot) to prevent speaker switchover during transient dongle resets.
  * `Set-DefaultAudioDevice` probes numeric Windows audio endpoint prefixes (`2- ` through `16- `) whenever the base Friendly ID does not change the active render/capture endpoint (`GetDefaultRenderEndpointId` / `GetDefaultCaptureDeviceIds`).
* **Core Audio COM (`HyperXStatus`):** Uses `MMDeviceEnumerator` (`BCDE0395-E52F-467C-8E3D-C4579291692E`) and `IAudioEndpointVolume` (`5CDF2C82-841E-4546-9722-0CF74078229A`) with automatic RCW recreation on RPC errors after sleep (`0x800706BA` / `0x80010108`) and explicit `Marshal.ReleaseComObject` via `SafeRelease`.
* **Per-Pixel Alpha Animated Overlay (`MicIndicatorForm`):** `AutoScaleMode.None`, extended styles `WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_TRANSPARENT | WS_EX_LAYERED | WS_EX_NOACTIVATE` (`0x080800A8`), 3 visibility modes via `showMicIndicator` (`"always"`, `"connected"` default, `"never"`, plus legacy `true`/`false` compatibility) evaluated by `Test-ShouldShowIndicator`, 9 screen anchors (`indicatorAnchor`, default `"TopLeft"`), rendered via Win32 `UpdateLayeredWindow` (`AC_SRC_ALPHA = 1`, default `indicatorSize = 18`, `indicatorOpacity = 0.6`). Runs a parallel pulse queue (`List<RipplePulse>`, max 4 concurrent waves, `750 ms` duration) on a `20 ms` timer with `16 ms` `Application.DoEvents()` pumping in the main loop strictly while `IsAnimating` or `Test-AnyTrayMenuOpen` is true (`0.00%` CPU when idle).
* **Dynamic System Tray Icons (`TrayIconFactory`):**
  * `trayMicIcon` (`"always"`, `"connected"` default, `"never"`): renders a 32×32 green/red circle icon (`UpdateMicIcon`) with tooltip `<Device Name>: Active|Muted`.
  * `trayBatteryIcon` (`bool`, default `true`): visible only while headset is connected (`$lastConnected -eq $true`); renders a white vertical battery gauge (`UpdateBatteryIcon`, red fill at `<= lowBatteryThreshold`) with tooltip `HyperX Cloud III S Wireless` + `% Battery`.
  * Both tray icons attach a compact `ContextMenuStrip` (`ShowImageMargin = $false`) with **Settings** (`SetupConfig.cmd`), **ManageTask** (`ManageTask.cmd`), and **Hide** (persists `"never"` or `false` to `config.json` via `Set-ConfigValue`). Native `HICON` handles are released immediately via `DestroyIcon`.

## 4. Roadmap

1. **Provider Pattern Scaling:** Abstract headset status polling into pluggable providers (e.g., `headsetcontrol.exe` CLI or PnP/Bluetooth event monitors) to support additional wireless headsets.

## 5. AI Audit & Refactoring Rules

1. **Critical Bugs Only:** Flag only defects causing crashes, deadlocks, resource/handle leaks (Win32, COM, GDI, Mutex), or broken core functionality in real-world scenarios.
2. **No Micro-Optimizations:** Do not add defensive boilerplate for near-zero probability edge cases or refactor working code for stylistic preference.
3. **Anti-Overengineering:** Remove artificial abstractions and redundant workarounds while preserving 100% functionality and simplicity.
4. **Right to No Edits:** If no critical bugs or overengineering exist, explicitly confirm the code is clean without rewriting files.
5. **Output Chunking:** Split long code outputs into compact chunks (max ~90 lines per block) to prevent markdown renderer truncation.

## 6. AI Context Prompt

> Project `HeadsetBridge` (Windows 10/11, PowerShell 5.1 + C# `HeadsetBridge.cs` Win32 HID API, COM Core Audio `IAudioEndpointVolume`, 32-bit Per-Pixel Alpha Layered Overlay, GDI+ Tray Icons + `SoundVolumeView.exe`). Automates playback routing, mic switching, two-way Mute sync (headset ↔ Windows UI), tray status/battery icons, and battery alerts for **HyperX Cloud III S Wireless** (`VID_03F0&PID_06BE`). Config in `config.json` (auto-generated + hot-reload via `Sync-Config` using `GetLastWriteTimeUtc` with instant device ID application + interactive bilingual EN/RU `SetupConfig.cmd`). Single-instance mutex `Local\HeadsetBridge_SingleInstance_Mutex`. Polls `Get-PnpDevice -Class HIDClass` (`COL05`, `UsagePage 0x01C0`, GUID `{4d1e55b2-f16f-11cf-88cb-001111000030}`, verified via `CanOpenHidPath`) every `650 ms` via single-handle `PollDongle` (64-byte reports, `WriteFile` + `ReadFile` drain up to 3 attempts, `GCHandle` pinning, `OVERLAPPED` + `CancelIoEx`, `15 ms` inter-op delay). Opcodes: `0x02` (link), `0x04` (mute), `0x06` (battery `0..100`, polled only when `lowBatteryWarning` or `trayBatteryIcon` is enabled). Split disconnect debounce: `$cleanOffStreak` (`2` ticks ≈ `1.3 s` on `$state == 0`) vs. `$usbLostStreak` (`8` ticks ≈ `5.5 s` on `$state == -3/-1`, clearing `$donglePath` immediately on `-3` or after `3` ticks on `-1` for USB port-switch recovery). `Set-DefaultAudioDevice` probes `2- `..`16- ` endpoint prefixes when Windows renumbers USB audio ports. Two-way Mute sync: Windows UI clicks (`$winUiChanged`) propagate to `Get-HeadsetCaptureEndpointId`, reset `$lastMuteToggleTime`, set `$ignoreHwMuteUntil` to `2600 ms`, and flag `$pendingHsResync`. `MicIndicatorForm` uses `UpdateLayeredWindow` (`indicatorOpacity` default `0.6`, `indicatorSize` default `18`), `showMicIndicator` (`"always"` / `"connected"` default / `"never"`), 9 anchors (`indicatorAnchor` default `"TopLeft"`), and 60 FPS triple-layer pulse animation (`indicatorRipple`, max 4 concurrent waves, `750 ms`). `TrayIconFactory` renders `trayMicIcon` (`"connected"` default, tooltip `<Device>: Active|Muted`) and `trayBatteryIcon` (`true` default, visible when connected, white vertical gauge) with compact `ContextMenuStrip` (`ShowImageMargin = $false`: `Settings`, `ManageTask`, `Hide`) and `DestroyIcon` cleanup; main loop pumps `DoEvents()` at `16 ms` strictly when `IsAnimating` or `Test-AnyTrayMenuOpen` is true (`0%` idle CPU). Autostart via `ManageTask.cmd` (Task Scheduler, non-admin interactive session). Follow instruction precedence (`AGENTS.md` Section 0) and audit rules (`AGENTS.md` Section 5). Task: [specify task].
