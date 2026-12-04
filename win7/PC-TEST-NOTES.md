# Win7ify: заметки с тестового ПК (2026-11-28)

Windows 11 Pro 25H2, build 26200.7171, x64, UI en-US. Записано с ПК после ручных прогонов.
Статус и план ведутся в [TODO.md](TODO.md); здесь: что именно стоит на ПК и какие значения работают.

## Итоговое состояние

| Часть | Чем | Статус |
|---|---|---|
| Пуск, шар, панель задач, Проводник Win7 | StartAllBack 3.9.29 (winget `StartIsBack.StartAllBack`, пробный период) | работает |
| Стекло на рамках окон | OpenGlass 3.0.2.3749, `GlassType=1` | работает (размытие, оттенок Sky) |
| Стиль окон (кнопки, рамки) | Aero11 1.5, `Aero11_Seven_Clear.theme` + SecureUxTheme 4.0.0 | работает (нужна папка в исключениях Defender) |
| Иконки Win7 | Windhawk 1.7.3 + мод Resource Redirect 1.3 | работает в Проводнике |
| Звуки, курсоры, обои Harmony, программы Win7 | модули 40–50 | работает |

## Значения, которые стоят на ПК

`HKCU\Software\StartIsBack`:

```
AlterStyle   = C:\Program Files\StartAllBack\Styles\Windows 7.msstyles
TaskbarStyle = C:\Program Files\StartAllBack\Styles\Windows 7.msstyles
OrbBitmap    = C:\Program Files\StartAllBack\Orbs\Windows 7.orb
FrameStyle = 2            ; Проводник: командная панель Win7
TaskbarLargerIcons = 1
TaskbarCenterIcons = 0
TaskbarBlur = 1
StartMenuBlur = 1
NavBarGlass = 1           ; стеклянная адресная строка
RestyleIcons = 1
RightPaneIcons = 0        ; на значки справа в Пуске не повлияло
TaskbarTranslucentEffect = 0   ; динамическая прозрачность выключена
LegacyTaskbar = 1, SysTrayStyle = 2, BottomDetails = 1, DriveGrouping = 1
```

`HKCU\Software\Microsoft\Windows\DWM` (OpenGlass):

```
GlassType = 1             ; стекло Windows 7
RoundRectRadius = 6
ColorizationColor = ColorizationAfterglow = 0x6B74B8FC
ColorizationColorBalance = 8, ColorizationAfterglowBalance = 43, ColorizationBlurBalance = 49
GlassOverrideAccent = 1, EnableUxMitigation = 0
TextGlowMode = 0          ; на свечение заголовка не влияет, его рисует Aero11
```

`HKLM\SOFTWARE\Windhawk\Engine\Mods\icon-resource-redirect\Settings`:

```
redirectionResourcePaths[N].original = %SystemRoot%\System32\<dll>
redirectionResourcePaths[N].redirect = C:\Program Files\Win7ify\Icons\<dll>
<dll> = imageres.dll, shell32.dll, imagesp1.dll, zipfldr.dll, ddores.dll, wmploc.dll (N = 0..5)
```

Файлы иконок: копии из `payload\x64\Windows\System32` в `C:\Program Files\Win7ify\Icons`. Кэш: `ie4uinit -show` от пользователя, затем перезапуск explorer.

## Что не сработало (не повторять)

- **DWMBlurGlass 2.3.1** на 25H2: блюр не работает, а после многократного `Stop-Process dwm` падает DWM
  (`DWMBlurGlassExt.dll`, 0xc0000005, offset 0x3bfd5), и Windows завершает сеанс. Задача `DWMBlurGlass_Extend` отключена.
  После перезапуска dwm его `runhost` сам не внедряется заново.
- **explorer7** (собран в Actions): панель и Пуск запускаются, но Пуск белый целиком, область уведомлений сплошным блоком.
  `HKLM Winlogon\Shell` с путём к explorer7 ломает запуск (процесс не стартует). Акцент на `DV2ControlHost` не помогает.
  Размытие панели получилось только через `SetWindowCompositionAttribute` (ACCENT_ENABLE_ACRYLICBLURBEHIND, 0x6BFCB874) снаружи.
- **Aero7-11 / Aero11 .msstyles** Defender удаляет как `Trojan:Win32/PShellDown.SB` при применении темы.
  Помогло только исключение для `C:\Windows\Resources\Themes\Aero11`, добавленное владельцем вручную.
- Под оболочкой explorer7 не видны UWP-окна (Безопасность Windows, Параметры) и запрос UAC.
- `Start-Process -Wait` на `DWMBlurGlass.exe` зависает: ждёт дочерний `runhost`.

## Осталось

- Кнопки панели с подписями: в StartAllBack нужно «Combine taskbar buttons → Always, hide labels»
  (через `TaskbarGlomLevel` не меняется, значение надо снять после выбора в GUI).
- Кнопка новой вкладки «+» в Проводнике: в StartAllBack опции нет.
- Слишком яркое свечение под заголовком окна: идёт из Aero11.
- Значки в правой части Пуска и в трее: одноцветные Win11.
