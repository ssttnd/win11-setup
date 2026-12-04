# Установка AcerPowerMode: режимы питания по Fn+F + OSD, без привязки к батарее/сети
$host.UI.RawUI.WindowTitle = 'Установка: режимы питания Acer'
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) { Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""; exit }
function Step($t) { Write-Host "`n>>> $t" -ForegroundColor Cyan }
$src = Join-Path $PSScriptRoot 'bin\AcerPowerMode.exe'
if (-not (Test-Path $src)) { & (Join-Path $PSScriptRoot 'build.ps1'); if ($LASTEXITCODE) { Write-Host 'Build failed'; [void][Console]::ReadLine(); exit 1 } }
$dstDir = 'C:\Program Files\AcerPowerMode'; $dst = "$dstDir\AcerPowerMode.exe"
$log = Join-Path $PSScriptRoot 'acer-power-install.txt'
"=== install $(Get-Date -Format s)" | Set-Content $log -Encoding UTF8
Start-Transcript -Path (Join-Path $PSScriptRoot 'acer-power-install-full.txt') -Force | Out-Null

Step '1/4 Копирую программу в Program Files'
Get-Process AcerPowerMode -ErrorAction SilentlyContinue | Stop-Process -Force
Start-Sleep 1
New-Item -ItemType Directory -Force $dstDir | Out-Null
$copied = $false
for ($k = 1; $k -le 3 -and -not $copied; $k++) {
    try { [IO.File]::Copy($src, $dst, $true); $copied = $true } catch { Write-Host "Ошибка копирования: $($_.Exception.Message)" -ForegroundColor Red; "copy error: $($_.Exception.Message)" | Add-Content $log; Start-Sleep 2 }
}
Write-Host "$dst  exists=$(Test-Path $dst)"; "copied=$(Test-Path $dst)" | Add-Content $log

Step 'Драйвер PawnIO и модуль контроллера (для бесшумного Silent)'
$pawnSetupUrl = 'https://github.com/namazso/PawnIO.Setup/releases/download/2.2.0/PawnIO_setup.exe'
$pawnSetupSha = '1F519A22E47187F70A1379A48CA604981C4FCF694F4E65B734AAA74A9FBA3032'
$modUrl = 'https://github.com/namazso/PawnIO.Modules/releases/download/0.2.12/release_0_2_12.zip'
$modSha = '09698897CE19B92F1043A2E322CFCF0B1FE823E0B576971B178A65244FB0AF9D'
$tmp = Join-Path $env:TEMP 'acer-power-mode'; New-Item -ItemType Directory -Force $tmp | Out-Null
function Get-Verified($url, $sha, $file) {
    if (-not (Test-Path $file) -or (Get-FileHash $file -Algorithm SHA256).Hash -ne $sha) { Invoke-WebRequest $url -OutFile $file -UseBasicParsing }
    if ((Get-FileHash $file -Algorithm SHA256).Hash -ne $sha) { throw "SHA256 mismatch: $file" }
}
try {
    if (-not (Test-Path 'C:\Program Files\PawnIO\PawnIOLib.dll')) {
        Get-Verified $pawnSetupUrl $pawnSetupSha "$tmp\PawnIO_setup.exe"
        Write-Host 'Открываю установщик PawnIO, нажмите Install'
        Start-Process "$tmp\PawnIO_setup.exe" -Wait
    }
    Get-Verified $modUrl $modSha "$tmp\modules.zip"
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [IO.Compression.ZipFile]::OpenRead("$tmp\modules.zip")
    try { [IO.Compression.ZipFileExtensions]::ExtractToFile(($zip.Entries | Where-Object Name -eq 'LpcACPIEC.bin'), "$dstDir\LpcACPIEC.bin", $true) } finally { $zip.Dispose() }
    Write-Host 'PawnIO и LpcACPIEC.bin на месте'; 'pawnio ok' | Add-Content $log
} catch {
    Write-Host "PawnIO не установлен ($($_.Exception.Message)): режимы работают, но Silent без остановки вентиляторов" -ForegroundColor Yellow
    "pawnio error: $($_.Exception.Message)" | Add-Content $log
}

Step '2/4 Самопроверка: ставлю каждый режим и читаю обратно (вентиляторы могут менять звук)'
$t = "$env:TEMP\acer-test.txt"; Remove-Item $t -ErrorAction SilentlyContinue
$p = Start-Process $dst -ArgumentList '--test', "`"$t`"" -PassThru -Wait
$res = if (Test-Path $t) { Get-Content $t } else { 'no output' }
$res | ForEach-Object { Write-Host "   $_" }; $res | Add-Content $log -Encoding UTF8
"exit=$($p.ExitCode)" | Add-Content $log
if ($p.ExitCode -ne 0) { Write-Host "`nВнимание: режимы читаются не так, как ожидалось. Всё равно ставлю, подробности в логе." -ForegroundColor Yellow }

Step '3/4 Добавляю автозапуск при входе (с правами администратора, без окна UAC)'
$user = "$env:USERDOMAIN\$env:USERNAME"
$action = New-ScheduledTaskAction -Execute $dst
$trigger = New-ScheduledTaskTrigger -AtLogOn -User $user
$principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Highest
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew
Register-ScheduledTask -TaskName 'AcerPowerMode' -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force | Out-Null
Get-ScheduledTask AcerPowerMode | Format-Table TaskName, State -AutoSize

Step 'Доп.: отключаю затемнение экрана Intel на батарее (DPST), подействует после перезагрузки'
Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}' -ErrorAction SilentlyContinue | ForEach-Object {
    $p = Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue
    if ($p.DriverDesc -match 'Intel' -and $p.PSObject.Properties['FeatureTestControl']) {
        $new = [int]$p.FeatureTestControl -bor 0x10
        Set-ItemProperty $_.PSPath -Name FeatureTestControl -Value $new -Type DWord
        Write-Host ("{0}: FeatureTestControl 0x{1:X} -> 0x{2:X}" -f $p.DriverDesc, [int]$p.FeatureTestControl, $new)
        "dpst off: 0x{0:X} -> 0x{1:X}" -f [int]$p.FeatureTestControl, $new | Add-Content $log
    }
}

Step '4/4 Запускаю'
Start-ScheduledTask AcerPowerMode
Start-Sleep 2
$run = Get-Process AcerPowerMode -ErrorAction SilentlyContinue
"running=$([bool]$run)" | Add-Content $log
if ($run) { Write-Host "`nГОТОВО. Нажимайте Fn+F: вверху экрана появится режим. Значок в трее: левый клик = следующий режим, правый = меню." -ForegroundColor Green }
else { Write-Host "`nПрограмма не запустилась, лог: $log" -ForegroundColor Red }
Stop-Transcript | Out-Null
Write-Host 'Нажмите Enter, чтобы закрыть окно.'
[void][Console]::ReadLine()
