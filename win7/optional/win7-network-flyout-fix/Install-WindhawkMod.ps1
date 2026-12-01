#Requires -Version 5.1
<#
.SYNOPSIS
    Compiles a local Windhawk mod (.wh.cpp) the same way Windhawk's "Compile Mod"
    button does and installs it, without opening the Windhawk editor.

.DESCRIPTION
    - Compiler flags are taken from Windhawk 1.7.x (extensions/windhawk compileModInternal).
    - Installs as a local mod "local@<id>":
        source -> %ProgramData%\Windhawk\ModsSource\local@<id>.wh.cpp
        dll    -> %ProgramData%\Windhawk\Engine\Mods\64\local@<id>_<version>_<random>.dll
        config -> HKLM\SOFTWARE\Windhawk\Engine\Mods\local@<id>
    - Default values of settings that do not exist yet are written to ...\Settings
      (array settings like `excludedPrograms[0..N]` included), like Windhawk does.
    - The running Windhawk engine picks the new version up by itself.

    Run from an elevated PowerShell.

.EXAMPLE
    .\Install-WindhawkMod.ps1 -Source .\firefox-thin-borders.wh.cpp
#>
param(
    [Parameter(Mandatory)] [string] $Source
)

$ErrorActionPreference = 'Stop'

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) { throw 'Run this script from an elevated PowerShell.' }

$whRoot   = Join-Path $env:ProgramFiles 'Windhawk'
$compiler = Join-Path $whRoot 'Compiler'
$clang    = Join-Path $compiler 'bin\clang++.exe'
$engineLib = Get-ChildItem (Join-Path $whRoot 'Engine') -Recurse -Filter windhawk.lib |
    Where-Object { $_.DirectoryName -match '\\64$' } | Select-Object -First 1
if (-not (Test-Path $clang) -or -not $engineLib) { throw "Windhawk compiler/engine not found under $whRoot" }

$Source = (Resolve-Path $Source).Path
$text = [IO.File]::ReadAllText($Source)

function Get-Meta([string]$name) {
    $m = [regex]::Match($text, "(?m)^//\s*@$name\s+(.+?)\s*$")
    if ($m.Success) { $m.Groups[1].Value } else { $null }
}
$id       = Get-Meta 'id'
$version  = Get-Meta 'version'
$include  = ([regex]::Matches($text, '(?m)^//\s*@include\s+(.+?)\s*$') | ForEach-Object { $_.Groups[1].Value }) -join '|'
$arch     = Get-Meta 'architecture'
$libs     = Get-Meta 'compilerOptions'
if (-not $id -or -not $version) { throw 'Mod header needs @id and @version.' }
$modId = "local@$id"

$dataRoot = Join-Path $env:ProgramData 'Windhawk'
$modsDir  = Join-Path $dataRoot 'Engine\Mods\64'
$dllName  = "{0}_{1}_{2}.dll" -f $modId, $version, (Get-Random -Minimum 100000 -Maximum 999999)
$dllPath  = Join-Path $modsDir $dllName
New-Item -ItemType Directory -Force $modsDir | Out-Null

$args = @(
    '-std=c++23', '-O2', '-shared', '-DUNICODE', '-D_UNICODE',
    '-DWINVER=0x0A00', '-D_WIN32_WINNT=0x0A00', '-D_WIN32_IE=0x0A00', '-DNTDDI_VERSION=0x0A000008',
    '-D__USE_MINGW_ANSI_STDIO=0', '-DWH_MOD',
    "-DWH_MOD_ID=L`"$modId`"", "-DWH_MOD_VERSION=L`"$version`"",
    $engineLib.FullName, '-x', 'c++', $Source, '-include', 'windhawk_api.h',
    '-target', 'x86_64-w64-mingw32', '-Wl,--export-all-symbols', '-o', $dllPath
) + (($libs -split '\s+') | Where-Object { $_ })

