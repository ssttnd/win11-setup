# Shared helpers for Win7ify modules. Windows PowerShell 5.1 compatible.

$script:StateDir    = Join-Path $env:ProgramData 'Win7ify'
$script:JournalPath = Join-Path $script:StateDir 'journal.json'
New-Item -ItemType Directory -Path $script:StateDir -Force | Out-Null

function Write-Step([string]$Text) { Write-Host "==> $Text" -ForegroundColor Cyan }
function Write-Ok([string]$Text)   { Write-Host "    ok: $Text" -ForegroundColor Green }
function Write-Warn2([string]$Text){ Write-Host "    warn: $Text" -ForegroundColor Yellow }

function Get-Journal {
    if (Test-Path $script:JournalPath) {
        $raw = Get-Content $script:JournalPath -Raw
        if ($raw) { return @(ConvertFrom-Json $raw) }
    }
    return @()
}

function Add-JournalEntry($Entry) {
    $j = @(Get-Journal) + $Entry
    ConvertTo-Json -InputObject $j -Depth 5 | Set-Content $script:JournalPath -Encoding UTF8
}

# Converts 'HKCU:\...' to a path the registry provider accepts and creates the key.
function Ensure-Key([string]$Path) {
    if (-not (Test-Path $Path)) { New-Item -Path $Path -Force | Out-Null; return $false }
    return $true
}

# Sets a registry value and records the previous state in the journal so Undo can restore it.
# Module = owning module name; Name '' or '(default)' = the key's default value.
function Set-Reg {
    param(
        [Parameter(Mandatory)] [string]$Module,
        [Parameter(Mandatory)] [string]$Path,
        [Parameter(Mandatory)] [AllowEmptyString()] [string]$Name,
        [Parameter(Mandatory)] [AllowEmptyString()] $Value,
        [ValidateSet('DWord','QWord','String','ExpandString','Binary','MultiString')] [string]$Type = 'DWord'
    )
    if ($Name -eq '(default)') { $Name = '' }
    $keyExisted = Ensure-Key $Path
    $prev = $null; $prevType = $null; $existed = $false
    try {
        $item = Get-Item -LiteralPath $Path
        if ($item.GetValueNames() -contains $Name) {
            $existed  = $true
            $prev     = $item.GetValue($Name, $null, 'DoNotExpandEnvironmentNames')
            $prevType = $item.GetValueKind($Name).ToString()
        }
    } catch {}
    # Skip journaling if this module already recorded this value (keeps the ORIGINAL state on re-runs).
    $already = Get-Journal | Where-Object { $_.Kind -eq 'reg' -and $_.Path -eq $Path -and $_.Name -eq $Name }
    if (-not $already) {
        Add-JournalEntry ([pscustomobject]@{
            Kind='reg'; Module=$Module; Path=$Path; Name=$Name
            Existed=$existed; Value=$prev; Type=$prevType; KeyExisted=$keyExisted
        })
    }
    New-ItemProperty -LiteralPath $Path -Name $Name -Value $Value -PropertyType $Type -Force | Out-Null
}

# Restores every registry value a module changed, newest first, then drops those journal entries.
function Undo-Module([string]$Module) {
    $all = @(Get-Journal)
    $mine = @($all | Where-Object { $_.Module -eq $Module })
    [array]::Reverse($mine)
    foreach ($e in $mine) {
        if ($e.Kind -ne 'reg') { continue }
        try {
            if ($e.Existed) {
                New-ItemProperty -LiteralPath $e.Path -Name $e.Name -Value $e.Value -PropertyType $e.Type -Force | Out-Null
            } elseif (Test-Path $e.Path) {
                Remove-ItemProperty -LiteralPath $e.Path -Name $e.Name -ErrorAction SilentlyContinue
                if (-not $e.KeyExisted -and -not (Get-Item $e.Path).GetValueNames().Count -and -not (Get-ChildItem $e.Path)) {
                    Remove-Item $e.Path -Force -ErrorAction SilentlyContinue
                }
            }
        } catch { Write-Warn2 "could not restore $($e.Path)\$($e.Name): $_" }
    }
    $rest = @($all | Where-Object { $_.Module -ne $Module })
    ConvertTo-Json -InputObject $rest -Depth 5 | Set-Content $script:JournalPath -Encoding UTF8
}

# Finds installed programs by DisplayName (wildcard) in both 64- and 32-bit uninstall keys, machine and user.
function Get-InstalledProgram([string]$Like) {
    $roots = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall',
             'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall',
             'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'
    foreach ($r in $roots) {
        if (Test-Path $r) {
            Get-ChildItem $r | ForEach-Object { Get-ItemProperty $_.PSPath } |
                Where-Object { $_.DisplayName -like $Like }
        }
    }
}

function Restart-Explorer {
    Get-Process explorer -ErrorAction SilentlyContinue | Stop-Process -Force
    Start-Sleep -Seconds 2
    if (-not (Get-Process explorer -ErrorAction SilentlyContinue)) { Start-Process explorer.exe }
}
