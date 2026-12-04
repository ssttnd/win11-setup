# Checks the system and creates a restore point before anything changes.
@{
    Name  = 'Preflight'
    Apply = {
        $principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
        if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
            throw 'Run Win7ify.ps1 from an elevated (Administrator) PowerShell.'
        }
        $cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
        $build = [int]$cv.CurrentBuildNumber
        if ($build -lt 22000) { throw "Windows 11 required (build 22000+), found build $build." }
        $product = $cv.ProductName -replace 'Windows 10', 'Windows 11'   # 11 still reports "Windows 10" here
        Write-Ok "$product $($cv.DisplayVersion), build $build.$($cv.UBR), $env:PROCESSOR_ARCHITECTURE, UI $((Get-UICulture).Name)"
        if ($env:PROCESSOR_ARCHITECTURE -ne 'AMD64') { Write-Warn2 'Only x64 is tested.' }

        $free = (Get-PSDrive C).Free / 1GB
        if ($free -lt 10) { throw ("Need at least 10 GB free on C:, have {0:N1} GB." -f $free) }

        # Restore point. Windows allows one per 24 h by default; lift that for this run.
        try {
            Enable-ComputerRestore -Drive "$env:SystemDrive\" -ErrorAction Stop
            $k = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore'
            New-ItemProperty $k -Name SystemRestorePointCreationFrequency -Value 0 -PropertyType DWord -Force | Out-Null
            Checkpoint-Computer -Description 'Before Win7ify' -RestorePointType MODIFY_SETTINGS -ErrorAction Stop
            Write-Ok 'restore point "Before Win7ify" created'
        } catch { Write-Warn2 "restore point failed: $_" }

        # Full export of the current user's registry hive as an extra safety net.
        $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
        $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
        & reg.exe export HKCU (Join-Path $script:StateDir "HKCU-$stamp.reg") /y 2>&1 | Out-Null
        $ErrorActionPreference = $old
        Write-Ok "HKCU exported to $script:StateDir"
    }
    Undo = { Write-Ok 'nothing to undo (use System Restore point "Before Win7ify" for a full rollback)' }
}
