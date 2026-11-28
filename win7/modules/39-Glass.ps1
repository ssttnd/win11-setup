# Aero glass, reflection and Win7 caption buttons through DWMBlurGlass (LGPLv3, no system files replaced).
# Symbols for this exact Windows build are fetched from Microsoft's symbol server, the same way the
# DWMBlurGlass GUI does, so no click is needed.
$script:DbgUrl  = 'https://github.com/Maplespe/DWMBlurGlass/releases/download/2.3.1r/DWMBlurGlass_2.3.1_x64.zip'
$script:DbgHash = 'cfda271d28f0fd9bda4978bd8bd793e31957632c5ca442441de9701c47f6707e'

# Reads the CodeView (RSDS) record of a PE file: returns @{ Pdb; Id } where Id = GUID+age as the symbol server wants it.
function Get-PdbId([string]$Path) {
    $b = [IO.File]::ReadAllBytes($Path)
    $pe = [BitConverter]::ToInt32($b, 0x3C)
    $opt = $pe + 24
    $magic = [BitConverter]::ToUInt16($b, $opt)
    $ddir = if ($magic -eq 0x20B) { $opt + 112 } else { $opt + 96 }
    $dbgRva = [BitConverter]::ToUInt32($b, $ddir + 6 * 8)
    $dbgSize = [BitConverter]::ToUInt32($b, $ddir + 6 * 8 + 4)
    $nsec = [BitConverter]::ToUInt16($b, $pe + 6)
    $secTab = $opt + [BitConverter]::ToUInt16($b, $pe + 20)
    function RvaToOff([uint32]$rva) {
        for ($i = 0; $i -lt $nsec; $i++) {
            $s = $secTab + 40 * $i
            $va = [BitConverter]::ToUInt32($b, $s + 12); $sz = [BitConverter]::ToUInt32($b, $s + 8); $raw = [BitConverter]::ToUInt32($b, $s + 20)
            if ($rva -ge $va -and $rva -lt $va + [Math]::Max($sz, 1)) { return $rva - $va + $raw }
        }
        return $null
    }
    $off = RvaToOff $dbgRva
    for ($e = 0; $e -lt $dbgSize / 28; $e++) {
        $d = $off + 28 * $e
        if ([BitConverter]::ToUInt32($b, $d + 12) -ne 2) { continue }      # IMAGE_DEBUG_TYPE_CODEVIEW
        $p = [BitConverter]::ToUInt32($b, $d + 24)
        if ([Text.Encoding]::ASCII.GetString($b, $p, 4) -ne 'RSDS') { continue }
        $guid = New-Object Guid (, [byte[]]$b[($p + 4)..($p + 19)])
        $age  = [BitConverter]::ToUInt32($b, $p + 20)
        $end = [Array]::IndexOf($b, [byte]0, $p + 24)
        $name = [IO.Path]::GetFileName([Text.Encoding]::ASCII.GetString($b, $p + 24, $end - $p - 24))
        return @{ Pdb = $name; Id = ($guid.ToString('N').ToUpper() + ('{0:X}' -f $age)) }
    }
    throw "no CodeView record in $Path"
}

