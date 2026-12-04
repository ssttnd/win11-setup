# Windows 7 sound scheme from the genuine Win7 .wav files, using Win7's own event mapping when available.
$script:Win7SoundFallback = @(
    # App, Event, File  (used only if the image's default hive had no scheme)
    @('.Default','.Default','Windows Ding.wav'),
    @('.Default','SystemAsterisk','Windows Background.wav'),
    @('.Default','SystemExclamation','Windows Exclamation.wav'),
    @('.Default','SystemHand','Windows Critical Stop.wav'),
    @('.Default','SystemNotification','Windows Balloon.wav'),
    @('.Default','DeviceConnect','Windows Hardware Insert.wav'),
    @('.Default','DeviceDisconnect','Windows Hardware Remove.wav'),
    @('.Default','DeviceFail','Windows Hardware Fail.wav'),
    @('.Default','LowBatteryAlarm','Windows Battery Low.wav'),
    @('.Default','CriticalBatteryAlarm','Windows Battery Critical.wav'),
    @('.Default','WindowsLogon','Windows Logon Sound.wav'),
    @('.Default','WindowsLogoff','Windows Logoff Sound.wav'),
    @('.Default','SystemExit','Windows Shutdown.wav'),
    @('.Default','WindowsUAC','Windows User Account Control.wav'),
    @('.Default','PrintComplete','Windows Print complete.wav'),
    @('.Default','Notification.Default','Windows Notify.wav'),
    @('Explorer','EmptyRecycleBin','Windows Recycle.wav'),
    @('Explorer','Navigating','Windows Navigation Start.wav'),
    @('Explorer','BlockedPopup','Windows Pop-up Blocked.wav')
)

@{
    Name  = 'Sounds'
    Apply = {
        Assert-Payload
        $m = 'Sounds'
        $src = Get-Payload 'Windows\Media'
        if (-not $src) { throw 'Win7 Media folder missing from payload.' }
        $dst = Join-Path $env:WINDIR 'Media\Windows 7'
        if (-not (Test-Path $dst)) { Add-CreatedPath $m $dst }
        & robocopy.exe $src $dst *.wav /R:1 /W:1 /NFL /NDL /NJH /NJS /NP | Out-Null

        $json = Get-Payload 'sound-scheme.json'
        $map = if ($json) { Get-Content $json -Raw | ConvertFrom-Json }
               else { $script:Win7SoundFallback | ForEach-Object { [pscustomobject]@{ App = $_[0]; Event = $_[1]; File = $_[2] } } }

        $schemes = 'HKCU:\AppEvents\Schemes'
        Set-Reg $m "$schemes\Names\Win7" '' 'Windows 7' 'String'
        $n = 0
        foreach ($e in $map) {
            $wav = Join-Path $dst $e.File
            if (-not (Test-Path $wav)) { continue }
            $key = "$schemes\Apps\$($e.App)\$($e.Event)"
            Set-Reg $m "$key\Win7"     '' $wav 'String'
            Set-Reg $m "$key\.Current" '' $wav 'String'
            $n++
        }
        Set-Reg $m $schemes '' 'Win7' 'String'
        # Play the Win7 logon sound (Windows 11 hides it by default)
        Set-Reg $m 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Authentication\LogonUI\BootAnimation' 'DisableStartupSound' 0
        Set-Reg $m 'HKCU:\AppEvents\EventLabels\WindowsLogon' 'ExcludeFromCPL' 0
        Set-Reg $m 'HKCU:\AppEvents\EventLabels\WindowsLogoff' 'ExcludeFromCPL' 0
        Set-Reg $m 'HKCU:\AppEvents\EventLabels\SystemExit' 'ExcludeFromCPL' 0
        Write-Ok "Windows 7 sound scheme set ($n events)"
    }
    Undo = { Undo-Module 'Sounds'; Write-Ok 'sound scheme restored' }
}
