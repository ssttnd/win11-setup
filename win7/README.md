# Win7ify — Windows 11 → Windows 7

Превращает Windows 11 в максимально похожую на настоящую Windows 7. Подробный план: см. документ проекта.

Запуск в PowerShell от администратора:

```powershell
Set-ExecutionPolicy -Scope Process Bypass
.\win7\Win7ify.ps1 -Log C:\win7ify.log
```

| Параметр | Что делает |
|---|---|
| `-Only A,B` / `-Skip A` | Запустить только / пропустить модули |
| `-Undo` | Откатить изменения реестра модулей (в обратном порядке) |
| `-Win7Iso <путь>[,<путь>]` | ISO Windows 7 SP1. x86 подходит для звуков, курсоров, обоев и программ; для оболочки нужен x64 |
| `-Log <файл>` | Лог выполнения |

## Модули

| Модуль | Что делает | Откат |
|---|---|---|
| `Preflight` | Проверка прав, сборки, места; точка восстановления «Before Win7ify»; экспорт HKCU | Точка восстановления |
| `Cleanup` | Удаляет Windhawk со всеми модами и Open-Shell, предупреждает о StartAllBack/ExplorerPatcher | Переустановить вручную |
| `Debloat` | Выключает виджеты, Copilot, Recall, Click to Do, Bing в поиске, Snap-меню, советы; удаляет приложения без аналогов в 7 | `-Undo`, приложения из Store |
| `ExplorerBasics` | Классическое контекстное меню, Explorer открывает «Компьютер», Библиотеки, классический Alt+Tab, Windows Photo Viewer | `-Undo` |
| `Extract` | Монтирует ISO Windows 7 (только чтение), проверяет подпись Microsoft, копирует нужные файлы и звуковую схему Win7 в `%ProgramData%\Win7ify\payload\<x86/x64>` | `-Undo` удаляет payload |
| `Sounds` | Звуки Windows 7 в `Windows\Media\Windows 7`, схема «Windows 7» по оригинальной разметке Win7, звук входа | `-Undo` |
| `Cursors` | Курсоры Windows Aero из Win7 | `-Undo` |
| `Wallpaper` | Обои Windows 7 («Гармония» по умолчанию), значки Компьютер / папка пользователя / Корзина на рабочем столе | `-Undo` |
| `Theme` | SecureUxTheme + стиль окон Aero11 «Seven» (кнопки и рамки Win7). **Сначала вручную** добавь исключение Защитника для `C:\Windows\Resources\Themes\Aero11` (Defender ложно удаляет .msstyles), иначе модуль остановится с подсказкой | `-Undo` |
| `Glass` | Стекло Windows 7 на окнах через OpenGlass (поддерживает 25H2), цвет «Небо» | `-Undo` |
| `StartAllBack` | Пуск, шар, панель задач со стеклом и Проводник в стиле Win7 (StartAllBack, 30 дней пробно, потом платно) | `-Undo` (сама программа удаляется вручную) |
| `Apps` | Калькулятор, Paint, WordPad, Записки, Ножницы, игры и гаджеты Windows 7 в «Пуск»; Windows Media Player; удаляет Store-версии, которые их перехватывают | `-Undo`, Store-приложения из Store |

Все изменения реестра записываются в `%ProgramData%\Win7ify\journal.json` вместе с прежним значением, поэтому повторный запуск безопасен, а `-Undo` возвращает исходное состояние.

## Дальше

Статус, нерешённое и грабли 25H2: [TODO.md](TODO.md). Модуль с настоящим explorer.exe из Win7 (explorer7) лежит в `optional/`: на 25H2 у него белый Пуск и область уведомлений.

Файлы Windows 7 берутся из твоего ISO во время запуска, в репозитории их нет. Скрипт не трогает Защитник и сам исключения не добавляет.

### Рамки сторонних приложений

См. [системная рамка ChatGPT и Telegram](optional/chatgpt-system-frame/README.md).
