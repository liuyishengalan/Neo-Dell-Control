param([Parameter(Mandatory=$true)][string]$OutputDir, [switch]$Simulation,
      [ValidateSet('x86_64','aarch64')][string]$Architecture='x86_64')
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$platform = if ($Architecture -eq 'aarch64') { 'anycpu' } else { 'x64' }
$compiler = "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null
Push-Location "$root\src"
try {
    $name = if ($Simulation) { 'BridgeTest.exe' } else { 'DellControlBridge.exe' }
    $flags = @('/nologo','/target:exe',"/platform:$platform",'/optimize+','/codepage:65001',
               '/define:QT_BRIDGE','/r:System.Management.dll','/r:System.Web.Extensions.dll',
               "/out:$OutputDir\$name")
    foreach ($item in 'en','fr','es','zh-Hans','zh-Hant') {
        $flags += "/resource:Resources\$item.xml,$item.xml"
    }
    if ($Simulation) { $flags += @('/define:CHECK','..\tests\BridgePort.cs') }
    & $compiler @flags Hardware.cs FanCurve.cs Gpu.cs EnergyMeter.cs Locale.cs ..\windows\Battery.cs ..\windows\Charge.cs ..\windows\DellSettings.cs ..\windows\Bridge.cs
    if ($LASTEXITCODE) { throw 'Hardware bridge compilation failed' }
    if ($Simulation) { return }
    $support = Join-Path $OutputDir 'Support'
    New-Item -ItemType Directory -Path $support -Force | Out-Null
    & .\support-build.ps1 -OutputFile "$support\DellSupportView.exe" -Platform $platform
    if ($Architecture -eq 'aarch64') {
        # Same WebView2 SDK as Support/, with its native ARM64 loader.
        $version = '1.0.4402.50'
        $package = Join-Path $OutputDir "WebView2-$version.zip"
        if (!(Test-Path -LiteralPath $package)) {
            Invoke-WebRequest -UseBasicParsing -Uri "https://api.nuget.org/v3-flatcontainer/microsoft.web.webview2/$version/microsoft.web.webview2.$version.nupkg" -OutFile $package
        }
        if ((Get-FileHash $package -Algorithm SHA256).Hash -ne 'ce932a5fc2e49a050839434eec3d31f8ff0b7cb8e2ffcc79cb541b256f4b1f2b') {
            throw 'WebView2 package checksum mismatch'
        }
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $zip = [IO.Compression.ZipFile]::OpenRead($package)
        try {
            [IO.Compression.ZipFileExtensions]::ExtractToFile($zip.GetEntry('build/native/arm64/WebView2Loader.dll'), "$support\WebView2Loader.dll", $true)
        } finally { $zip.Dispose() }
    } else {
        Copy-Item -LiteralPath "$root\Support\WebView2Loader.dll" -Destination $support -Force
    }
    foreach ($file in 'Microsoft.Web.WebView2.Core.dll',
                      'Microsoft.Web.WebView2.Wpf.dll','LICENSE.txt','NOTICE.txt') {
        Copy-Item -LiteralPath "$root\Support\$file" -Destination $support -Force
    }
} finally {
    Pop-Location
}
