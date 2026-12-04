# Windows 7 Start menu, orb, taskbar and File Explorer (command bar, details pane) through StartAllBack
# (commercial, 30-day trial; the user buys a key if they keep it). explorer7 (genuine Win7 explorer.exe) was
# tried first and is kept in win7\optional\60-Explorer7.ps1: on 25H2 its Start menu and tray stay opaque white.
$script:SabUrl  = 'https://startisback.sfo3.cdn.digitaloceanspaces.com/StartAllBack_3.9.29_setup.exe'
$script:SabHash = 'F6AC577834E948C0145CB7BFE5744AE029106BB108D3DF909097FDA4F170E7B8'

@{
    Name  = 'StartAllBack'
    Apply = {
        $m = 'StartAllBack'
        $dir = Join-Path $env:ProgramFiles 'StartAllBack'
        if (-not (Test-Path (Join-Path $dir 'StartAllBackCfg.exe'))) {
            $ok = $false
            if (Get-Command winget -ErrorAction SilentlyContinue) {
                $p = Start-Process winget -ArgumentList 'install --id StartIsBack.StartAllBack --exact --source winget --scope machine --silent --accept-package-agreements --accept-source-agreements' -Wait -PassThru -NoNewWindow
                $ok = ($p.ExitCode -eq 0)
            }
            if (-not $ok) {
                $exe = Get-Download $script:SabUrl $script:SabHash
                if ((Get-AuthenticodeSignature $exe).Status -ne 'Valid') { throw 'StartAllBack installer signature is not valid' }
                Start-Process $exe -ArgumentList '/elevated', '/silent' -Wait
            }
            if (-not (Test-Path $dir)) { throw 'StartAllBack did not install' }
            Write-Ok 'StartAllBack installed (30-day trial)'
        } else { Write-Ok 'StartAllBack already installed' }

        $k = 'HKCU:\Software\StartIsBack'
        Set-Reg $m $k 'AlterStyle'   (Join-Path $dir 'Styles\Windows 7.msstyles') 'String'
        Set-Reg $m $k 'TaskbarStyle' (Join-Path $dir 'Styles\Windows 7.msstyles') 'String'
        Set-Reg $m $k 'OrbBitmap'    (Join-Path $dir 'Orbs\Windows 7.orb') 'String'
        Set-Reg $m $k 'FrameStyle' 2              # Windows 7 File Explorer (command bar, menu, details pane)
        Set-Reg $m $k 'TaskbarLargerIcons' 1
        Set-Reg $m $k 'TaskbarCenterIcons' 0
        Set-Reg $m $k 'TaskbarBlur' 1             # glass with blur, like Win7
        Set-Reg $m $k 'StartMenuBlur' 1
        Set-Reg $m $k 'TaskbarTranslucentEffect' 0  # no "dynamic transparency"
        Set-Reg $m $k 'NavBarGlass' 1             # glass address bar in Explorer
        Set-Reg $m $k 'BottomDetails' 1           # Win7 details pane at the bottom
        Set-Reg $m $k 'RestyleIcons' 1
        Set-Reg $m $k 'SysTrayStyle' 2
        Set-Reg $m $k 'LegacyTaskbar' 1
        Set-Reg $m $k 'DriveGrouping' 1
        Restart-Explorer
        Write-Ok 'Windows 7 Start menu, taskbar and File Explorer'
    }
    Undo = {
        Undo-Module 'StartAllBack'
        $u = Get-InstalledProgram 'StartAllBack*' | Select-Object -First 1
        if ($u -and $u.PSObject.Properties['UninstallString']) { Write-Warn2 "to remove StartAllBack itself run: $($u.UninstallString)" }
        Restart-Explorer
    }
}
