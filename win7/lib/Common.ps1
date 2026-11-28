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
        # Windows PowerShell 5.1 returns a JSON array as ONE object; enumerate it so callers get entries.
        if ($raw -and $raw.Trim() -ne '[]') { return @((ConvertFrom-Json $raw) | ForEach-Object { $_ } | Where-Object { $_ -and $_.PSObject.Properties['Kind'] }) }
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

# Opens (creating if needed) a key given as 'HKCU:\...' / 'HKLM:\...' through the .NET API.
# The .NET API is used because New-ItemProperty on PowerShell 5.1 rejects '' (the default value).
function Open-RegKey([string]$Path, [switch]$Create) {
    if ($Path -notmatch '^(HKCU|HKLM|HKCR|HKU):\\?(.*)$') { throw "unsupported registry path $Path" }
    $hive = switch ($Matches[1]) {
        'HKCU' { [Microsoft.Win32.Registry]::CurrentUser }
        'HKLM' { [Microsoft.Win32.Registry]::LocalMachine }
        'HKCR' { [Microsoft.Win32.Registry]::ClassesRoot }
        'HKU'  { [Microsoft.Win32.Registry]::Users }
    }
    $sub = $Matches[2].TrimEnd('\')
    if ($Create) { return $hive.CreateSubKey($sub, $true) }
    return $hive.OpenSubKey($sub, $true)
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
    $keyExisted = [bool](Test-Path -LiteralPath $Path)
    $key = Open-RegKey $Path -Create
    try {
        $prev = $null; $prevType = $null; $existed = $false
        if ($key.GetValueNames() -contains $Name) {
            $existed  = $true
            $prev     = $key.GetValue($Name, $null, 'DoNotExpandEnvironmentNames')
            $prevType = $key.GetValueKind($Name).ToString()
        }
        # Keep the ORIGINAL state on re-runs: journal each value only once.
        $already = Get-Journal | Where-Object { $_.Kind -eq 'reg' -and $_.Path -eq $Path -and $_.Name -eq $Name }
        if (-not $already) {
            Add-JournalEntry ([pscustomobject]@{
                Kind='reg'; Module=$Module; Path=$Path; Name=$Name
                Existed=$existed; Value=$prev; Type=$prevType; KeyExisted=$keyExisted
            })
        }
        if ($Type -eq 'DWord') { $Value = [int]$Value }
        if ($Type -eq 'QWord') { $Value = [long]$Value }
        $key.SetValue($Name, $Value, [Microsoft.Win32.RegistryValueKind]$Type)
    } finally { $key.Close() }
}

# Restores every registry value a module changed, newest first, then drops those journal entries.
function Undo-Module([string]$Module) {
    $all = @(Get-Journal)
    $mine = @($all | Where-Object { $_.Module -eq $Module })
    [array]::Reverse($mine)
    foreach ($e in $mine) {
        if ($e.Kind -ne 'reg') { continue }
        try {
            $key = Open-RegKey $e.Path
            if ($key) {
                try {
                    if ($e.Existed) {
                        $v = $e.Value
                        if ($e.Type -eq 'DWord') { $v = [int]$v } elseif ($e.Type -eq 'QWord') { $v = [long]$v }
                        elseif ($e.Type -eq 'MultiString') { $v = [string[]]@($v) } elseif ($e.Type -eq 'Binary') { $v = [byte[]]@($v) }
                        $key.SetValue($e.Name, $v, [Microsoft.Win32.RegistryValueKind]$e.Type)
                    } else {
                        $key.DeleteValue($e.Name, $false)
                    }
                    $empty = ($key.ValueCount -eq 0 -and $key.SubKeyCount -eq 0)
                } finally { $key.Close() }
                if (-not $e.Existed -and -not $e.KeyExisted -and $empty) { Remove-Item -LiteralPath $e.Path -Force -ErrorAction SilentlyContinue }
            }
        } catch { Write-Warn2 "could not restore $($e.Path)\$($e.Name): $_" }
    }
    foreach ($e in @($mine | Where-Object { $_.Kind -eq 'path' })) {
        if (Test-Path $e.Path) { Remove-Item $e.Path -Recurse -Force -ErrorAction SilentlyContinue }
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
                Where-Object { $_.PSObject.Properties['DisplayName'] -and $_.DisplayName -like $Like }
        }
    }
}

