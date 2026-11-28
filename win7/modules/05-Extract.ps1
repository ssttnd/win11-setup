# Pulls the genuine Windows 7 files the other modules need out of the user's ISO(s) into
# %ProgramData%\Win7ify\payload\<x86|x64>\ . Nothing from Microsoft is stored in the repo.
#
# Paths are relative to the root of the installed Win7 image. A trailing '\*' copies the folder tree.
$script:Win7FileList = @(
    'Windows\Media\*'                                   # sounds
    'Windows\Web\Wallpaper\*'                           # wallpapers
    'Windows\Cursors\*'                                 # Aero cursors
    'Windows\Resources\Themes\*'                        # aero.theme, aero.msstyles (source art for the port)
    'Windows\explorer.exe'                              # shell (explorer7, x64 only)
    'Windows\System32\calc.exe'
    'Windows\System32\mspaint.exe'
    'Windows\System32\StikyNot.exe'
    'Windows\System32\SnippingTool.exe'
    'Windows\System32\imageres.dll'                     # icons, startup sound, logon background
    'Windows\System32\shell32.dll'
    'Windows\System32\imagesp1.dll'
    'Windows\System32\zipfldr.dll'
    'Windows\System32\ddores.dll'
    'Windows\System32\wmploc.DLL'
    'Windows\Branding\Basebrd\*'
    'Program Files\Microsoft Games\*'
    'Program Files\Windows Sidebar\*'
    'Program Files\Windows NT\Accessories\*'            # WordPad
)
# Language resources (.mui) that go with the files above, under <lang>\ next to each file.
$script:Win7MuiList = @(
    'Windows\{0}\explorer.exe.mui'
    'Windows\System32\{0}\calc.exe.mui'
    'Windows\System32\{0}\mspaint.exe.mui'
    'Windows\System32\{0}\StikyNot.exe.mui'
    'Windows\System32\{0}\SnippingTool.exe.mui'
    'Windows\System32\{0}\shell32.dll.mui'
    'Windows\System32\{0}\imageres.dll.mui'
)

function Copy-FromImage([string]$Root, [string]$Rel, [string]$Dest) {
    if ($Rel.EndsWith('\*')) {
        $src = Join-Path $Root $Rel.Substring(0, $Rel.Length - 2)
        $dst = Join-Path $Dest $Rel.Substring(0, $Rel.Length - 2)
        if (-not (Test-Path $src)) { Write-Warn2 "not in image: $Rel"; return }
        & robocopy.exe $src $dst /E /R:1 /W:1 /NFL /NDL /NJH /NJS /NP | Out-Null
        if ($LASTEXITCODE -ge 8) { Write-Warn2 "robocopy failed ($LASTEXITCODE) for $Rel" }
    } else {
        $src = Join-Path $Root $Rel
        if (-not (Test-Path $src)) { Write-Warn2 "not in image: $Rel"; return }
        $dst = Join-Path $Dest $Rel
        New-Item -ItemType Directory -Path (Split-Path $dst) -Force | Out-Null
        Copy-Item $src $dst -Force
    }
}

# Reads the Win7 default sound scheme (event -> wav) from the image's default user hive,
# so the Sounds module reproduces Microsoft's own mapping instead of a guessed one.
function Invoke-Native([string]$Exe, [string[]]$Arguments) {
    # Runs a console tool without letting its stderr become a terminating error; returns the exit code.
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { $out = & $Exe @Arguments 2>&1; $code = $LASTEXITCODE }
    finally { $ErrorActionPreference = $old }
    if ($code -ne 0) { Write-Warn2 "$Exe $($Arguments -join ' ') -> exit $code : $($out -join ' ')" }
    return $code
}

# Reads the Win7 default sound scheme (event -> wav) from the image's default user hive,
# so the Sounds module reproduces Microsoft's own mapping instead of a guessed one.
# Never fatal: on any problem the Sounds module falls back to its built-in map.
function Export-SoundScheme([string]$Root, [string]$OutJson) {
    $hive = Join-Path $Root 'Users\Default\NTUSER.DAT'
    if (-not (Test-Path $hive)) { Write-Warn2 'default user hive not found, Sounds will use the built-in map'; return }
    # Load a copy from a short path (reg.exe fails on long mount paths; the image is read-only anyway).
    $copy = Join-Path $script:StateDir 'w7def.dat'
    Copy-Item $hive $copy -Force
    if ((Invoke-Native 'reg.exe' @('load', 'HKU\W7DEF', $copy)) -ne 0) {
        Write-Warn2 'could not load the Win7 default hive, Sounds will use the built-in map'
        Remove-Item $copy -Force -ErrorAction SilentlyContinue
        return
    }
    try {
        $base = 'Registry::HKEY_USERS\W7DEF\AppEvents\Schemes\Apps'
        $map = @()
        if (Test-Path $base) {
            foreach ($app in Get-ChildItem $base) {
                foreach ($ev in Get-ChildItem $app.PSPath) {
                    $def = Join-Path $ev.PSPath '.Default'
                    if (Test-Path $def) {
                        $v = (Get-Item $def).GetValue('', $null, 'DoNotExpandEnvironmentNames')
                        if ($v) { $map += [pscustomobject]@{ App = $app.PSChildName; Event = $ev.PSChildName; File = [IO.Path]::GetFileName($v) } }
                    }
                }
            }
        }
        if ($map) { ConvertTo-Json $map | Set-Content $OutJson -Encoding UTF8; Write-Ok "sound scheme: $($map.Count) events" }
        else { Write-Warn2 'default hive has no sound scheme, Sounds will use the built-in map' }
    } catch {
        Write-Warn2 "reading the Win7 sound scheme failed: $_"
    } finally {
        [gc]::Collect(); [gc]::WaitForPendingFinalizers(); Start-Sleep -Milliseconds 500
        Invoke-Native 'reg.exe' @('unload', 'HKU\W7DEF') | Out-Null
        Remove-Item $copy -Force -ErrorAction SilentlyContinue
        Remove-Item "$copy.LOG*" -Force -ErrorAction SilentlyContinue
    }
}

