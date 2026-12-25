param([string]$QtDir, [switch]$Test)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
if (!$QtDir) { $QtDir = Split-Path (Split-Path (Get-Command windeployqt.exe).Source) }
$env:PATH = "$QtDir\bin;$env:PATH"
$build = "$root\build\windows"
$stage = Join-Path $build 'portable'
& cmake -S $root -B $build -G 'Visual Studio 17 2022' -A x64 "-DCMAKE_PREFIX_PATH=$QtDir"
if ($LASTEXITCODE) { throw 'CMake configuration failed' }
& cmake --build $build --config Release --parallel
if ($LASTEXITCODE) { throw 'Qt build failed' }
if ($Test) {
    & ctest --test-dir $build -C Release --output-on-failure
    if ($LASTEXITCODE) { throw 'Qt tests failed' }
    & "$PSScriptRoot\helpers.ps1" -OutputDir "$build\tests" -Simulation
    & python "$root\tests\bridge.py" "$build\tests\BridgeTest.exe" -v
    if ($LASTEXITCODE) { throw 'Simulated hardware tests failed' }
}
# Use a fresh staging folder so runtime settings and test binaries stay local.
$stage = Join-Path $stage ([guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $stage -Force | Out-Null
foreach ($file in 'Dell Control.exe','DellControlBridge.exe') {
    Copy-Item -LiteralPath "$build\Release\$file" -Destination $stage
}
$helperDir = Join-Path $stage 'Support'
New-Item -ItemType Directory -Path $helperDir | Out-Null
foreach ($file in 'DellSupportView.exe','WebView2Loader.dll','Microsoft.Web.WebView2.Core.dll',
                  'Microsoft.Web.WebView2.Wpf.dll','LICENSE.txt','NOTICE.txt') {
    Copy-Item -LiteralPath "$build\Release\Support\$file" -Destination $helperDir
}
Copy-Item -LiteralPath "$root\LICENSE" -Destination $stage
& "$QtDir\bin\windeployqt.exe" --release --qmldir "$root\gui" "$stage\Dell Control.exe"
if ($LASTEXITCODE) { throw 'Qt deployment failed' }
$archive = "$build\Dell-Control-Qt-Windows-x64.zip"
Compress-Archive -Path "$stage\*" -DestinationPath $archive -Force
Write-Host "Portable build saved to $archive"
