# Windows Aero cursor scheme from the genuine Win7 cursor files.
$script:Win7Cursors = [ordered]@{
    Arrow       = 'aero_arrow.cur'
    Help        = 'aero_helpsel.cur'
    AppStarting = 'aero_working.ani'
    Wait        = 'aero_busy.ani'
    NWPen       = 'aero_pen.cur'
    No          = 'aero_unavail.cur'
    SizeNS      = 'aero_ns.cur'
    SizeWE      = 'aero_ew.cur'
    SizeNWSE    = 'aero_nwse.cur'
    SizeNESW    = 'aero_nesw.cur'
    SizeAll     = 'aero_move.cur'
    UpArrow     = 'aero_up.cur'
    Hand        = 'aero_link.cur'
    Crosshair   = ''
    IBeam       = ''
}

@{
    Name  = 'Cursors'
    Apply = {
        Assert-Payload
        $m = 'Cursors'
        $src = Get-Payload 'Windows\Cursors'
        $dst = Join-Path $env:WINDIR 'Cursors\Windows 7'
        if (-not (Test-Path $dst)) { Add-CreatedPath $m $dst }
        & robocopy.exe $src $dst 'aero_*' /R:1 /W:1 /NFL /NDL /NJH /NJS /NP | Out-Null

        $k = 'HKCU:\Control Panel\Cursors'
        Set-Reg $m $k '' 'Windows Aero' 'String'
        Set-Reg $m $k 'Scheme Source' 2
        $list = @()
        foreach ($name in $script:Win7Cursors.Keys) {
            $f = $script:Win7Cursors[$name]
            $v = if ($f) { Join-Path $dst $f } else { '' }
            Set-Reg $m $k $name $v 'ExpandString'
            $list += $v
        }
        Set-Reg $m 'HKCU:\Control Panel\Cursors\Schemes' 'Windows 7 Aero' ($list -join ',') 'ExpandString'
        [Win7ify.Native]::SystemParametersInfo(0x57, 0, $null, 3) | Out-Null   # SPI_SETCURSORS
        Write-Ok 'Windows Aero cursors applied'
    }
    Undo = {
        Undo-Module 'Cursors'
        [Win7ify.Native]::SystemParametersInfo(0x57, 0, $null, 3) | Out-Null
        Write-Ok 'cursors restored'
    }
}
