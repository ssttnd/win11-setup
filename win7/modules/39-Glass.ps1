# Windows 7 Aero glass (blur, tint, reflection) through OpenGlass (ALTaleX531/OpenGlass, GPLv3, signed installer).
# OpenGlass lists Windows 11 21H2-25H2 (builds 22000-26200) as stable and ships its own DWM symbol catalog.
# Its OpenGlassHost service injects into DWM at boot; settings live in HKCU\Software\Microsoft\Windows\DWM.
# (DWMBlurGlass 2.3.1 was used before: it crashed DWM on 25H2 and logged the user off, so it is removed here.)
$script:OgUrl  = 'https://github.com/ALTaleX531/OpenGlass/releases/download/v3.0.2.3749/OpenGlassSetup.Signed.exe'
$script:OgHash = '191553CF594AF2459631A8D00A48FFE0375868210F5E84C60FF75A668529405F'

function Remove-DWMBlurGlass {
    Unregister-ScheduledTask -TaskName 'DWMBlurGlass_Extend' -Confirm:$false -ErrorAction SilentlyContinue
    Get-Process DWMBlurGlass -ErrorAction SilentlyContinue | Stop-Process -Force
    $old = Join-Path $env:ProgramFiles 'Win7ify\DWMBlurGlass'
    if (Test-Path $old) { Remove-Item $old -Recurse -Force -ErrorAction SilentlyContinue }
}

@{
    Name  = 'Glass'
    Apply = {
        $m = 'Glass'
        Remove-DWMBlurGlass
        $dwm = 'HKCU:\Software\Microsoft\Windows\DWM'
        Set-Reg $m $dwm 'GlassType' 1             # Windows 7 style glass (uses the Colorization* balances)
        Set-Reg $m $dwm 'RoundRectRadius' 6       # Win7 rounded top corners
        Set-Reg $m $dwm 'EnableTransparency' 1
        Set-Reg $m 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' 'EnableTransparency' 1

        $svc = Get-Service OpenGlassHost -ErrorAction SilentlyContinue
        if (-not $svc) {
            $exe = Get-Download $script:OgUrl $script:OgHash
            $sig = Get-AuthenticodeSignature $exe
            if ($sig.Status -ne 'Valid') { throw "OpenGlass installer signature: $($sig.Status)" }
            $p = Start-Process $exe -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/SP-' -Wait -PassThru
            if ($p.ExitCode -ne 0) { throw "OpenGlass setup exit $($p.ExitCode)" }
            Write-Ok 'OpenGlass installed (service OpenGlassHost)'
        } else {
            Restart-Service OpenGlassHost -ErrorAction SilentlyContinue   # re-reads settings without killing DWM
        }
        for ($i = 0; $i -lt 15; $i++) {
            if (Get-Process dwm -ErrorAction SilentlyContinue | ForEach-Object { $_.Modules } | Where-Object ModuleName -eq 'OpenGlass.dll') { break }
            Start-Sleep 1
        }
        if ($i -lt 15) { Write-Ok 'OpenGlass loaded into DWM: Windows 7 glass on' }
        else { Write-Warn2 'OpenGlass is installed but not loaded into DWM yet; it loads at next sign-in' }
    }
    Undo = {
        $u = Get-ChildItem "$env:ProgramFiles\OpenGlass" -Filter 'unins*.exe' -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($u) { Start-Process $u.FullName -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART' -Wait }
        Remove-DWMBlurGlass
        Undo-Module 'Glass'
        Write-Ok 'OpenGlass removed (glass disappears after sign-out)'
    }
}