function Restart-Explorer {
    Get-Process explorer -ErrorAction SilentlyContinue | Stop-Process -Force
    Start-Sleep -Seconds 2
    if (-not (Get-Process explorer -ErrorAction SilentlyContinue)) { Start-Process explorer.exe }
}

# Returns the path of a file/folder extracted by the Extract module, preferring the x64 payload.
# Returns $null when it is missing. -Arch forces one architecture.
function Get-Payload([string]$Rel, [ValidateSet('any','x64','x86')][string]$Arch = 'any') {
    $order = switch ($Arch) { 'x64' { @('x64') } 'x86' { @('x86') } default { @('x64','x86') } }
    foreach ($a in $order) {
        $p = Join-Path $script:StateDir "payload\$a\$Rel"
        if (Test-Path $p) { return $p }
    }
    return $null
}

function Get-PayloadLang {
    foreach ($a in 'x64','x86') {
        $j = Join-Path $script:StateDir "payload\$a\payload.json"
        if (Test-Path $j) { return (Get-Content $j -Raw | ConvertFrom-Json).Lang }
    }
    return 'en-US'
}

function Assert-Payload {
    if (-not (Get-Payload 'payload.json')) { throw 'No Windows 7 payload yet: run the Extract module with -Win7Iso first.' }
}

# Records a file or folder this tool created, so Undo can delete it.
function Add-CreatedPath([string]$Module, [string]$Path) {
    Add-JournalEntry ([pscustomobject]@{ Kind='path'; Module=$Module; Path=$Path })
}

function Remove-CreatedPaths([string]$Module) {
    foreach ($e in @(Get-Journal | Where-Object { $_.Module -eq $Module -and $_.Kind -eq 'path' })) {
        if (Test-Path $e.Path) { Remove-Item $e.Path -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

function New-Shortcut([string]$Lnk, [string]$Target, [string]$Arguments = '', [string]$WorkDir = '') {
    New-Item -ItemType Directory -Path (Split-Path $Lnk) -Force | Out-Null
    $sh = New-Object -ComObject WScript.Shell
    $s = $sh.CreateShortcut($Lnk)
    $s.TargetPath = $Target
    if ($Arguments) { $s.Arguments = $Arguments }
    $s.WorkingDirectory = if ($WorkDir) { $WorkDir } else { Split-Path $Target }
    $s.Save()
}

Add-Type -Namespace Win7ify -Name Native -MemberDefinition @'
[DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
public static extern bool SystemParametersInfo(uint action, uint uParam, string vParam, uint winIni);
'@ -ErrorAction SilentlyContinue

# Downloads a pinned release file into %ProgramData%\Win7ify\downloads and checks its SHA-256.
# With no pinned hash it only logs the hash (to pin it in the module afterwards).
function Get-Download([string]$Url, [string]$Sha256) {
    $dir = Join-Path $script:StateDir 'downloads'
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $file = Join-Path $dir ([IO.Path]::GetFileName(([uri]$Url).AbsolutePath))
    if (-not (Test-Path $file)) {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $old = $ProgressPreference; $ProgressPreference = 'SilentlyContinue'
        try { Invoke-WebRequest -Uri $Url -OutFile $file -UseBasicParsing } finally { $ProgressPreference = $old }
    }
    $hash = (Get-FileHash $file -Algorithm SHA256).Hash
    if ($Sha256) {
        if ($hash -ne $Sha256.ToUpper()) { Remove-Item $file -Force; throw "SHA-256 mismatch for $Url (got $hash)" }
        Write-Ok "downloaded $([IO.Path]::GetFileName($file)) (SHA-256 verified)"
    } else {
        Write-Warn2 "downloaded $([IO.Path]::GetFileName($file)) without a pinned hash: $hash"
    }
    return $file
}
