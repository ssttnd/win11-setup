# Windows 7 wallpapers (Harmony by default) and the Win7 desktop icons.
@{
    Name  = 'Wallpaper'
    Apply = {
        Assert-Payload
        $m = 'Wallpaper'
        $src = Get-Payload 'Windows\Web\Wallpaper'
        $dst = Join-Path $env:WINDIR 'Web\Wallpaper\Windows 7'
        if (-not (Test-Path $dst)) { Add-CreatedPath $m $dst }
        & robocopy.exe $src $dst /E /R:1 /W:1 /NFL /NDL /NJH /NJS /NP | Out-Null

        $img = Join-Path $dst 'Windows\img0.jpg'
        if (Test-Path $img) {
            $desk = 'HKCU:\Control Panel\Desktop'
            Set-Reg $m $desk 'Wallpaper' $img 'String'
            Set-Reg $m $desk 'WallpaperStyle' '10' 'String'   # fill
            Set-Reg $m $desk 'TileWallpaper' '0' 'String'
            [Win7ify.Native]::SystemParametersInfo(0x14, 0, $img, 3) | Out-Null   # SPI_SETDESKWALLPAPER
            Write-Ok 'wallpaper: Harmony (img0.jpg)'
        } else { Write-Warn2 'img0.jpg not found in payload' }

        # Spotlight's "Learn about this picture" icon off; Win7 desktop icons on.
        Set-Reg $m 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\HideDesktopIcons\NewStartPanel' '{2cc5ca98-6485-489a-920e-b3e88a6ccce3}' 1
        $icons = @{
            '{20D04FE0-3AEA-1069-A2D8-08002B30309D}' = 0   # Computer
            '{59031a47-3f72-44a7-89c5-5595fe6b30ee}' = 0   # User's files
            '{645FF040-5081-101B-9F08-00AA002F954E}' = 0   # Recycle Bin
            '{F02C1A0D-BE21-4350-88B0-7367FC96EF3C}' = 1   # Network (hidden by default in Win7)
        }
        foreach ($k in $icons.Keys) {
            Set-Reg $m 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\HideDesktopIcons\NewStartPanel' $k $icons[$k]
        }
        Write-Ok 'desktop icons: Computer, user folder, Recycle Bin'
    }
    Undo = {
        Undo-Module 'Wallpaper'
        $w = (Get-ItemProperty 'HKCU:\Control Panel\Desktop').Wallpaper
        [Win7ify.Native]::SystemParametersInfo(0x14, 0, $w, 3) | Out-Null
        Write-Ok 'wallpaper and desktop icons restored'
    }
}
