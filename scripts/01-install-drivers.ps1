param([string]$Log)
Start-Transcript -Path $Log -Force | Out-Null
try {
    $sm = New-Object -ComObject Microsoft.Update.ServiceManager
    $sm.ClientApplicationID = 'DriverInstall'
    # Ensure Microsoft Update service registered (broader driver catalog)
    try { $sm.AddService2('7971f918-a847-4430-9279-4a52d1efe18d', 7, '') | Out-Null } catch {}

    for ($round = 1; $round -le 3; $round++) {
        Write-Output "=== Round $round : searching for drivers ==="
        $session = New-Object -ComObject Microsoft.Update.Session
        $searcher = $session.CreateUpdateSearcher()
        $searcher.ServiceID = '7971f918-a847-4430-9279-4a52d1efe18d'
        $searcher.SearchScope = 1
        $searcher.ServerSelection = 3
        $res = $searcher.Search("IsInstalled=0 and Type='Driver' and IsHidden=0")
        Write-Output "Found $($res.Updates.Count) driver update(s)"
        if ($res.Updates.Count -eq 0) { break }
        $coll = New-Object -ComObject Microsoft.Update.UpdateColl
        foreach ($u in $res.Updates) {
            Write-Output ("  - {0} | {1} | {2}" -f $u.Title, $u.DriverClass, $u.DriverVerDate)
            if (-not $u.EulaAccepted) { $u.AcceptEula() }
            $coll.Add($u) | Out-Null
        }
        $dl = $session.CreateUpdateDownloader(); $dl.Updates = $coll
        Write-Output "Downloading..."; $d = $dl.Download(); Write-Output "Download result: $($d.ResultCode)"
        $inst = $session.CreateUpdateInstaller(); $inst.Updates = $coll
        Write-Output "Installing..."; $r = $inst.Install()
        Write-Output "Install result: $($r.ResultCode)  RebootRequired: $($r.RebootRequired)"
        for ($i = 0; $i -lt $coll.Count; $i++) {
            Write-Output ("  [{0}] {1}" -f $r.GetUpdateResult($i).ResultCode, $coll.Item($i).Title)
        }
        pnputil /scan-devices | Out-Null
    }
} catch { Write-Output "ERROR: $_" }
Write-Output "DONE"
Stop-Transcript | Out-Null