$quoted = $args | ForEach-Object { if ($_ -match '\s|"') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ } }
$errFile = [IO.Path]::GetTempFileName()
Push-Location $compiler
try {
    $p = Start-Process $clang -ArgumentList $quoted -NoNewWindow -Wait -PassThru -RedirectStandardError $errFile
} finally { Pop-Location }
if ($p.ExitCode -ne 0) { Get-Content $errFile; throw "Compilation failed ($($p.ExitCode))" }
Remove-Item $errFile -ErrorAction SilentlyContinue

# Source copy (what Windhawk's UI shows / edits)
Copy-Item $Source (Join-Path $dataRoot "ModsSource\$modId.wh.cpp") -Force

# Default settings that do not exist yet
$key = "HKLM:\SOFTWARE\Windhawk\Engine\Mods\$modId"
if (-not (Test-Path $key)) { New-Item $key -Force | Out-Null }
$settingsKey = "$key\Settings"
if (-not (Test-Path $settingsKey)) { New-Item $settingsKey -Force | Out-Null }
$existing = @((Get-Item $settingsKey).Property)
$block = [regex]::Match($text, '(?s)// ==WindhawkModSettings==\s*/\*(.*?)\*/').Groups[1].Value
foreach ($m in [regex]::Matches($block, '(?m)^- (\w+):[ \t]*(\S.*)?$')) {
    $name = $m.Groups[1].Value; $value = $m.Groups[2].Value.Trim()
    # YAML-quoted defaults: "" / "text" -> empty / text (not the literal quotes)
    $quotedString = $value -match '^"(.*)"$' -or $value -match "^'(.*)'$"
    if ($quotedString) { $value = $Matches[1] }
    if ($value -ne '' -or $quotedString) {
        if ($existing -contains $name) { continue }
        if ($quotedString) { New-ItemProperty $settingsKey -Name $name -PropertyType String -Value $value | Out-Null }
        elseif ($value -in 'true', 'false') { New-ItemProperty $settingsKey -Name $name -PropertyType DWord -Value ([int]($value -eq 'true')) | Out-Null }
        elseif ($value -match '^-?\d+$') { New-ItemProperty $settingsKey -Name $name -PropertyType DWord -Value ([int]$value) | Out-Null }
        else { New-ItemProperty $settingsKey -Name $name -PropertyType String -Value $value | Out-Null }
    } else {
        # array of strings: following "  - item" lines
        if ($existing | Where-Object { $_ -like "$name``[*" }) { continue }
        $after = $block.Substring($m.Index + $m.Length)
        $items = [regex]::Matches($after, '(?m)\A(?:\r?\n  - (.+?)[ \t]*$)+') | Select-Object -First 1
        $list = [regex]::Matches($after, '(?m)^  - (.+?)[ \t]*$') | ForEach-Object { $_ }
        $i = 0
        foreach ($line in ($after -split "`n")) {
            if ($line -match '^  - (.+?)\s*$') { New-ItemProperty $settingsKey -Name "$name[$i]" -PropertyType String -Value $Matches[1] | Out-Null; $i++ }
            elseif ($line -match '^\s*$') { continue }
            else { break }
        }
    }
}

# Point the engine at the new build
Set-ItemProperty $key -Name LibraryFileName -Value $dllName
Set-ItemProperty $key -Name Version -Value $version
if ($null -eq (Get-ItemProperty $key -Name Disabled -ErrorAction SilentlyContinue)) {
    New-ItemProperty $key -Name Disabled -PropertyType DWord -Value 0 | Out-Null
    New-ItemProperty $key -Name Include -PropertyType String -Value $include | Out-Null
    New-ItemProperty $key -Name Exclude -PropertyType String -Value '' | Out-Null
    New-ItemProperty $key -Name Architecture -PropertyType String -Value $(if ($arch) { $arch } else { '' }) -ErrorAction SilentlyContinue | Out-Null
}
Set-ItemProperty $key -Name SettingsChangeTime -Type DWord -Value ([int]([DateTimeOffset]::UtcNow.ToUnixTimeSeconds() -band 0x7fffffff))

"Installed $modId $version ($dllName)"

