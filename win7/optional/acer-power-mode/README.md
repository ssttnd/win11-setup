# AcerPowerMode

Lightweight replacement for the power-mode part of Acer Sense, written for the **Acer Swift X 14 (SFX14-72G)**. Tested on Windows 10 LTSC 2021 with a Windows 7–style shell.

## What it does

- **Fn+F** cycles **Silent → Balanced → Performance**. A small Windows 7–style OSD appears at the top of the screen.
- The mode **does not depend on AC/battery**: you always pick it yourself. When the power source changes, the chosen mode is re-applied.
- Tray icon: left click switches to the next mode, right click opens a menu (modes and Exit).
- Fn+F is swallowed so it no longer reaches Explorer, where it caused repeated desktop refreshes.
- Runs at logon through a scheduled task with highest privileges, so there is no UAC prompt.

## How modes are applied

1. **Acer firmware**: WMI `root\wmi:APGeAction.SetFunction(0x07 | mode << 16)` with modes 2 = Silent, 0 = Balanced, 3 = Performance (layout from [acer-wmi-ext](https://github.com/Lumpiasty/acer-wmi-ext)). On this model the firmware accepts it, but `GetFunction(0x07)` does not report the mode back.
2. **Windows CPU limits**, the same on AC and battery:

| Mode | Turbo Boost | Max CPU | EPP | Power overlay |
|---|---|---|---|---|
| Silent | off | 30% | 100 | Best power efficiency |
| Balanced | on | 100% | 33 | Recommended |
| Performance | on | 100% | 0 | Best performance |

## Fn+F details

On this laptop Fn+F sends `VK_BROWSER_REFRESH` (0xA8) with scan code `E0 67`, in a burst of about 4 presses. It does not raise any WMI event. A low-level keyboard hook on its own thread catches it and debounces it to one press per 350 ms.

## Install

Run `Install.bat`; it asks for admin rights. The script:
1. builds `bin\AcerPowerMode.exe` with the .NET Framework 4 `csc.exe` if it is missing (`build.ps1`),
2. copies it to `C:\Program Files\AcerPowerMode`,
3. runs a self-test (`--test`) that sets each mode, reads it back and dumps the readable Acer WMI values,
4. turns off Intel DPST (screen dimming on battery) through `FeatureTestControl |= 0x10`; this takes effect after a reboot,
5. registers the `AcerPowerMode` logon task and starts it.

State and log: `C:\ProgramData\AcerPowerMode\` (`mode.txt`, `log.txt`).

## Other flags

- `AcerPowerMode.exe --osd <0|2|3>` shows the OSD for that mode (preview only).
- `AcerPowerMode.exe --test <file>` runs the self-test and writes the result to the file (needs admin).

## Uninstall

```powershell
Unregister-ScheduledTask AcerPowerMode -Confirm:$false
Stop-Process -Name AcerPowerMode -Force
Remove-Item 'C:\Program Files\AcerPowerMode','C:\ProgramData\AcerPowerMode' -Recurse -Force
```
