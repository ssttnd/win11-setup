# Windows 7 Aero visual style on Windows 11: SecureUxTheme (lets Windows load third-party .msstyles
# without patching uxtheme.dll) + the Aero11 "Seven" msstyles (SandTechStuff/Aero11; Aero7-11 does not load on 25H2).
# Windows Defender deletes these .msstyles as Trojan:Win32/PShellDown.SB (false positive). The script never adds
# exclusions: the user adds a folder exclusion for C:\Windows\Resources\Themes\Aero11 in Windows Security first. Runs before Sounds/Cursors/Wallpaper,
# which then re-apply the genuine Win7 sounds, cursors and wallpaper over whatever the .theme sets.
$script:SecureUxThemeUrl  = 'https://github.com/namazso/SecureUxTheme/releases/download/v4.0.0/SecureUxTheme_x64.msi'
$script:SecureUxThemeHash = 'af6ab67e0a283a0138b827b6731d5bb1f4ffc59e6d905f1c41567eb3305a9537'
$script:Aero11Url         = 'https://github.com/SandTechStuff/Aero11/releases/download/1.5/Aero11.zip'
$script:Aero11Hash        = '282477FBC38B96754101312A0D50764EDD30E019AC8188D1091D3F4C0E47A5CF'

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

        # 2. Aero11 visual style -> C:\Windows\Resources\Themes\Aero11 (+ .theme files in Themes)
        $themesDir = Join-Path $env:WINDIR 'Resources\Themes'
        $styleDir  = Join-Path $themesDir 'Aero11'
        $excl = @()
        try { $excl = @((Get-MpPreference -ErrorAction Stop).ExclusionPath) } catch { }
        if ($excl -notcontains $styleDir) {
            if (-not (Test-Path $styleDir)) { New-Item -ItemType Directory $styleDir -Force | Out-Null; Add-CreatedPath $m $styleDir }
            Write-Warn2 "Windows Defender deletes the Aero11 style as a false positive. Add a folder exclusion yourself:"
            Write-Warn2 "Windows Security > Virus & threat protection > Manage settings > Exclusions > Add > Folder > $styleDir"
            Write-Warn2 '(under the Windows 7 shell the UAC prompt may be invisible: use the "Windows 11 shell" shortcut first). Then run -Only Theme again.'
            Start-Process 'windowsdefender://threatsettings' -ErrorAction SilentlyContinue
            return
        }
        $zip = Get-Download $script:Aero11Url $script:Aero11Hash
        $tmp = Join-Path $script:StateDir 'aero11'
        if (-not (Test-Path $tmp)) { Expand-Archive $zip $tmp -Force }
        $src = Get-ChildItem $tmp -Recurse -Directory | Where-Object { $_.Name -eq 'Aero11' -and (Test-Path (Join-Path $_.FullName 'Seven')) } | Select-Object -First 1
        if (-not $src) { throw 'Aero11\Seven not found in Aero11.zip' }
        if (-not (Test-Path $styleDir)) { Add-CreatedPath $m $styleDir }
        & robocopy.exe $src.FullName $styleDir /E /R:1 /W:1 /NFL /NDL /NJH /NJS /NP | Out-Null
        foreach ($t in Get-ChildItem $tmp -Recurse -Filter *.theme) {
            $dst = Join-Path $themesDir $t.Name
            if (-not (Test-Path $dst)) { Add-CreatedPath $m $dst }
            Copy-Item $t.FullName $dst -Force
        }
        Write-Ok 'Aero11 visual style copied'

        # 3. Apply the Windows 7 variant
        $installed = Join-Path $themesDir 'Aero11_Seven_Shiny.theme'
        if (-not (Test-Path $installed)) { $installed = (Get-ChildItem $themesDir -Filter 'Aero11_Seven*.theme' | Select-Object -First 1).FullName }
        $pick = Get-Item $installed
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
