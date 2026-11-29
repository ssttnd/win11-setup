# Minimal AML scanner: OperationRegions + Field layouts that contain fan-related names.
param([string]$Path = 'C:\Users\qqstee\Win7Tools\ec\dsdt.aml')
$b = [IO.File]::ReadAllBytes($Path)
function PkgLen([int]$i) {
    $lead = $b[$i]; $n = ($lead -shr 6) -band 3
    if ($n -eq 0) { return @(($lead -band 0x3F), 1) }
    $len = $lead -band 0x0F
    for ($k = 1; $k -le $n; $k++) { $len = $len -bor ([int]$b[$i + $k] -shl (4 + 8 * ($k - 1))) }
    return @($len, ($n + 1))
}
function IsLead([byte]$c) { return (($c -ge 0x41 -and $c -le 0x5A) -or $c -eq 0x5F) }
function NameStr([int]$i) {
    $s = ''
    while ($b[$i] -eq 0x5C -or $b[$i] -eq 0x5E) { $s += [char]$b[$i]; $i++ }
    if ($b[$i] -eq 0x2E) { return @(($s + [Text.Encoding]::ASCII.GetString($b, $i + 1, 4) + '.' + [Text.Encoding]::ASCII.GetString($b, $i + 5, 4)), ($i + 9)) }
    if ($b[$i] -eq 0x2F) {
        $c = $b[$i + 1]; $parts = @()
        for ($k = 0; $k -lt $c; $k++) { $parts += [Text.Encoding]::ASCII.GetString($b, $i + 2 + 4 * $k, 4) }
        return @(($s + ($parts -join '.')), ($i + 2 + 4 * $c))
    }
    if ($b[$i] -eq 0x00) { return @($s, ($i + 1)) }
    return @(($s + [Text.Encoding]::ASCII.GetString($b, $i, 4)), ($i + 4))
}
function Short($n) { return (($n -split '\.')[-1]).TrimStart('\', '^') }

$regions = @{}
for ($i = 0; $i -lt $b.Length - 8; $i++) {
    if ($b[$i] -ne 0x5B -or $b[$i + 1] -ne 0x80) { continue }
    try {
        $r = NameStr ($i + 2); $space = $b[$r[1]]; $o = $r[1] + 1; $op = $b[$o]
        $val = '(expr)'
        if ($op -eq 0x0C) { $val = '0x{0:X}' -f [BitConverter]::ToUInt32($b, $o + 1) }
        elseif ($op -eq 0x0B) { $val = '0x{0:X}' -f [BitConverter]::ToUInt16($b, $o + 1) }
        elseif ($op -eq 0x0A) { $val = '0x{0:X}' -f $b[$o + 1] }
        $regions[(Short $r[0])] = "space=$space off=$val"
    } catch {}
}
for ($i = 0; $i -lt $b.Length - 8; $i++) {
    if ($b[$i] -ne 0x5B -or $b[$i + 1] -ne 0x81) { continue }
    $out = New-Object System.Collections.Generic.List[string]
    try {
        $pl = PkgLen ($i + 2); $end = $i + 2 + $pl[0]
        $r = NameStr ($i + 2 + $pl[1]); $rn = Short $r[0]
        $out.Add(('== Field {0} [{1}] @0x{2:X}' -f $r[0], $regions[$rn], $i))
        $j = $r[1] + 1; $bit = 0
        while ($j -lt $end) {
            $c = $b[$j]
            if ($c -eq 0x00) { $p = PkgLen ($j + 1); $bit += $p[0]; $j += 1 + $p[1] }
            elseif ($c -eq 0x01) { $j += 3 }
            elseif ($c -eq 0x03) { $j += 4 }
            elseif (IsLead $c) {
                $nm = [Text.Encoding]::ASCII.GetString($b, $j, 4); $p = PkgLen ($j + 4)
                $out.Add(('{0}  byte 0x{1:X2} bit {2} size {3}' -f $nm, [int][math]::Floor($bit / 8), ($bit % 8), $p[0]))
                $bit += $p[0]; $j += 4 + $p[1]
            }
            else { break }
        }
    } catch { continue }
    if (($out -join ' ') -match 'FAN|FN[0-9A-Z]|RPM|PWM') { $out }
}
