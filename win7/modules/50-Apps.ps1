# Genuine Windows 7 programs: Calculator, Paint, WordPad, Sticky Notes, Snipping Tool, Games, Gadgets,
# plus Windows Media Player and classic Notepad. Win7 copies live in Program Files\Win7ify\Apps.
$script:Win7Apps = @(
    # Name in Start menu, file in payload System32, Start menu subfolder, App Paths name
    @{ Name = 'Calculator';    Exe = 'calc.exe';         Folder = 'Accessories' ; AppPath = 'calc.exe' }
    @{ Name = 'Paint';         Exe = 'mspaint.exe';      Folder = 'Accessories' ; AppPath = 'mspaint.exe' }
    @{ Name = 'Sticky Notes';  Exe = 'StikyNot.exe';     Folder = 'Accessories' ; AppPath = 'StikyNot.exe' }
    @{ Name = 'Snipping Tool'; Exe = 'SnippingTool.exe'; Folder = 'Accessories' ; AppPath = 'SnippingTool.exe' }
)
# Store apps that would otherwise open instead of the Win7 programs.
$script:ModernReplacements = 'Microsoft.WindowsCalculator','Microsoft.Paint','Microsoft.WindowsNotepad',
                             'Microsoft.ScreenSketch','Microsoft.MicrosoftStickyNotes','Microsoft.ZuneMusic'

@{
    Name  = 'Apps'
    Apply = {
        Assert-Payload
        $m    = 'Apps'
        $lang = Get-PayloadLang
        $arch = if (Get-Payload 'Windows\System32\calc.exe' 'x64') { 'x64' } else { 'x86' }
        $root = if ($arch -eq 'x64') { $env:ProgramFiles } else { ${env:ProgramFiles(x86)} }
        $apps = Join-Path $root 'Win7ify\Apps'
        if (-not (Test-Path (Split-Path $apps))) { Add-CreatedPath $m (Split-Path $apps) }
        $menu = Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs'

        foreach ($a in $script:Win7Apps) {
            $src = Get-Payload "Windows\System32\$($a.Exe)" $arch
            if (-not $src) { Write-Warn2 "$($a.Exe) not in payload"; continue }
            $dir = Join-Path $apps ([IO.Path]::GetFileNameWithoutExtension($a.Exe))
            New-Item -ItemType Directory -Path (Join-Path $dir $lang) -Force | Out-Null
            Copy-Item $src $dir -Force
            $mui = Get-Payload "Windows\System32\$lang\$($a.Exe).mui" $arch
            if ($mui) { Copy-Item $mui (Join-Path $dir $lang) -Force }
            $exe = Join-Path $dir $a.Exe
            Set-Reg $m "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\$($a.AppPath)" '' $exe 'String'
            $lnk = Join-Path $menu "$($a.Folder)\$($a.Name).lnk"
            if (-not (Test-Path $lnk)) { Add-CreatedPath $m $lnk }
            New-Shortcut $lnk $exe
            Write-Ok "$($a.Name) (Windows 7)"
        }

        # WordPad (removed from Windows 11 24H2)
        $wp = Get-Payload 'Program Files\Windows NT\Accessories' $arch
        if ($wp) {
            $dir = Join-Path $apps 'WordPad'
            & robocopy.exe $wp $dir /E /R:1 /W:1 /NFL /NDL /NJH /NJS /NP | Out-Null
            Set-Reg $m 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\wordpad.exe' '' (Join-Path $dir 'wordpad.exe') 'String'
            $lnk = Join-Path $menu 'Accessories\WordPad.lnk'
            if (-not (Test-Path $lnk)) { Add-CreatedPath $m $lnk }
            New-Shortcut $lnk (Join-Path $dir 'wordpad.exe')
            Write-Ok 'WordPad (Windows 7)'
        }

        # Games
        $games = Get-Payload 'Program Files\Microsoft Games' $arch
        if ($games) {
            $dir = Join-Path $apps 'Microsoft Games'
            & robocopy.exe $games $dir /E /R:1 /W:1 /NFL /NDL /NJH /NJS /NP | Out-Null
            $gm = Join-Path $menu 'Games'
            if (-not (Test-Path $gm)) { Add-CreatedPath $m $gm }
            foreach ($exe in Get-ChildItem $dir -Recurse -Filter *.exe | Where-Object { $_.DirectoryName -notmatch '\\[a-z]{2}-[A-Z]{2}$' }) {
                $title = $exe.Directory.Name
                New-Shortcut (Join-Path $gm "$title.lnk") $exe.FullName
            }
            Write-Ok 'Windows 7 games'
        }

        # Desktop Gadgets (experimental on Windows 11)
        $side = Get-Payload 'Program Files\Windows Sidebar' $arch
        if ($side) {
            $dir = Join-Path $apps 'Windows Sidebar'
            & robocopy.exe $side $dir /E /R:1 /W:1 /NFL /NDL /NJH /NJS /NP | Out-Null
            $lnk = Join-Path $menu 'Desktop Gadget Gallery.lnk'
            if (-not (Test-Path $lnk)) { Add-CreatedPath $m $lnk }
            New-Shortcut $lnk (Join-Path $dir 'sidebar.exe') '/showgadgets'
            Write-Ok 'Desktop Gadgets copied (experimental)'
        }

        # Windows Media Player (legacy) is still an optional feature of Windows 11
        try {
            $f = Get-WindowsOptionalFeature -Online -FeatureName WindowsMediaPlayer -ErrorAction Stop
            if ($f.State -ne 'Enabled') { Enable-WindowsOptionalFeature -Online -FeatureName WindowsMediaPlayer -NoRestart -All | Out-Null }
            Write-Ok 'Windows Media Player enabled'
        } catch { Write-Warn2 "Windows Media Player feature: $_" }

        # Remove Store apps that hijack calc/mspaint/notepad, so the classic programs open everywhere.
        foreach ($a in $script:ModernReplacements) {
            Get-AppxPackage -Name $a -ErrorAction SilentlyContinue | ForEach-Object {
                try { Remove-AppxPackage -Package $_.PackageFullName -ErrorAction Stop; Write-Ok "removed Store app $a" }
                catch { Write-Warn2 "could not remove $a : $_" }
            }
        }
        Write-Ok 'Note: set default apps (Photo Viewer, Media Player) in Settings > Default apps; Windows blocks scripts from doing it.'
    }
    Undo = { Undo-Module 'Apps'; Write-Ok 'Win7 programs removed (Store apps: reinstall from the Store)' }
}
