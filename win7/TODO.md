# Win7ify: статус и TODO

Обновлено: 2026-11-28. Тестовый ПК: Windows 11 Pro 25H2, build 26200.7171.

## Работает (проверено на ПК)

- [x] Удаление Windhawk и Open-Shell (`10-Cleanup`)
- [x] Отключение виджетов, Copilot, Recall, рекламы (`20-Debloat`)
- [x] Классическое контекстное меню, Проводник открывается на «Компьютер» (`30-ExplorerBasics`)
- [x] Звуки, курсоры Aero и обои Harmony из Win7 (`40`–`42`)
- [x] Калькулятор, Paint, WordPad, Записки, Ножницы, игры и гаджеты из Win7 (`50-Apps`)
- [x] Стекло Aero на рамках окон, цвет Sky (`39-Glass`, DWMBlurGlass)
- [x] Настоящая панель задач и меню Пуск из Win7 (`60-Shell`, explorer7, собран из исходников в Actions)

## Не работает / в работе

- [ ] **Стиль окон Aero** (кнопки свернуть/закрыть, рамки). SecureUxTheme загружен в winlogon, но тема не применяется:
      **Защитник Windows удаляет .msstyles как `Trojan:Win32/PShellDown.SB`** (severity 5) в момент применения (процесс rundll32.exe).
      Так удалены `aero7-11 round.msstyles` (17:56) и `Aero11\Seven\aero11_seven_shiny.msstyles` (Aero11 1.5, 18:03).
      Отсюда `SetSystemVisualStyle` → 0x80070002 (файл не найден) для Aero7-11 и 0x800700E1 (ERROR_VIRUS_INFECTED) для Aero11.
      Похоже на ложное срабатывание (хэши совпадают с релизами GitHub). **Ждём решения владельца**: исключение Defender для папки темы (вручную), отправка в Microsoft как false positive, или без темы окон.
- [ ] **Панель Win7 при входе**. 25H2 игнорирует HKCU `Winlogon\Shell` и `Policies\System\Shell`. Переделано на HKLM `Winlogon\Shell` (926a9e7), ждёт проверки при следующем входе.
- [ ] **Панель задач без матового стекла**: почти прозрачная, область уведомлений сплошным голубым блоком. Пробуем `ColorizationOptions`/`AcrylicColorization`.
- [ ] **Окна папок**: открывается Проводник Win11 (вкладки, командная панель). Нужен вид Win7 (меню «Упорядочить», панель сведений).

## Дальше

- [ ] Иконки Win7 и звук запуска (скрытый движок Windhawk, Resource Redirect)
- [ ] Рамки Win7 («Bring Back the Borders!» через скрытый движок)
- [ ] Классический Блокнот из Win7 (добавить в Extract и Apps)
- [ ] Шрифт Segoe UI вместо Segoe UI Variable
- [ ] Экран входа и загрузки в стиле Win7
- [ ] Закрепить SHA-256 для vc_redist (или проверять только подпись Microsoft)
- [ ] Обновить описание PR #1 и раздел архитектуры в плане

## Известные грабли (25H2)

- `DWMBlurGlass.exe install` не ставит молча: модуль сам создаёт задачу `DWMBlurGlass_Extend`. Конфиг перечитывается только после перезапуска dwm. Цвета хранятся в ABGR.
- explorer7 показывает одноразовое окно «build not supported», и пока оно открыто, панель не создаётся. Модуль ставит `FirstRunVersionCheck=1`.
- Без `en-US\explorer.exe.mui` explorer7 молча завершается.
- Winlogon сам перезапускает проводник Win11 после kill: на время переключения `AutoRestartShell=0`.
- Тема SecureUxTheme действует только в новой сессии.
- Defender удаляет сторонние .msstyles (Aero7-11, Aero11) при применении темы: `Trojan:Win32/PShellDown.SB`. Скрипт сам исключения не добавляет.
- `Start-Process -Wait` ждёт и дочерние процессы: с `DWMBlurGlass.exe` (оставляет `runhost`) зависает навсегда.
