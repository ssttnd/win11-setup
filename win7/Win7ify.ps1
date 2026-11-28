<#
.SYNOPSIS
  Transforms Windows 11 to look and behave like Windows 7. Phase 1: preflight, cleanup, debloat, Explorer defaults.

.EXAMPLE
  .\Win7ify.ps1 -Log C:\win7ify.log                 # run every module
  .\Win7ify.ps1 -Only Debloat,ExplorerBasics         # run selected modules
  .\Win7ify.ps1 -Skip Cleanup
  .\Win7ify.ps1 -Undo                                # roll back every module, newest first
  .\Win7ify.ps1 -Undo -Only ExplorerBasics
#>
[CmdletBinding()]
param(
    [string[]] $Win7Iso,          # one or more Windows 7 SP1 ISOs (x64 needed for the shell; x86 is fine for sounds, cursors, wallpapers, apps)
    [string[]] $Only,
    [string[]] $Skip,
    [switch]   $Undo,
    [string]   $Log
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2

if ($Log) { Start-Transcript -Path $Log -Append -Force | Out-Null }
try {
    . (Join-Path $PSScriptRoot 'lib\Common.ps1')

    $modules = Get-ChildItem (Join-Path $PSScriptRoot 'modules') -Filter '*.ps1' | Sort-Object Name | ForEach-Object { . $_.FullName }
    if ($Only) { $modules = @($modules | Where-Object { $Only -contains $_.Name }) }
    if ($Skip) { $modules = @($modules | Where-Object { $Skip -notcontains $_.Name }) }
    if ($Undo) { $modules = @($modules); [array]::Reverse($modules) }

    $failed = @()
    foreach ($mod in $modules) {
        Write-Step ("{0} {1}" -f ($(if ($Undo) { 'Undo' } else { 'Apply' })), $mod.Name)
        try {
            if ($Undo) { & $mod.Undo } else { & $mod.Apply }
        } catch {
            Write-Warn2 "$($mod.Name) failed: $_"
            $failed += $mod.Name
            if ($mod.Name -eq 'Preflight' -and -not $Undo) { throw 'Preflight failed, nothing else was changed.' }
        }
    }
    if ($failed) { Write-Warn2 ("finished with failures: " + ($failed -join ', ')) }
    else { Write-Step 'Done. Sign out and back in for every change to apply.' }
} finally {
    if ($Log) { Stop-Transcript | Out-Null }
}
