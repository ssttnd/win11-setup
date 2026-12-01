#Requires -Version 5.1
#Requires -RunAsAdministrator
[CmdletBinding(SupportsShouldProcess)]
param([switch] $Undo)

$ErrorActionPreference = 'Stop'
$key = 'HKLM:\SOFTWARE\Windhawk\Engine\Mods\titlebar-for-everyone'
$exe = 'ChatGPT.exe'
if (-not (Test-Path -LiteralPath $key)) {
    throw 'Install Titlebar For Everyone in Windhawk first.'
}

$mod = Get-ItemProperty -LiteralPath $key
if (-not $Undo -and $mod.Disabled -ne 0) {
    throw 'Enable Titlebar For Everyone in Windhawk first.'
}
if (-not $Undo -and ($mod.Exclude -split '\|' -contains $exe -or $mod.ExcludeCustom -split '\|' -contains $exe)) {
    throw 'Remove ChatGPT.exe from the exclusion list for Titlebar For Everyone first.'
}

foreach ($name in 'IncludeCustom', 'Include') {
    $old = [string] $mod.$name
    $entries = @($old -split '\|' | Where-Object { $_ })
    if ($Undo) {
        $entries = @($entries | Where-Object { $_ -ine $exe })
    } elseif ($entries -notcontains $exe) {
        $entries += $exe
    }

    $value = $entries -join '|'
    if ($value -cne $old -and $PSCmdlet.ShouldProcess($key, "Update $name for $exe")) {
        Set-ItemProperty -LiteralPath $key -Name $name -Value $value -Type String
    }
}
Write-Output 'Close ChatGPT completely and reopen it to apply the change.'
