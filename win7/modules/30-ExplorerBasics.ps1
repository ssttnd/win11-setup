# Windows 7 defaults for Explorer that do not need any Win7 files.
@{
    Name  = 'ExplorerBasics'
    Apply = {
        $m   = 'ExplorerBasics'
        $adv = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'

        # Full (classic) right-click menu instead of the Win11 "Show more options" menu
        Set-Reg $m 'HKCU:\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}\InprocServer32' '' '' 'String'
        # Explorer opens to Computer (This PC), like Win7
        Set-Reg $m $adv 'LaunchTo' 1
        # No Home/Gallery/OneDrive clutter in Quick access: show frequent folders and recent files like Win7 jump lists
        Set-Reg $m 'HKCU:\Software\Classes\CLSID\{e88865ea-0e1c-4e20-9aa6-edcd0212c87c}' 'System.IsPinnedToNameSpaceTree' 0
        Set-Reg $m 'HKCU:\Software\Classes\CLSID\{f874310e-b6b7-47dc-bc84-b9e6b38f5903}' 'System.IsPinnedToNameSpaceTree' 0
        # Show Libraries in the navigation pane (Win7 feature)
        Set-Reg $m 'HKCU:\Software\Classes\CLSID\{031E4825-7B94-4dc3-B131-E946B44C8DD5}' 'System.IsPinnedToNameSpaceTree' 1
        # Taskbar on the left, as a fallback until the Win7 shell is installed
        Set-Reg $m $adv 'TaskbarAl' 0
        # Classic Alt+Tab (Win7 shows windows only, no Edge tabs)
        Set-Reg $m $adv 'MultiTaskingAltTabFilter' 3
        # Windows Photo Viewer back (file association is set later in the Apps module)
        $pv = 'HKLM:\SOFTWARE\Microsoft\Windows Photo Viewer\Capabilities\FileAssociations'
        foreach ($ext in '.jpg','.jpeg','.png','.bmp','.gif','.tif','.tiff','.ico') {
            Set-Reg $m $pv $ext 'PhotoViewer.FileAssoc.Tiff' 'String'
        }
        Restart-Explorer
        Write-Ok 'Explorer set to Windows 7 defaults'
    }
    Undo = { Undo-Module 'ExplorerBasics'; Restart-Explorer; Write-Ok 'Explorer defaults restored' }
}
