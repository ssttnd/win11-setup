# Windows 7 Aero visual style on Windows 11: SecureUxTheme (lets Windows load third-party .msstyles
# without patching uxtheme.dll) + the Aero7-11 msstyles port. Runs before Sounds/Cursors/Wallpaper,
# which then re-apply the genuine Win7 sounds, cursors and wallpaper over whatever the .theme sets.
$script:SecureUxThemeUrl  = 'https://github.com/namazso/SecureUxTheme/releases/download/v4.0.0/SecureUxTheme_x64.msi'
$script:SecureUxThemeHash = 'af6ab67e0a283a0138b827b6731d5bb1f4ffc59e6d905f1c41567eb3305a9537'
$script:Aero711Url        = 'https://github.com/LittleFox2024/Aero7-11/releases/download/v3.2.0/Aero7-11.zip'
$script:Aero711Hash       = '110158beffd7b432f9a1b910f51e4fc61b397e6613139f1bad75c857d9cb3461'

@{
    Name  = 'Theme'
    Apply = {
        $m = 'Theme'
        $build = [int](Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').CurrentBuildNumber
        if ($build -gt 26100) { Write-Warn2 "SecureUxTheme is tested up to 24H2; this is build $build. If sign-in loops, boot to Safe Mode and run Win7ify.ps1 -Undo -Only Theme." }

        # 1. SecureUxTheme
        if (-not (Get-InstalledProgram 'SecureUxTheme*')) {
            $msi = Get-Download $script:SecureUxThemeUrl $script:SecureUxThemeHash
            $p = Start-Process msiexec.exe -ArgumentList "/i `"$msi`" /qn /norestart" -Wait -PassThru
            if ($p.ExitCode -notin 0, 3010) { throw "SecureUxTheme install failed, msiexec exit $($p.ExitCode)" }
            Write-Ok 'SecureUxTheme installed'
        } else { Write-Ok 'SecureUxTheme already installed' }

        # 2. Aero7-11 visual style -> C:\Windows\Resources\Themes
        $zip  = Get-Download $script:Aero711Url $script:Aero711Hash
        $tmp  = Join-Path $script:StateDir 'aero7-11'
        if (-not (Test-Path $tmp)) { Expand-Archive $zip $tmp -Force }
        $themeSrc = Get-ChildItem $tmp -Recurse -Directory | Where-Object Name -like '1 - Theme*' | Select-Object -First 1
        if (-not $themeSrc) { throw "'1 - Theme' folder not found in Aero7-11.zip" }
        $themesDir = Join-Path $env:WINDIR 'Resources\Themes'
        foreach ($item in Get-ChildItem $themeSrc.FullName) {
            $dst = Join-Path $themesDir $item.Name
            if (-not (Test-Path $dst)) { Add-CreatedPath $m $dst }
            Copy-Item $item.FullName $themesDir -Recurse -Force
        }
        Write-Ok 'Aero7-11 visual style copied'

        # 3. Apply: Win7 windows have rounded top corners, so prefer the "round" variant.
        $themes = Get-ChildItem $themeSrc.FullName -Filter *.theme -Recurse
        $pick = $themes | Where-Object Name -match 'round' | Where-Object Name -notmatch 'vista|small' | Select-Object -First 1
        if (-not $pick) { $pick = $themes | Select-Object -First 1 }
        $installed = Join-Path $themesDir $pick.Name
        if (-not (Test-Path $installed)) { $installed = $pick.FullName }
        $prev = (Get-Item 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes' -ErrorAction SilentlyContinue | ForEach-Object { $_.GetValue('CurrentTheme') })
        Set-Reg $m 'HKCU:\Software\Win7ify' 'PreviousTheme' ([string]$prev) 'String'
        Start-Process $installed          # Windows applies a .theme when it is opened
        Start-Sleep -Seconds 8
        Get-Process SystemSettings -ErrorAction SilentlyContinue | Stop-Process -Force
        # SecureUxTheme's hook only takes effect in a new session, so apply the style once more at next sign-in.
        Set-Reg $m 'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce' 'Win7ifyTheme' "`"$installed`"" 'String'
        Write-Ok "applied $($pick.Name); SIGN OUT and back in, the style loads then"

        # 4. Win7 behaviour of the frame: light app mode (the style has no dark mode), Win7 "Sky" glass colour.
        $pers = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
        Set-Reg $m $pers 'AppsUseLightTheme' 1
        Set-Reg $m $pers 'SystemUsesLightTheme' 1
        Set-Reg $m $pers 'EnableTransparency' 1
        Set-Reg $m $pers 'ColorPrevalence' 1
        Set-Reg $m 'HKCU:\Software\Microsoft\Windows\DWM' 'ColorPrevalence' 1
        Set-Reg $m 'HKCU:\Software\Microsoft\Windows\DWM' 'ColorizationColor' ([int]0x6B74B8FC)
        Set-Reg $m 'HKCU:\Software\Microsoft\Windows\DWM' 'ColorizationAfterglow' ([int]0x6B74B8FC)
        Set-Reg $m 'HKCU:\Software\Microsoft\Windows\DWM' 'ColorizationColorBalance' 8
        Set-Reg $m 'HKCU:\Software\Microsoft\Windows\DWM' 'ColorizationAfterglowBalance' 43
        Set-Reg $m 'HKCU:\Software\Microsoft\Windows\DWM' 'ColorizationBlurBalance' 49
    }
    Undo = {
        $prev = (Get-Item 'HKCU:\Software\Win7ify' -ErrorAction SilentlyContinue | ForEach-Object { $_.GetValue('PreviousTheme') })
        Undo-Module 'Theme'
        if ($prev -and (Test-Path $prev)) { Start-Process $prev; Start-Sleep 8; Get-Process SystemSettings -ErrorAction SilentlyContinue | Stop-Process -Force }
        else { Start-Process (Join-Path $env:WINDIR 'Resources\Themes\aero.theme') }
        $p = Get-InstalledProgram 'SecureUxTheme*' | Select-Object -First 1
        if ($p -and $p.PSChildName -match '^\{') { Start-Process msiexec.exe -ArgumentList "/x $($p.PSChildName) /qn /norestart" -Wait }
        Write-Ok 'Windows theme restored, SecureUxTheme removed'
    }
}
