# Win7ify: статус и TODO

Обновлено: 2026-11-28, вечер. Тестовый ПК: Windows 11 Pro 25H2, build 26200.7171.

## Работает (проверено на ПК)

- [x] Удаление старых Windhawk-твиков и Open-Shell (`10-Cleanup`)
- [x] Отключение виджетов, Copilot, Recall, рекламы (`20-Debloat`)
- [x] Классическое контекстное меню, Проводник открывается на «Компьютер» (`30-ExplorerBasics`)
- [x] Стиль окон Aero11 «Seven»: кнопки и рамки Win7 (`38-Theme`, SecureUxTheme). Нужно ручное исключение Defender
- [x] Стекло Windows 7 на окнах: размытие, цвет «Небо» (`39-Glass`, OpenGlass 3.0.2)
- [x] Звуки, курсоры Aero и обои Harmony из Win7 (`40`–`42`)
- [x] Калькулятор, Paint, WordPad, Записки, Ножницы, игры и гаджеты из Win7 (`50-Apps`)
- [x] Пуск с шаром, панель задач со стеклом, Проводник с меню, «Упорядочить» и панелью сведений (`60-StartAllBack`)
- [x] Классический Блокнот (после удаления Store-версии)

## Отдельные утилиты (под конкретное железо)

- [x] **Режимы питания Acer** (`optional/acer-power-mode`): замена Acer Sense для Swift X 14. Fn+F переключает Silent/Balanced/Performance, OSD в стиле Win7, режим не зависит от батареи. Ставится через `Install.bat`, не входит в `Win7ify.ps1`.

## Сделано на ПК, но ещё не в скрипте

- [ ] **Иконки Win7**: Windhawk 1.7.3 + мод `icon-resource-redirect` 1.3 (dll `icon-resource-redirect_1.3_127393.dll`). Настройки в `HKLM\SOFTWARE\Windhawk\Engine\Mods\icon-resource-redirect\Settings`: `redirectionResourcePaths[0..5].original` = `%SystemRoot%\System32\<dll>`, `.redirect` = `C:\Program Files\Win7ify\Icons\<dll>` для imageres, shell32, imagesp1, zipfldr, ddores, wmploc. Применяется `ie4uinit -show` (от пользователя) + перезапуск Проводника. Мод ставился через окно Windhawk: автоматизировать (копирование готовой dll + эти ключи). Подробности в `PC-TEST-NOTES.md`.
- [ ] **Кнопки панели без подписей**: в StartAllBack «Combine taskbar buttons → Always, hide labels» выставлено руками; найти значение в `HKCU\Software\StartIsBack` и добавить в модуль.

## Не работает / дальше

- [ ] Свечение под текстом заголовка слишком сильное: рисует сам стиль Aero11 (TEXTGLOWSIZE), настройки OpenGlass не влияют. Варианты: поправить msstyles (msstyleEditor) или другой вариант Aero11.
- [ ] В Проводнике остаётся кнопка новой вкладки «+»: в StartAllBack опции нет. Попробовать мод Windhawk `win7-command-bar` или отключение вкладок.
- [ ] Одноцветные значки справа в меню Пуск.
- [ ] Шрифт Segoe UI Variable вместо Segoe UI.
- [ ] Анимации окон и экран «Подождите» Win7 (моды `win7-window-animations-restorer`, `win7-please-wait-restorer`), рамки `w11-dwm-fix`, меню трея `aero-tray`.
- [ ] Экран входа и загрузки в стиле Win7, звук запуска.
- [ ] Закрепить SHA-256 vc_redist в `optional/60-Explorer7.ps1` (или проверять только подпись Microsoft).
- [ ] Обновить раздел архитектуры в плане (описание PR #1 обновлено).
- [ ] В конце убрать автозапуск окна прогресса `HKCU\...\Run\Win7ifyProgress`.

## Отказались (и почему)

- **explorer7** (настоящий explorer.exe Win7, `optional/60-Explorer7.ps1`): на 25H2 работает, но Пуск и область уведомлений непрозрачно-белые, окна UAC и Защитника не видны, при входе стартовать не умеет (25H2 игнорирует пользовательский Shell, а машинный Shell ломает запуск). Размытие панели удалось только внешним acrylic accent.
- **DWMBlurGlass 2.3.1**: на 25H2 уронил DWM (`DWMBlurGlassExt.dll`, 0xc0000005) и выкинул из сеанса. Заменён на OpenGlass.
- **Aero7-11**: на 25H2 не грузится, автор считает его устаревшим. Заменён на Aero11.

## Известные грабли (25H2)

- Defender удаляет сторонние .msstyles (Aero7-11, Aero11) как `Trojan:Win32/PShellDown.SB`: нужно исключение для папки темы, которое пользователь добавляет сам. Скрипт исключения не добавляет.
- Тема через SecureUxTheme начинает действовать в новой сессии.
- Не перезапускать dwm много раз подряд: сторонние DWM-расширения могут упасть и завершить сеанс.
- `Start-Process -Wait` ждёт и дочерние процессы: с программами, оставляющими фоновый процесс, зависает навсегда.
- Под explorer7 окна UWP (Безопасность Windows) и запросы UAC не видны.
- explorer7: одноразовое окно «build not supported» блокирует запуск (`FirstRunVersionCheck=1`), без `en-US\explorer.exe.mui` он молча завершается, Winlogon сам перезапускает проводник Win11 после kill (`AutoRestartShell=0` на время переключения).
