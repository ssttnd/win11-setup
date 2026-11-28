# Removes shell/theme tools that conflict with the Win7 shell: Windhawk (with all mods) and Open-Shell.
function Invoke-Uninstall($Program, [string]$SilentArgs) {
    $cmd = foreach ($n in 'QuietUninstallString','UninstallString') { if ($Program.PSObject.Properties[$n] -and $Program.$n) { $Program.$n; break } }
    if (-not $cmd) { Write-Warn2 "no uninstall command for $($Program.DisplayName)"; return }
    if ($cmd -match '\{[0-9A-Fa-f-]{36}\}' -and $cmd -match 'msiexec') {
        $p = Start-Process msiexec.exe -ArgumentList "/x $($Matches[0]) /qn /norestart" -Wait -PassThru
    } else {
        if ($cmd -match '^"([^"]+)"\s*(.*)$') { $exe = $Matches[1]; $rest = $Matches[2] }
        else { $exe = ($cmd -split ' ')[0]; $rest = ($cmd -split ' ', 2)[1] }
        if (-not $Program.QuietUninstallString) { $rest = "$rest $SilentArgs".Trim() }
        $p = Start-Process $exe -ArgumentList $rest -Wait -PassThru
    }
    Write-Ok "$($Program.DisplayName) uninstaller exit code $($p.ExitCode)"
}

@{
    Name  = 'Cleanup'
    Apply = {
        # Windhawk: stop it, uninstall (NSIS, /S = silent), then remove mods, settings and leftovers.
        # Skipped once Win7ify uses Windhawk itself (Win7 icons via Resource Redirect).
        if (Test-Path "$env:ProgramFiles\Win7ify\Icons") { Write-Ok 'Windhawk is used by Win7ify for icons, kept' }
        else {
        Get-Process windhawk -ErrorAction SilentlyContinue | Stop-Process -Force
        $wh = @(Get-InstalledProgram 'Windhawk*')
        foreach ($p in $wh) { Invoke-Uninstall $p '/S' }
        if (-not $wh) { Write-Ok 'Windhawk not installed' }
        foreach ($d in "$env:ProgramFiles\Windhawk", "$env:ProgramData\Windhawk", "$env:APPDATA\Windhawk", "$env:LOCALAPPDATA\Windhawk") {
            if (Test-Path $d) { Remove-Item $d -Recurse -Force -ErrorAction SilentlyContinue; Write-Ok "removed $d" }
        }
        foreach ($k in 'HKLM:\SOFTWARE\Windhawk', 'HKCU:\SOFTWARE\Windhawk') {
            if (Test-Path $k) { Remove-Item $k -Recurse -Force; Write-Ok "removed $k" }
        }
        }

        # Open-Shell: stop the menu, uninstall (MSI), remove settings.
        Get-Process StartMenu, ClassicExplorerSettings -ErrorAction SilentlyContinue | Stop-Process -Force
        $os = @(Get-InstalledProgram 'Open-Shell*')
        foreach ($p in $os) { Invoke-Uninstall $p '/qn' }
        if (-not $os) { Write-Ok 'Open-Shell not installed' }
        foreach ($k in 'HKCU:\Software\OpenShell', 'HKLM:\SOFTWARE\OpenShell') {
            if (Test-Path $k) { Remove-Item $k -Recurse -Force; Write-Ok "removed $k" }
        }
        if (Test-Path "$env:ProgramFiles\Open-Shell") { Remove-Item "$env:ProgramFiles\Open-Shell" -Recurse -Force -ErrorAction SilentlyContinue }

        # Report other tools that would fight the Win7 shell or theme.
        foreach ($n in 'ExplorerPatcher*', 'Rectify11*', 'UltraUXThemePatcher*') {
            Get-InstalledProgram $n | ForEach-Object { Write-Warn2 "also installed, may conflict: $($_.DisplayName)" }
        }
        Restart-Explorer
    }
    Undo = { Write-Ok 'removed programs are not reinstalled automatically' }
}
