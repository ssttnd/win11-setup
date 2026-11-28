# Adds Russian (JCUKEN, 0419) as a second input language; Alt+Shift / Win+Space to switch.
$l = New-WinUserLanguageList en-US
$l.Add('ru-RU'); $l[1].InputMethodTips.Clear(); $l[1].InputMethodTips.Add('0419:00000419')
Set-WinUserLanguageList $l -Force -WarningAction SilentlyContinue
New-Item 'HKCU:\Keyboard Layout\Toggle' -Force | Out-Null
Set-ItemProperty 'HKCU:\Keyboard Layout\Toggle' -Name 'Hotkey' -Value '1'
Set-ItemProperty 'HKCU:\Keyboard Layout\Toggle' -Name 'Language Hotkey' -Value '1'
Set-ItemProperty 'HKCU:\Keyboard Layout\Toggle' -Name 'Layout Hotkey' -Value '3'
Get-WinUserLanguageList | ForEach-Object { "$($_.LanguageTag) $($_.InputMethodTips)" }
