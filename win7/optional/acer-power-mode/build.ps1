# Builds AcerPowerMode.exe with the C# compiler that ships with .NET Framework 4 (no SDK needed)
$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$out = Join-Path $PSScriptRoot 'bin'
New-Item -ItemType Directory -Force $out | Out-Null
& $csc -nologo -platform:x64 -target:winexe -codepage:65001 -r:System.Management.dll -r:System.Windows.Forms.dll -r:System.Drawing.dll "-out:$out\AcerPowerMode.exe" (Join-Path $PSScriptRoot 'src\AcerPowerMode.cs')
if ($LASTEXITCODE -eq 0) { Write-Host "Built $out\AcerPowerMode.exe" -ForegroundColor Green }
exit $LASTEXITCODE
