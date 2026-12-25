param([Parameter(Mandatory=$true)][string]$OutputDir, [switch]$Simulation)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$compiler = "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null
Push-Location "$root\src"
try {
    $name = if ($Simulation) { 'BridgeTest.exe' } else { 'DellControlBridge.exe' }
    $flags = @('/nologo','/target:exe','/platform:x64','/optimize+','/codepage:65001',
               '/define:QT_BRIDGE','/r:System.Management.dll','/r:System.Web.Extensions.dll',
               "/out:$OutputDir\$name")
    foreach ($item in 'en','fr','es','zh-Hans','zh-Hant') {
        $flags += "/resource:Resources\$item.xml,$item.xml"
    }
    if ($Simulation) { $flags += @('/define:CHECK','..\tests\BridgePort.cs') }
    & $compiler @flags Hardware.cs FanCurve.cs Gpu.cs EnergyMeter.cs Locale.cs ..\windows\Bridge.cs
    if ($LASTEXITCODE) { throw 'Hardware bridge compilation failed' }
    if ($Simulation) { return }
    $support = Join-Path $OutputDir 'Support'
    New-Item -ItemType Directory -Path $support -Force | Out-Null
    & .\support-build.ps1 -OutputFile "$support\DellSupportView.exe"
    foreach ($file in 'WebView2Loader.dll','Microsoft.Web.WebView2.Core.dll',
                      'Microsoft.Web.WebView2.Wpf.dll','LICENSE.txt','NOTICE.txt') {
        Copy-Item -LiteralPath "$root\Support\$file" -Destination $support -Force
    }
} finally {
    Pop-Location
}
