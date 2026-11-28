# The real Windows 7 taskbar and Start menu: genuine Win7 explorer.exe from the payload, run through the
# explorer7 wrapper (wrp64.dll, GPLv3, built from source by .github/workflows/build-explorer7.yml).
# A logon task swaps the Windows 11 explorer for the Win7 one (25H2 ignores per-user Shell values, and explorer7
# does not start as the machine-wide Shell). If the Win7 taskbar does not come up, the module and a
# logon watchdog switch back to the Windows 11 shell on their own. Desktop shortcuts switch shells by hand.
$script:Ex7Url  = 'https://github.com/ssttnd/win11-setup/releases/download/explorer7-w11-5885b80/wrp64.dll'
$script:Ex7Hash = 'AEE166369770D79B9D1DAFA940F3268B5DE4677677607DD4C97B24216650FEDC'   # release explorer7-w11-5885b80, run 46145329253

function Get-Ex7Dir { Join-Path $env:ProgramFiles 'Win7ify\explorer7' }

# Rewrites the names of imported DLLs inside a PE file in place (new name must not be longer).
# Also clears the bound-import directory and the import descriptors' timestamps, so the loader binds fresh.
function Set-PeImportNames([string]$Path, [hashtable]$Map) {
    $b = [IO.File]::ReadAllBytes($Path)
    $pe = [BitConverter]::ToInt32($b, 0x3C)
    if ([BitConverter]::ToUInt32($b, $pe) -ne 0x4550) { throw "$Path is not a PE file" }
    $opt = $pe + 24
    if ([BitConverter]::ToUInt16($b, $opt) -ne 0x20B) { throw "$Path is not a 64-bit PE file" }
    $ddir = $opt + 112
    $nsec = [BitConverter]::ToUInt16($b, $pe + 6)
    $secTab = $opt + [BitConverter]::ToUInt16($b, $pe + 20)
    $toOff = {
        param([uint32]$rva)
        for ($i = 0; $i -lt $nsec; $i++) {
            $s = $secTab + 40 * $i
            $va = [BitConverter]::ToUInt32($b, $s + 12); $sz = [Math]::Max([BitConverter]::ToUInt32($b, $s + 8), [BitConverter]::ToUInt32($b, $s + 16)); $raw = [BitConverter]::ToUInt32($b, $s + 20)
            if ($rva -ge $va -and $rva -lt $va + $sz) { return [int]($rva - $va + $raw) }
        }
        throw "RVA 0x{0:X} outside sections" -f $rva
    }
    $impRva = [BitConverter]::ToUInt32($b, $ddir + 1 * 8)
    $d = & $toOff $impRva
    $done = @()
    while ($true) {
        $nameRva = [BitConverter]::ToUInt32($b, $d + 12)
        if ($nameRva -eq 0) { break }
        $n = & $toOff $nameRva
        $end = [Array]::IndexOf($b, [byte]0, $n)
        $name = [Text.Encoding]::ASCII.GetString($b, $n, $end - $n)
        $key = @($Map.Keys | Where-Object { $_ -ieq $name })
        if ($key) {
            $new = [Text.Encoding]::ASCII.GetBytes($Map[$key[0]])
            if ($new.Length -gt $end - $n) { throw "import name '$($Map[$key[0]])' is longer than '$name'" }
            for ($i = $n; $i -le $end; $i++) { $b[$i] = 0 }
            [Array]::Copy($new, 0, $b, $n, $new.Length)
            for ($i = 4; $i -lt 8; $i++) { $b[$d + $i] = 0 }        # TimeDateStamp = 0 (not bound)
            $done += $name
        }
        $d += 20
    }
    for ($i = 0; $i -lt 8; $i++) { $b[$ddir + 11 * 8 + $i] = 0 }   # no bound imports
    for ($i = 0; $i -lt 4; $i++) { $b[$opt + 64 + $i] = 0 }        # checksum (not checked for .exe)
    [IO.File]::WriteAllBytes($Path, $b)
    return $done
}

