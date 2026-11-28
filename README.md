# win11-setup — Acer Swift X 14 (SFX14-72G)

Чистая настройка Windows 11 после переустановки: драйверы без мусора, удаление приложений производителя, режимы Acer по Fn + F без AcerSense.

Железо: Intel Core Ultra 7 155H (Meteor Lake), Intel Arc + NVIDIA RTX 4060 Laptop, Killer Wi‑Fi 6E AX1675i, Realtek audio + DTS, Synaptics touchpad.

## Скрипты

Запускать в PowerShell от администратора (кроме 04), по порядку:

| Скрипт | Что делает |
|---|---|
| `scripts/01-install-drivers.ps1 -Log <файл>` | Ставит все драйверы через Windows Update (Microsoft Update), 3 прохода. Без NVIDIA App и утилит Acer. |
| `scripts/02-debloat.ps1 -Log <файл>` | Удаляет AcerSense, Acer PurifiedVoice, Intel Graphics Software, DTS Sound, Realtek Audio Console, Killer Control Center. Отключает (не удаляет) их службы и телеметрию Killer. Запрещает автоустановку приложений производителя. Драйверы и их рабочие службы (звук, DTT, NVIDIA, Wi‑Fi) не трогает. |
| `scripts/03-power-plans.ps1 -Log <файл>` | Создаёт три схемы питания: **Quiet** (турбобуст выкл, EPP 70), **Balanced+** (экономный турбобуст, EPP 40), **Performance** (агрессивный турбобуст, EPP 0). |
| `scripts/04-russian-keyboard.ps1` | Русская раскладка вторым языком, Alt+Shift / Win+Space. |

## Windows 7

`win7/Win7ify.ps1` — превращает Windows 11 в Windows 7, см. [win7/README.md](win7/README.md).

## Откат

- Приложения ставятся обратно из Microsoft Store.
- Службы: `Set-Service <имя> -StartupType Automatic`.
- Автоустановка приложений производителя: удалить `PreventDeviceMetadataFromNetwork` в `HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Device Metadata` и `HKLM\SOFTWARE\Policies\Microsoft\Windows\Device Metadata`.
- Схемы питания: `powercfg /setactive SCHEME_BALANCED`, затем `powercfg /delete <guid>`.

## Заметки

- **Режимы Acer (вентиляторы, EC).** Silent / Normal / Performance / Turbo переключаются клавишами **Fn + F** без приложения AcerSense, но только при работающих службах `ASMSvc` (Acer System Central Service) и `AcerQAAgentSvis`. Скрипт 02 их не отключает. Схемы питания Windows (Quiet / Balanced+ / Performance) ограничивают только процессор и работают вместе с режимами Acer.
- Запись режима через WMI `AcerGamingFunction.SetGamingMiscSetting` на этой модели отклоняется (статус `0x02`). Чтение работает: `GetGamingSysInfo(0x0201)` возвращает обороты вентилятора, `0x0101` — температуру CPU. `scripts/acer-wmi-probe.ps1` только читает.
- **Активация.** Ключ в прошивке от Windows 11 Home (`Core OEM:DM`). Чтобы он активировался автоматически, при установке нужно выбрать Home.
