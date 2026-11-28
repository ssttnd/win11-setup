param([string]$Out)
# READ-ONLY probe of Acer gaming WMI (no Set* calls)
$r = @()
try {
    $inst = Get-CimInstance -Namespace root\wmi -ClassName AcerGamingFunction -ErrorAction Stop | Select-Object -First 1
    $r += "Instance: $($inst.InstanceName)"
    foreach ($id in 0x0A, 0x0B) {
        $o = Invoke-CimMethod -InputObject $inst -MethodName GetGamingMiscSetting -Arguments @{ gmInput = [uint32]$id }
        $r += ("GetGamingMiscSetting(0x{0:X2}) = 0x{1:X16}" -f $id, [uint64]$o.gmOutput)
    }
    foreach ($id in 0, 1) {
        $o = Invoke-CimMethod -InputObject $inst -MethodName GetGamingProfile -Arguments @{ gmInput = [uint32]$id }
        $r += ("GetGamingProfile({0}) = 0x{1:X16}" -f $id, [uint64]$o.gmOutput)
    }
    $o = Invoke-CimMethod -InputObject $inst -MethodName GetGamingFanBehavior -Arguments @{ gmInput = [uint32]0 }
    $r += ("GetGamingFanBehavior(0) = 0x{0:X16}" -f [uint64]$o.gmOutput)
} catch { $r += "ERROR: $_" }
$r | Set-Content -Path $Out -Encoding utf8