# Switch script used by the desktop shortcuts (run as administrator) and by the logon watchdog (elevated task).
$script:SwitchScript = @'
param([ValidateSet('7','11','logon')][string]$To)
$wl  = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
$ex7 = Join-Path $PSScriptRoot 'explorer.exe'
$w11 = "$env:WINDIR\explorer.exe"
Add-Type -Namespace W7 -Name U -MemberDefinition '[DllImport("user32.dll")] public static extern System.IntPtr FindWindow(string c, string w);'
function Start-Shell([string]$Exe) {
    # This script runs elevated; the shell must not. Start it through a limited task as the signed-in user.
    Set-ItemProperty $wl AutoRestartShell 0 -Type DWord
    try {
        for ($i = 0; $i -lt 5 -and (Get-Process explorer -ErrorAction SilentlyContinue); $i++) { Get-Process explorer | Stop-Process -Force; Start-Sleep 1 }
        $user = (Get-CimInstance Win32_ComputerSystem).UserName
        Register-ScheduledTask -TaskName 'Win7ify RunAsUser' -Force -Action (New-ScheduledTaskAction -Execute $Exe) `
            -Principal (New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited) `
            -Settings (New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries) | Out-Null
        Start-ScheduledTask -TaskName 'Win7ify RunAsUser'
        Start-Sleep 4
    } finally { Set-ItemProperty $wl AutoRestartShell 1 -Type DWord }
}
$mk = 'HKCU:\Software\Win7ify'
if (-not (Test-Path $mk)) { New-Item $mk -Force | Out-Null }
switch ($To) {
    '7'  { Set-ItemProperty $mk ShellMode '7';  Start-Shell $ex7 }
    '11' { Set-ItemProperty $mk ShellMode '11'; Start-Shell $w11 }
    'logon' {
        # Winlogon always starts the Windows 11 explorer (25H2 ignores per-user Shell values, and explorer7
        # does not start at all when it is the machine-wide Shell). So replace it right after logon.
        if ((Get-ItemProperty $mk -ErrorAction SilentlyContinue).ShellMode -ne '7') { return }
        for ($i = 0; $i -lt 30 -and -not (Get-Process explorer -ErrorAction SilentlyContinue); $i++) { Start-Sleep 1 }
        Start-Sleep 3
        Start-Shell $ex7
        for ($i = 0; $i -lt 30; $i++) {
            if ([W7.U]::FindWindow('Shell_TrayWnd', $null) -ne [IntPtr]::Zero -and
                (Get-Process explorer -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $ex7 })) { return }
            Start-Sleep 1
        }
        Set-ItemProperty $mk ShellMode '11'
        Start-Shell $w11
        Add-Content (Join-Path $env:ProgramData 'Win7ify\shell-watchdog.log') "$(Get-Date -Format s) Windows 7 taskbar did not start, switched back to the Windows 11 shell"
    }
}
'@

# Frosted glass for the Win7 taskbar and Start menu. explorer7's own colorization modes give only a tint on 25H2, but an
# acrylic accent set on Shell_TrayWnd from outside blurs properly (and OpenGlass tints it). Runs hidden for the
# whole session and re-applies whenever the taskbar window is recreated (explorer restart).
$script:TaskbarGlassScript = @'
$sig = @"
using System; using System.Runtime.InteropServices;
public static class TB {
  [StructLayout(LayoutKind.Sequential)] public struct AP { public int State; public int Flags; public uint Color; public int Anim; }
  [StructLayout(LayoutKind.Sequential)] public struct WCA { public int Attrib; public IntPtr Data; public int Size; }
  [DllImport("user32.dll")] public static extern IntPtr FindWindow(string c, string w);
  [DllImport("user32.dll")] static extern int SetWindowCompositionAttribute(IntPtr h, ref WCA d);
  public static void Apply(IntPtr h, uint color) {
    var ap = new AP { State = 4, Flags = 2, Color = color };
    int n = Marshal.SizeOf(ap); IntPtr p = Marshal.AllocHGlobal(n); Marshal.StructureToPtr(ap, p, false);
    var d = new WCA { Attrib = 19, Data = p, Size = n }; SetWindowCompositionAttribute(h, ref d); Marshal.FreeHGlobal(p);
  }
}
"@
Add-Type $sig
# Shell_TrayWnd = taskbar, DV2ControlHost = Win7 Start menu (created once, then shown/hidden)
$last = @{}
while ($true) {
    foreach ($cls in 'Shell_TrayWnd', 'DV2ControlHost') {
        $h = [TB]::FindWindow($cls, $null)
        if ($h -ne [IntPtr]::Zero -and $h -ne $last[$cls]) { Start-Sleep 2; [TB]::Apply($h, [uint32]'0x6BFCB874'); $last[$cls] = $h }
    }
    Start-Sleep 3
}
'@

