param([string]$Log)
Start-Transcript -Path $Log -Force | Out-Null

$apps = 'AcerIncorporated.AcerPurifiedVoiceConsoleR','AppUp.IntelGraphicsExperience','DTSInc.DTSXUltra',
        'RealtekSemiconductorCorp.RealtekAudioControl','ULICTekInc.AcerSense5.0','RivetNetworks.KillerControlCenter'
foreach ($a in $apps) {
    Get-AppxPackage -AllUsers -Name $a | ForEach-Object {
        try { Remove-AppxPackage -Package $_.PackageFullName -AllUsers -ErrorAction Stop; "Removed app: $a" } catch { "FAILED app $a : $_" }
    }
    Get-AppxProvisionedPackage -Online | Where-Object DisplayName -eq $a | ForEach-Object {
        try { Remove-AppxProvisionedPackage -Online -PackageName $_.PackageName -ErrorAction Stop | Out-Null; "Deprovisioned: $a" } catch { "FAILED deprov $a : $_" }
    }
}

# Background services of the removed apps / telemetry (disabled, not deleted -> reversible)
$svcs = 'Killer Analytics Service','Killer Network Service','KNDBWM','KAPSService',
        'AcerCCAgentSvis','AcerDIAgentSvis','igccservice'
# NOTE: ASMSvc and AcerQAAgentSvis are KEPT - they handle Fn+F (Acer operating modes: Silent/Normal/Performance/Turbo).
foreach ($s in $svcs) {
    $o = Get-Service -Name $s -ErrorAction SilentlyContinue
    if ($o) { Stop-Service -Name $s -Force -ErrorAction SilentlyContinue; Set-Service -Name $s -StartupType Disabled; "Disabled service: $s" }
}

# Stop Windows from auto-installing manufacturer companion apps again
$k1 = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Device Metadata'
New-Item $k1 -Force | Out-Null; Set-ItemProperty $k1 -Name PreventDeviceMetadataFromNetwork -Value 1 -Type DWord
$k2 = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Device Metadata'
New-Item $k2 -Force | Out-Null; Set-ItemProperty $k2 -Name PreventDeviceMetadataFromNetwork -Value 1 -Type DWord
"Manufacturer app auto-install: off"
"DONE"
Stop-Transcript | Out-Null
