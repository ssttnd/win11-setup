param([string]$Log)
Start-Transcript -Path $Log -Force | Out-Null
$BAL = '381b4222-f694-41f0-9685-ff5bb260df2e'
$plans = @(
  @{ Guid='a1c3e0f1-0001-4000-8000-00000000a001'; Name='Quiet';       Desc='Turbo off, efficiency-biased: cool and silent';   Boost=0; EPP=70 },
  @{ Guid='a1c3e0f1-0002-4000-8000-00000000a002'; Name='Balanced+';   Desc='Efficient turbo: everyday use';                   Boost=4; EPP=40 },
  @{ Guid='a1c3e0f1-0003-4000-8000-00000000a003'; Name='Performance'; Desc='Aggressive turbo, max performance (loud)';        Boost=2; EPP=0  }
)
# Make the turbo setting visible in Control Panel > Power Options > Advanced
powercfg -attributes SUB_PROCESSOR PERFBOOSTMODE -ATTRIB_HIDE
powercfg -attributes SUB_PROCESSOR PERFEPP -ATTRIB_HIDE
# Reset the Windows power-mode overlay first (it would otherwise override EPP on the active plan)
powercfg /overlaysetactive 00000000-0000-0000-0000-000000000000
foreach ($p in $plans) {
  powercfg -delete $p.Guid 2>$null | Out-Null
  powercfg -duplicatescheme $BAL $p.Guid | Out-Null
  powercfg -changename $p.Guid $p.Name $p.Desc
  foreach ($m in '-setacvalueindex','-setdcvalueindex') {
    powercfg $m $p.Guid SUB_PROCESSOR PERFBOOSTMODE $p.Boost
    powercfg $m $p.Guid SUB_PROCESSOR PERFEPP $p.EPP
    powercfg $m $p.Guid SUB_PROCESSOR PERFEPP1 $p.EPP
  }
  "Created plan: $($p.Name)"
}
powercfg /setactive $plans[1].Guid
powercfg /list
"DONE"
Stop-Transcript | Out-Null