# Marks a .lnk as "Run as administrator" (flag 0x20 in byte 0x15 of the shell link header).
function Set-LnkRunAsAdmin([string]$Lnk) {
    $b = [IO.File]::ReadAllBytes($Lnk); $b[0x15] = $b[0x15] -bor 0x20; [IO.File]::WriteAllBytes($Lnk, $b)
}

# Runs a program in the signed-in user's desktop session without admin rights (explorer must not run elevated).
# The task is kept (no time limit, so the process is never stopped by Task Scheduler) and reused next time.
function Start-AsUser([string]$Exe, [string]$Arguments = '') {
    $user = (Get-CimInstance Win32_ComputerSystem).UserName
    $a = if ($Arguments) { New-ScheduledTaskAction -Execute $Exe -Argument $Arguments } else { New-ScheduledTaskAction -Execute $Exe }
    $p = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
    $set = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
    Register-ScheduledTask -TaskName 'Win7ify RunAsUser' -Action $a -Principal $p -Settings $set -Force | Out-Null
    Start-ScheduledTask -TaskName 'Win7ify RunAsUser'
}

# Replaces the running shell with $Exe, started as the signed-in user (not elevated).
# Winlogon's AutoRestartShell would otherwise respawn the Windows 11 explorer first, so it is off meanwhile.
function Restart-UserShell([string]$Exe) {
    $wl = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
    $old = (Get-Item $wl).GetValue('AutoRestartShell', 1)
    Set-ItemProperty $wl AutoRestartShell 0 -Type DWord
    try {
        for ($i = 0; $i -lt 5; $i++) {
            $p = @(Get-Process explorer -ErrorAction SilentlyContinue)
            if (-not $p) { break }
            $p | Stop-Process -Force
            Start-Sleep 1
        }
        Start-AsUser $Exe
        Start-Sleep 4
    } finally { Set-ItemProperty $wl AutoRestartShell $old -Type DWord }
}

function Test-Win7Taskbar([string]$Exe, [int]$Seconds) {
    if (-not ('W7.U' -as [type])) {
        Add-Type -Namespace W7 -Name U -MemberDefinition '[DllImport("user32.dll")] public static extern System.IntPtr FindWindow(string c, string w);'
    }
    for ($i = 0; $i -lt $Seconds; $i++) {
        $p = Get-Process explorer -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $Exe }
        if ($p -and [W7.U]::FindWindow('Shell_TrayWnd', $null) -ne [IntPtr]::Zero) { return $true }
        Start-Sleep 1
    }
    return $false
}