@{
    Name  = 'Extract'
    Apply = {
        if (-not $Win7Iso -and (Get-Payload 'payload.json')) { Write-Ok 'no -Win7Iso given, using the payload extracted earlier'; return }
        if (-not $Win7Iso) { throw 'Pass -Win7Iso <path to a Windows 7 SP1 ISO> (x64 for the shell; several ISOs allowed).' }
        foreach ($iso in $Win7Iso) {
            $iso = (Resolve-Path $iso).Path
            Write-Ok ("ISO {0}  SHA-1 {1}" -f $iso, (Get-FileHash $iso -Algorithm SHA1).Hash)
            $disk = Mount-DiskImage -ImagePath $iso -PassThru
            $mnt  = $null
            try {
                $drive = ($disk | Get-Volume).DriveLetter + ':\'
                $wim   = Join-Path $drive 'sources\install.wim'
                if (-not (Test-Path $wim)) { throw "$iso has no sources\install.wim (install.esd images are not supported yet)" }

                # Genuineness: ISO setup.exe must carry a valid Microsoft signature.
                $sig = Get-AuthenticodeSignature (Join-Path $drive 'setup.exe')
                if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'O=Microsoft Corporation') {
                    throw "setup.exe on $iso is not validly signed by Microsoft ($($sig.Status)). Refusing to use this ISO."
                }

                $images = Get-WindowsImage -ImagePath $wim
                $pick = $images | Where-Object ImageName -match 'Ultimate' | Select-Object -First 1
                if (-not $pick) { $pick = $images | Sort-Object ImageIndex | Select-Object -Last 1 }
                $info = Get-WindowsImage -ImagePath $wim -Index $pick.ImageIndex
                $arch = if ($info.Architecture -eq 9) { 'x64' } else { 'x86' }
                $lang = @($info.Languages)[0]
                if ($info.Version -notlike '6.1.7601*') { Write-Warn2 "image is $($info.Version), SP1 (6.1.7601) expected" }
                $ui = (Get-UICulture).Name
                if ($lang -ne $ui) { Write-Warn2 "ISO language $lang differs from Windows UI language $ui; menus of Win7 programs will be in $lang" }
                Write-Ok "using '$($pick.ImageName)' $arch $lang"

                $dest = Join-Path $script:StateDir "payload\$arch"
                $mnt  = Join-Path $script:StateDir "mnt-$arch"
                New-Item -ItemType Directory -Path $mnt -Force | Out-Null
                Mount-WindowsImage -ImagePath $wim -Index $pick.ImageIndex -Path $mnt -ReadOnly | Out-Null

                $ntos = Get-AuthenticodeSignature (Join-Path $mnt 'Windows\System32\ntoskrnl.exe')
                if ($ntos.Status -ne 'Valid') { Write-Warn2 "ntoskrnl.exe signature: $($ntos.Status)" }

                foreach ($rel in $script:Win7FileList) { Copy-FromImage $mnt $rel $dest }
                foreach ($rel in $script:Win7MuiList)  { Copy-FromImage $mnt ($rel -f $lang) $dest }
                Export-SoundScheme $mnt (Join-Path $dest 'sound-scheme.json')
                [pscustomobject]@{ Arch = $arch; Lang = $lang; Edition = $pick.ImageName; Iso = $iso; Version = $info.Version } |
                    ConvertTo-Json | Set-Content (Join-Path $dest 'payload.json') -Encoding UTF8
                Write-Ok "payload ready in $dest"
            } finally {
                if ($mnt -and (Test-Path (Join-Path $mnt 'Windows'))) { Dismount-WindowsImage -Path $mnt -Discard | Out-Null }
                Dismount-DiskImage -ImagePath $iso | Out-Null
            }
        }
    }
    Undo = {
        $p = Join-Path $script:StateDir 'payload'
        if (Test-Path $p) { Remove-Item $p -Recurse -Force; Write-Ok 'payload removed' }
    }
}
