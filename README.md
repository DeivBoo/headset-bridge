# HeadsetBridge

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)
[![Platform: Windows 10/11](https://img.shields.io/badge/Platform-Windows%2010%2F11-blue.svg)]()
[![Powered by: PowerShell + C#](https://img.shields.io/badge/Code-PowerShell%20%2B%20C%23-5391FE.svg)]()
[![Zero Idle CPU](https://img.shields.io/badge/Idle%20CPU-0.0%25-brightgreen.svg)]()

[English](#english) | [Русский](#русский)

---

## English

**HeadsetBridge** is a lightweight, zero-idle-CPU background companion utility for Windows 10/11 that acts as a seamless bridge between your wireless headset (**HyperX Cloud III S Wireless**) and Windows Core Audio — automating playback routing, microphone switching, two-way hardware Mute synchronization, system tray indicators, and battery monitoring without needing heavy vendor bloatware.

![HeadsetBridge Overview](media/headset_bridge_image_1.png)

### Demo 

https://github.com/user-attachments/assets/cc8c27ef-3996-469f-8af3-4f73887f4490

### Features

* **Automatic Playback Switching:** Instantly switches Windows default audio output to the headset when powered on and reverts to your speakers when powered off (`~1.3s` after pressing the power button).
* **Smart Microphone Routing:** Automatically sets the headset mic as default on connect and restores your desktop PC microphone on disconnect.
* **Quick Mic Toggle via Headset Button:** Double-pressing the physical **Mute** button on the headset (twice within 2 seconds) toggles the active Windows microphone between the headset mic and your PC mic.
* **Two-Way Mute Synchronization (Headset ↔ Windows):**
  * Pressing the physical **Mute** button on the headset mutes/unmutes the active Windows microphone and automatically unmutes when switching mics or powering off.
  * Clicking **Mute** in the Windows UI (Sound Settings, Mixer, or Device Properties) propagates the mute state to the headset endpoint so the headset mirrors Windows without false triggers.
* **Animated Click-Through Overlay Indicator:** A smooth 32-bit per-pixel alpha dot on top of all windows showing real-time Windows microphone status (**green** = active, **red** = muted) with a 60 FPS triple-layer pulse animation on state change. Supports `"always"`, `"connected"` (default), and `"never"` visibility modes.
* **Dynamic System Tray Icons & Context Menu:**
  * **Microphone Tray Icon (`trayMicIcon`):** Green/red circle showing the active microphone name and state on hover (e.g., `HyperX Cloud III S Wireless: Active`).
  * **Headset Battery Tray Icon (`trayBatteryIcon`):** White vertical battery gauge visible while the headset is connected, displaying exact charge percentage on hover.
  * **Right-Click Menu:** Clean, responsive 60 FPS context menu for quick access to **Settings** (`SetupConfig.cmd`), **ManageTask** (`ManageTask.cmd`), and **Hide** (disables the clicked icon in `config.json`).
* **Independent Low Battery Alerts:** Periodically checks headset battery level via HID and displays a Windows tray notification when charge drops below the configured threshold (default: `15%`), working independently from general event notifications.
* **Hot-Reload Configuration (`config.json`) & Interactive Wizard (`SetupConfig.cmd`):** Settings are automatically generated on first run, configurable via an interactive bilingual (EN/RU) CLI menu, and reloaded on the fly without restarting the background task.
* **Connection Debounce Protection:** Distinguishes intentional power-off (`~1.3s`) from transient USB dongle resets or RF interference (`~5.5s`), preventing accidental speaker playback at night.

### Prerequisites & Installation

> **Download Tip:** The latest up-to-date code with recent fixes is always available directly in this repository (**Code → Download ZIP**). If you prefer a packaged major release archive, download it from the [Releases](https://github.com/DeivBoo/headset-bridge/releases) page.

1. Download **SoundVolumeView** (`SoundVolumeView.exe`) from the official [NirSoft SoundVolumeView](https://www.nirsoft.net/utils/sound_volume_view.html) page and place it in the same folder as `HeadsetBridge.ps1` and `HeadsetBridge.cs`.
2. Run **`SetupConfig.cmd`** to configure audio devices and preferences in an interactive menu (English by default, press `L` to switch to Russian; saves automatically to `config.json`).
3. Run **`ManageTask.cmd`** and press `Enter` to register and start the background task in Windows Task Scheduler (no administrator privileges required).

> **Note:** Avoid running HyperX NGENUITY simultaneously in the background, as concurrent HID polling on the same dongle interface may cause conflicts.

### Management: Stop, Restart, Move & Uninstall

All lifecycle operations are handled through **`ManageTask.cmd`** (or via right-click -> **ManageTask** on any tray icon):

* **Stop / Disable Autostart:** Run **`ManageTask.cmd`** and press `Enter` while status shows `[ TASK INSTALLED ]`. This terminates the background script and removes the task from Windows Task Scheduler.
* **Restart (e.g., after updating `.ps1` or `.cs`):** Run **`ManageTask.cmd`**, press `Enter` to stop and remove the task, then press `Enter` again to recreate and start it. *(Changes to `config.json` apply automatically without restarting.)*
* **Move or Rename Folder:**
  1. Run **`ManageTask.cmd`** and press `Enter` to remove the old scheduled task.
  2. Move or rename the folder (keep all project files, `HeadsetBridge.cs`, and `SoundVolumeView.exe` together).
  3. Run **`ManageTask.cmd`** from the new location and press `Enter` to register the updated path.
* **Uninstall:** Stop and remove the task via **`ManageTask.cmd`**, then simply delete the project folder (no registry keys or external system files are left behind).

### Configuration (`config.json`)

| Key                              | Type     | Default       | Description                                                                                                                            |
|:-------------------------------- |:-------- |:------------- |:-------------------------------------------------------------------------------------------------------------------------------------- |
| `connectOutputSwitch`            | `bool`   | `true`        | Switch playback to headset on power-on                                                                                                 |
| `disconnectOutputSwitch`         | `bool`   | `true`        | Switch playback to speakers on power-off                                                                                               |
| `connectMicSwitch`               | `bool`   | `true`        | Switch capture to headset mic on power-on                                                                                              |
| `disconnectMicSwitch`            | `bool`   | `true`        | Switch capture to PC mic on power-off                                                                                                  |
| `switchMicButton`                | `bool`   | `true`        | Toggle active mic on double-press of Mute button                                                                                       |
| `syncHardwareMute`               | `bool`   | `true`        | Two-way Mute sync between headset and Windows                                                                                          |
| `showNotifications`              | `bool`   | `true`        | Show Windows balloon notifications for general events                                                                                  |
| `showMicIndicator`               | `string` | `"connected"` | Overlay dot mode: `"always"`, `"connected"` (only when headset is on), or `"never"`                                                    |
| `indicatorRipple`                | `bool`   | `true`        | Play 60 FPS pulse animation on mute state change                                                                                       |
| `indicatorAnchor`                | `string` | `"TopLeft"`   | Screen anchor (`TopLeft`, `TopCenter`, `TopRight`, `LeftCenter`, `Center`, `RightCenter`, `BottomLeft`, `BottomCenter`, `BottomRight`) |
| `indicatorOffsetX` / `Y`         | `int`    | `12`          | Horizontal and vertical offset in pixels                                                                                               |
| `indicatorSize`                  | `int`    | `18`          | Indicator dot diameter in pixels                                                                                                       |
| `indicatorOpacity`               | `float`  | `0.6`         | Overlay opacity (`0.1` to `1.0`)                                                                                                       |
| `trayMicIcon`                    | `string` | `"connected"` | Tray mic circle mode: `"always"`, `"connected"` (only when headset is on), or `"never"`                                                |
| `trayBatteryIcon`                | `bool`   | `true`        | Show white vertical battery gauge icon in tray while headset is connected                                                              |
| `lowBatteryWarning`              | `bool`   | `true`        | Enable independent low battery notifications                                                                                           |
| `lowBatteryThreshold`            | `int`    | `15`          | Battery alert threshold (`%`)                                                                                                          |
| `batteryCheckIntervalSec`        | `int`    | `300`         | Battery polling interval in seconds (min `30`)                                                                                         |
| `headsetOutId` / `speakersOutId` | `string` | —             | NirSoft Friendly IDs for playback devices                                                                                              |
| `headsetMicId` / `defaultMicId`  | `string` | —             | NirSoft Friendly IDs for capture devices                                                                                               |

---

## Русский

**HeadsetBridge** — лёгкая фоновая надстройка для Windows 10/11 с нулевой нагрузкой на процессор в покое (`0.0% CPU`), которая связывает беспроводную гарнитуру (**HyperX Cloud III S Wireless**) с аудиосистемой Windows, автоматизируя переключение вывода звука, маршрутизацию микрофонов, двустороннюю синхронизацию Mute, индикаторы в трее и контроль заряда батареи без громоздкого фирменного ПО.

![Обзор HeadsetBridge](media/headset_bridge_image_1.png)

### Демонстрация 

https://github.com/user-attachments/assets/cc8c27ef-3996-469f-8af3-4f73887f4490

### Возможности

* **Автопереключение вывода звука:** мгновенно переводит воспроизведение на наушники при их включении и возвращает на внешние колонки при выключении (`~1.3 с` после нажатия кнопки питания).
* **Умное управление микрофонами:** автоматически назначает микрофон гарнитуры при её включении и возвращает настольный микрофон ПК при выключении.
* **Быстрое переключение микрофона кнопкой на гарнитуре:** двойное нажатие физической кнопки **Mute** на наушниках (дважды в течение 2 секунд) переключает активный микрофон Windows между гарнитурой и микрофоном ПК.
* **Двусторонняя синхронизация Mute (гарнитура ↔ Windows):**
  * Нажатие кнопки **Mute** на наушниках включает/выключает звук (`Mute` / `Unmute`) у активного микрофона Windows и автоматически снимает Mute при смене микрофона или выключении наушников.
  * Нажатие кнопки **Mute** в интерфейсе Windows (параметры звука, микшер или свойства устройства) дублируется на конечную точку наушников, чтобы гарнитура зеркалировала статус Windows без ложных срабатываний.
* **Анимированный оверлей-индикатор микрофона:** гладкая точка с 32-битным альфа-каналом поверх всех окон, отображающая фактический статус микрофона в Windows (**зелёный** — включён, **красный** — заглушён) с плавным 60 FPS импульсом при переключении, пропускающая клики мыши сквозь себя. Поддерживает режимы `"always"`, `"connected"` (по умолчанию) и `"never"`.
* **Динамические иконки в системном трее и контекстное меню:**
  * **Иконка микрофона (`trayMicIcon`):** зелёный/красный круг в трее; при наведении показывает название активного микрофона и его состояние (например, `HyperX Cloud III S Wireless: Active`).
  * **Иконка заряда батареи (`trayBatteryIcon`):** белая вертикальная шкала заряда, отображаемая в трее при подключённых наушниках, с точным процентом заряда при наведении мыши.
  * **Меню по ПКМ:** компактное и плавное (60 FPS) меню для быстрого запуска **Settings** (`SetupConfig.cmd`), **ManageTask** (`ManageTask.cmd`) и **Hide** (скрывает выбранную иконку и сохраняет настройку в `config.json`).
* **Независимые уведомления о низком заряде батареи:** периодически проверяет заряд гарнитуры по HID и выводит предупреждение при падении ниже заданного порога (по умолчанию `15%`), работая независимо от общих уведомлений о событиях.
* **Горячее применение настроек (`config.json`) и интерактивный мастер (`SetupConfig.cmd`):** конфиг создаётся автоматически при первом запуске, настраивается через двуязычное (EN/RU) консольное меню и перечитывается на лету при сохранении без перезапуска фоновой задачи.
* **Защита от отвалов связи:** скрипт различает штатное выключение гарнитуры кнопкой (`~1.3 с`) и кратковременные сбои/перезагрузку USB-донгла (`~5.5 с`), предотвращая случайное переключение звука на колонки ночью.

### Установка и запуск

> **Где скачать:** самая свежая версия с последними исправлениями всегда находится прямо в этом репозитории (**Code → Download ZIP**). Если вам нужен архив последнего крупного стабильного релиза, его можно скачать в разделе [Releases](https://github.com/DeivBoo/headset-bridge/releases).

1. Скачайте утилиту **SoundVolumeView** (`SoundVolumeView.exe`) с официального сайта [NirSoft SoundVolumeView](https://www.nirsoft.net/utils/sound_volume_view.html) и поместите её в одну папку с `HeadsetBridge.ps1` и `HeadsetBridge.cs`.
2. Запустите **`SetupConfig.cmd`**, чтобы настроить аудиоустройства и любые параметры через интерактивное меню (по умолчанию на английском, клавиша `L` переключает на русский; сохраняется в `config.json` автоматически).
3. Запустите **`ManageTask.cmd`** и нажмите `Enter`, чтобы создать и запустить фоновую задачу в Планировщике заданий Windows (права администратора не требуются).

> **Примечание:** не рекомендуется держать фоном запущенным HyperX NGENUITY, так как одновременный опрос одного HID-интерфейса донгла двумя программами может приводить к конфликтам.

### Управление: остановка, перезапуск, перенос и удаление

Все операции управления выполняются через **`ManageTask.cmd`** (либо через ПКМ -> **ManageTask** по любой иконке в трее):

* **Остановка и отключение автозапуска:** запустите **`ManageTask.cmd`** и нажмите `Enter` при статусе `[ TASK INSTALLED ]`. Скрипт завершит фоновый процесс и удалит задачу из Планировщика заданий Windows.
* **Перезапуск (например, после обновления `.ps1` или `.cs`):** запустите **`ManageTask.cmd`**, нажмите `Enter` для остановки и удаления задачи, затем нажмите `Enter` повторно для её создания и запуска. *(Изменения в `config.json` применяются на лету без перезапуска.)*
* **Перенос или переименование папки:**
  1. Запустите **`ManageTask.cmd`** и нажмите `Enter`, чтобы удалить задачу со старым путём.
  2. Перенесите или переименуйте папку (все файлы проекта, `HeadsetBridge.cs` и `SoundVolumeView.exe` должны оставаться в одной папке).
  3. Запустите **`ManageTask.cmd`** из новой папки и нажмите `Enter`, чтобы зарегистрировать актуальный путь.
* **Полное удаление:** остановите и удалите задачу через **`ManageTask.cmd`**, после чего просто удалите папку с программой (утилита не оставляет записей в реестре или системных папках).

---

### Roadmap / Known Issues

* **EN:** Nothing for now. You can add your issue or enhancement [here](https://github.com/DeivBoo/headset-bridge/issues).
* **RU:** На данный момент известных проблем нет. Сообщить об ошибке или предложить идею можно [здесь](https://github.com/DeivBoo/headset-bridge/issues).

### Author / Автор

* **Created by:** [DeivBoo](https://linktr.ee/deivboo) / **Автор:** [DeivBoo](https://linktr.ee/deivboo)

### Disclaimer & Credits / Отказ от ответственности

* **AI-Generated Code:** This project's codebase and documentation were generated with the assistance of **Google Gemini**. / Код и документация данного проекта сгенерированы с помощью нейросети **Google Gemini**.
* **Warranty Disclaimer:** This software is provided **"AS IS"**, without warranty of any kind, express or implied. The authors and contributors shall not be held liable for any claim, damages, hardware behavior, or other liability arising from the use of this software. / Программное обеспечение предоставляется **«КАК ЕСТЬ» (AS IS)**, без каких-либо явных или подразумеваемых гарантий. Авторы не несут ответственности за возможные сбои, ущерб или некорректную работу оборудования при использовании данного скрипта.

### License / Лицензия

Distributed under the **MIT License**. See [`LICENSE`](LICENSE) for more information. / Распространяется под лицензией **MIT**. Подробности см. в файле [`LICENSE`](LICENSE).