@{
    Name  = 'Shell'
    Apply = {
        Assert-Payload
        $m = 'Shell'
        if ($env:PROCESSOR_ARCHITECTURE -ne 'AMD64') { throw 'The Windows 7 shell needs 64-bit Windows.' }
        $src = Get-Payload 'Windows\explorer.exe' 'x64'
        if (-not $src) { throw 'No 64-bit Windows 7 explorer.exe in the payload: run Extract with an x64 Windows 7 ISO.' }
        $lang = Get-PayloadLang
        if (-not (Test-Path "$env:WINDIR\System32\vcruntime140.dll") -or -not (Test-Path "$env:WINDIR\System32\vcruntime140_1.dll")) {
            Write-Step 'Visual C++ runtime (needed by the wrapper)'
            $vc = Get-Download 'https://aka.ms/vs/17/release/vc_redist.x64.exe' ''
            $sig = Get-AuthenticodeSignature $vc
            if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'O=Microsoft Corporation') { throw "vc_redist.x64.exe is not signed by Microsoft ($($sig.Status))" }
            Start-Process $vc -ArgumentList '/install', '/quiet', '/norestart' -Wait
            Write-Ok 'Visual C++ runtime installed'
        }

        $dir = Get-Ex7Dir
        if (-not (Test-Path $dir)) { Add-CreatedPath $m $dir }
        New-Item -ItemType Directory -Path (Join-Path $dir $lang) -Force | Out-Null
        Write-Step 'explorer7 wrapper'
        $wrp = Get-Download $script:Ex7Url $script:Ex7Hash
        Copy-Item $wrp (Join-Path $dir 'wrp64.dll') -Force

        Write-Step 'Windows 7 explorer.exe (patched to load the wrapper)'
        $exe = Join-Path $dir 'explorer.exe'
        Copy-Item $src $exe -Force
        foreach ($mui in "Windows\$lang\explorer.exe.mui", "Windows\System32\$lang\shell32.dll.mui") {
            $f = Get-Payload $mui 'x64'
            if ($f) { Copy-Item $f (Join-Path $dir $lang) -Force } else { throw "missing in payload: $mui (Win7 explorer exits silently without it); re-run Extract" }
        }
        $patched = Set-PeImportNames $exe @{ 'SHLWAPI.dll' = 'wrp64.dll'; 'OLE32.dll' = 'wrp64.dll'; 'EXPLORERFRAME.dll' = 'wrp64.dll' }
        if (@($patched) -notcontains 'SHLWAPI.dll') { throw "import patch failed (patched: $($patched -join ', '))" }
        Write-Ok "imports redirected to wrp64.dll: $($patched -join ', ')"

        Write-Step 'genuine Windows 7 Aero style for the taskbar and Start menu'
        $aero = Get-Payload 'Windows\Resources\Themes\Aero' 'x64'
        if ($aero) {
            & robocopy.exe $aero (Join-Path $dir 'theme\Aero') /E /R:1 /W:1 /NFL /NDL /NJH /NJS /NP | Out-Null
            if (-not (Test-Path (Join-Path $dir "theme\Aero\$lang\aero.msstyles.mui"))) { Write-Warn2 "theme\Aero\$lang\aero.msstyles.mui missing, explorer7 may ignore the style" }
            Set-Reg $m 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'Theme' 'Aero\aero' 'String'
            Write-Ok 'Aero (Windows 7 SP1) style'
        } else { Write-Warn2 'Aero theme folder not in payload; the wrapper default is used' }

        $adv = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
        Set-Reg $m $adv 'EnableImmersive' 1        # Settings and Store apps keep working
        Set-Reg $m $adv 'StoreAppsInStart' 0       # Win7 All Programs list without Store apps
        Set-Reg $m $adv 'StoreAppsOnTaskbar' 1
        # Taskbar glass: plain blur-behind is gone on Win11, so use explorer7's acrylic mode (3) tinted with
        # the regular DWM colorization (AcrylicColorization 3 = Win7 "Sky" set by the Theme module).
        Set-Reg $m $adv 'ColorizationOptions' 3
        Set-Reg $m $adv 'AcrylicColorization' 3
        Set-Reg $m $adv 'UseTaskbarPinning' 1
        Set-Reg $m $adv 'FirstRunVersionCheck' 1  # skip the one-time "build not supported" box that blocks startup on 24H2+

        # Switch scripts, desktop shortcuts and the logon watchdog
        $sw = Join-Path $dir 'Switch-Shell.ps1'
        Set-Content $sw $script:SwitchScript -Encoding UTF8
        $ps = "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe"
        $desk = [Environment]::GetFolderPath('CommonDesktopDirectory')
        foreach ($s in @(@{ N = 'Windows 7 shell'; A = '7' }, @{ N = 'Windows 11 shell'; A = '11' })) {
            $lnk = Join-Path $desk "$($s.N).lnk"
            if (-not (Test-Path $lnk)) { Add-CreatedPath $m $lnk }
            New-Shortcut $lnk $ps "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$sw`" -To $($s.A)"
            Set-LnkRunAsAdmin $lnk
        }
        $tg = Join-Path $dir 'Taskbar-Glass.ps1'
        Set-Content $tg $script:TaskbarGlassScript -Encoding UTF8
        $user = (Get-CimInstance Win32_ComputerSystem).UserName
        Register-ScheduledTask -TaskName 'Win7ify Taskbar Glass' -Force `
            -Action (New-ScheduledTaskAction -Execute $ps -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$tg`"") `
            -Trigger (New-ScheduledTaskTrigger -AtLogOn -User $user) `
            -Principal (New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited) `
            -Settings (New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew) | Out-Null
        Unregister-ScheduledTask -TaskName 'Win7ify Shell Watchdog' -Confirm:$false -ErrorAction SilentlyContinue
        Register-ScheduledTask -TaskName 'Win7ify Shell' -Force `
            -Action (New-ScheduledTaskAction -Execute $ps -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$sw`" -To logon") `
            -Trigger (New-ScheduledTaskTrigger -AtLogOn -User $user) `
            -Principal (New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Highest) | Out-Null
        Write-Ok 'shortcuts "Windows 7 shell" / "Windows 11 shell" on the desktop, logon watchdog registered'

        # Live test: start the Win7 shell as the signed-in user; keep it only if the taskbar comes up.
        Write-Step 'starting the Windows 7 taskbar (automatic fallback in 25 s if it fails)'
        # The Shell value is left alone: 25H2 ignores the per-user ones and explorer7 refuses to start as the
        # machine-wide Shell. The 'Win7ify Shell' logon task swaps the shell instead (ShellMode 7/11).
        Set-Reg $m 'HKCU:\Software\Win7ify' 'ShellMode' '7' 'String'
        Restart-UserShell $exe
        if (Test-Win7Taskbar $exe 25) {
            Write-Ok 'Windows 7 taskbar and Start menu are running'
            Start-ScheduledTask -TaskName 'Win7ify Taskbar Glass'
            Write-Ok 'frosted glass on the taskbar'
        } else {
            Write-Warn2 'Windows 7 taskbar did not appear, switching back to the Windows 11 shell'
            $running = @(Get-Process explorer -ErrorAction SilentlyContinue | ForEach-Object { $_.Path })
            Write-Warn2 "explorer processes: $($running -join ', ')"
            Get-WinEvent -FilterHashtable @{ LogName = 'Application'; Id = 1000, 1001, 1026; StartTime = (Get-Date).AddMinutes(-2) } -ErrorAction SilentlyContinue |
                Where-Object Message -match 'explorer' | Select-Object -First 3 | ForEach-Object { Write-Warn2 ("event {0}: {1}" -f $_.Id, ($_.Message -replace '\s+', ' ')) }
            Unregister-ScheduledTask -TaskName 'Win7ify Shell' -Confirm:$false -ErrorAction SilentlyContinue
            Undo-Module $m
            Restart-UserShell "$env:WINDIR\explorer.exe"
            throw 'explorer7 failed to start on this build; the Windows 11 shell was restored'
        }
    }
    Undo = {
        Unregister-ScheduledTask -TaskName 'Win7ify Shell Watchdog' -Confirm:$false -ErrorAction SilentlyContinue
        Unregister-ScheduledTask -TaskName 'Win7ify Shell' -Confirm:$false -ErrorAction SilentlyContinue
        Stop-ScheduledTask -TaskName 'Win7ify Taskbar Glass' -ErrorAction SilentlyContinue
        Unregister-ScheduledTask -TaskName 'Win7ify Taskbar Glass' -Confirm:$false -ErrorAction SilentlyContinue
        Undo-Module 'Shell'
        Restart-UserShell "$env:WINDIR\explorer.exe"
        Unregister-ScheduledTask -TaskName 'Win7ify RunAsUser' -Confirm:$false -ErrorAction SilentlyContinue
        Write-Ok 'Windows 11 shell restored'
    }
}