@{
    Name  = 'Glass'
    Apply = {
        $m = 'Glass'
        $dir = Join-Path $env:ProgramFiles 'Win7ify\DWMBlurGlass'
        if (-not (Test-Path $dir)) {
            $zip = Get-Download $script:DbgUrl $script:DbgHash
            $tmp = Join-Path $script:StateDir 'dwmblurglass'
            Expand-Archive $zip $tmp -Force
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            Copy-Item (Join-Path $tmp 'Release\*') $dir -Recurse -Force
            Remove-Item $tmp -Recurse -Force
            Add-CreatedPath $m $dir
        }

        # Symbols for this build's dwmcore.dll and uDWM.dll
        foreach ($dll in 'dwmcore.dll', 'uDWM.dll') {
            $id = Get-PdbId (Join-Path $env:WINDIR "System32\$dll")
            $dst = Join-Path $dir "data\symbols\$($id.Pdb)\$($id.Id)\$($id.Pdb)"
            if (-not (Test-Path $dst)) {
                New-Item -ItemType Directory -Path (Split-Path $dst) -Force | Out-Null
                $old = $ProgressPreference; $ProgressPreference = 'SilentlyContinue'
                try { Invoke-WebRequest "https://msdl.microsoft.com/download/symbols/$($id.Pdb)/$($id.Id)/$($id.Pdb)" -OutFile $dst -UseBasicParsing }
                finally { $ProgressPreference = $old }
            }
            Write-Ok "symbols: $($id.Pdb) $($id.Id)"
        }

        # Win7 Aero look. effectType 1 = Aero (order in the GUI: Blur, Aero, Acrylic, Mica, MicaAlt).
        # Blend colour = Win7 default "Sky" (ARGB 0x6B74B8FC). DWMBlurGlass stores colours as ABGR (COLORREF + alpha),
        # so the bytes are swapped here; with ARGB the glass comes out yellow.
        $sky = [uint32]0x6BFCB874
        @"
[config]
applyglobal=true
extendBorder=true
reflection=true
oldBtnHeight=true
titlebtnGlow=true
customAmount=false
crossFade=true
useAccentColor=false
overrideAccent=false
blurAmount=20.000000
customBlurAmount=6.000000
luminosityOpacity=0.650000
activeTextColor=4278190080
inactiveTextColor=4290032820
activeTextColorDark=4278190080
inactiveTextColorDark=4290032820
activeBlendColor=$sky
inactiveBlendColor=$sky
activeBlendColorDark=$sky
inactiveBlendColorDark=$sky
glassIntensity=1.000000
aeroColorBalance=0.080000
aeroAfterglowBalance=0.430000
aeroBlurBalance=0.490000
blurMethod=0
effectType=1
crossfadeTime=160
occlusionCulling=false
disableOnBattery=false
disableFramerateLimit=false
"@ | Set-Content (Join-Path $dir 'data\config.ini') -Encoding Unicode

        # Silent install: the same logon task the DWMBlurGlass GUI's Install button creates, then start it now.
        # ('DWMBlurGlass.exe install' only opens the window, and its runhost child never exits.)
        $exe = Join-Path $dir 'DWMBlurGlass.exe'
        $user = (Get-CimInstance Win32_ComputerSystem).UserName
        Register-ScheduledTask -TaskName 'DWMBlurGlass_Extend' -Force `
            -Action (New-ScheduledTaskAction -Execute $exe -Argument 'runhost') `
            -Trigger (New-ScheduledTaskTrigger -AtLogOn -User $user) `
            -Principal (New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Highest) `
            -Settings (New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances Parallel) | Out-Null
        $already = Get-Process dwm -ErrorAction SilentlyContinue | ForEach-Object { $_.Modules } | Where-Object ModuleName -eq 'DWMBlurGlassExt.dll'
        if ($already) {
            # Already injected: it only re-reads config.ini when DWM restarts (the screen blinks once).
            Stop-Process -Name dwm -Force
            Start-Sleep 2
        } else { Start-ScheduledTask -TaskName 'DWMBlurGlass_Extend' }
        $loaded = $null
        for ($i = 0; $i -lt 20 -and -not $loaded; $i++) {
            Start-Sleep 1
            $loaded = Get-Process dwm -ErrorAction SilentlyContinue | ForEach-Object { $_.Modules } | Where-Object ModuleName -eq 'DWMBlurGlassExt.dll'
        }
        if ($loaded) { Write-Ok 'DWMBlurGlass loaded into DWM (Aero glass on), starts at every logon' }
        else { Write-Warn2 'DWMBlurGlass did not load into DWM within 20 s. Open it and press Install:'; Write-Warn2 $exe }
    }
    Undo = {
        $exe = Join-Path $env:ProgramFiles 'Win7ify\DWMBlurGlass\DWMBlurGlass.exe'
        Unregister-ScheduledTask -TaskName 'DWMBlurGlass_Extend' -Confirm:$false -ErrorAction SilentlyContinue
        Get-Process DWMBlurGlass -ErrorAction SilentlyContinue | Stop-Process -Force
        Write-Ok 'sign out and back in to unload the glass from DWM'
        Undo-Module 'Glass'
        Write-Ok 'DWMBlurGlass removed'
    }
}
