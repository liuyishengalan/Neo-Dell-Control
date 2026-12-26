param([string]$QtDir, [switch]$Test,
      [ValidateSet('x64','ARM64')][string]$Architecture = 'x64',
      [string]$QtHostDir, [string]$RedistDir = $env:VCToolsRedistDir,
      [switch]$Ninja, [switch]$Installer, [string]$ISCC,
      [string]$SigningThumbprint = $env:DELL_SIGNING_THUMBPRINT,
      [string]$TimestampUrl = $env:DELL_TIMESTAMP_URL)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\sign.ps1"
. "$PSScriptRoot\portable.ps1"
$signTool = Get-DellSigningTool $SigningThumbprint $TimestampUrl
$root = Split-Path $PSScriptRoot
if (!$QtDir) { $QtDir = Split-Path (Split-Path (Get-Command windeployqt.exe).Source) }
$arm = $Architecture -eq 'ARM64'
if ($arm -and $Test) { throw 'Run the desktop tests with the host x64 kit before cross-compiling.' }
$QtDir = (Resolve-Path -LiteralPath $QtDir).Path
if (!$arm) { $QtHostDir = $QtDir }
elseif (!$QtHostDir) { $QtHostDir = Join-Path (Split-Path $QtDir) 'msvc2022_64' }
$QtHostDir = (Resolve-Path -LiteralPath $QtHostDir).Path
$env:PATH = "$QtHostDir\bin;$env:PATH"
$build = "$root\build\windows"
if ($arm) { $build += '-arm64' }
$stage = Join-Path $build 'portable'
$config = @("-DCMAKE_PREFIX_PATH=$QtDir", '-DCMAKE_TRY_COMPILE_CONFIGURATION=Release')
$config += "-DDELL_SIGNING_THUMBPRINT=$SigningThumbprint"
if ($Ninja) {
    $config += @('-G', 'Ninja', '-DCMAKE_BUILD_TYPE=Release', "-DCMAKE_RUNTIME_OUTPUT_DIRECTORY=$build/Release")
} else {
    $config += @('-G', 'Visual Studio 17 2022', '-A', $Architecture)
}
if ($arm) {
    $config += @("-DCMAKE_TOOLCHAIN_FILE=$QtDir/lib/cmake/Qt6/qt.toolchain.cmake",
                 "-DQT_HOST_PATH=$QtHostDir", '-DBUILD_TESTING=OFF')
}
if ($arm -or $Installer) {
    if (!$RedistDir) {
        $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
        $tools = if ($arm) { 'ARM64' } else { 'x86.x64' }
        $vs = & $vswhere -latest -products '*' -requires "Microsoft.VisualStudio.Component.VC.Tools.$tools" -property installationPath
        if ($vs) {
            $RedistDir = Get-ChildItem "$vs\VC\Redist\MSVC" -Directory | Sort-Object Name -Descending |
                Where-Object { Test-Path "$($_.FullName)\$Architecture\Microsoft.VC143.CRT" } |
                Select-Object -First 1 -ExpandProperty FullName
        }
    }
    $crt = "$RedistDir\$Architecture\Microsoft.VC143.CRT"
    if (!(Test-Path "$crt\vcruntime140.dll")) { throw "Specify -RedistDir with the $Architecture Visual C++ runtime." }
}
& cmake -S $root -B $build @config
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
$deploy = @('--release', '--qmldir', "$root\gui")
if (!$arm -and $RedistDir -and (Test-Path "$RedistDir\x64\Microsoft.VC143.CRT\vcruntime140.dll")) {
    $deploy += '--no-compiler-runtime'
    Copy-Item -Path "$RedistDir\x64\Microsoft.VC143.CRT\*.dll" -Destination $stage
}
if ($arm) {
    # Run host tools against the target kit. Never execute the ARM64 Qt tools on x64.
    $tools = "$build\hosttools"
    New-Item -ItemType Directory -Force -Path $tools | Out-Null
    Copy-Item -LiteralPath "$QtHostDir\bin\qtpaths.exe" -Destination $tools -Force
    $paths = @('[Paths]', "Prefix=$QtDir", "HostPrefix=$QtHostDir", "LibraryExecutables=$QtHostDir/bin")
    [IO.File]::WriteAllLines("$tools\qt.conf", ($paths -replace '\\','/'), [Text.UTF8Encoding]::new($false))
    $deploy += @('--qtpaths', "$tools\qtpaths.exe", '--no-compiler-runtime', '--no-opengl-sw',
                 '--no-system-d3d-compiler', '--no-system-dxc-compiler', '--no-translations')
}
& "$QtHostDir\bin\windeployqt.exe" @deploy "$stage\Dell Control.exe"
if ($LASTEXITCODE) { throw 'Qt deployment failed' }
$name = (Get-Content -LiteralPath "$build\windows-archive.txt" -Raw).Trim()
$cpu = if ($arm) { 'aarch64' } else { 'x86_64' }
if ($arm) {
    # Windows 11 supplies ICU. windeployqt can copy the x64 host's system forwarder.
    if (Test-Path -LiteralPath "$stage\icuuc.dll") { Remove-Item -LiteralPath "$stage\icuuc.dll" }
    foreach ($dll in 'msvcp140','msvcp140_1','msvcp140_2','msvcp140_atomic_wait','msvcp140_codecvt_ids','vcruntime140','concrt140') {
        Copy-Item -LiteralPath "$crt\$dll.dll" -Destination $stage
    }
    $native = @(Get-ChildItem -LiteralPath $stage -Recurse -Filter '*.dll' |
        Where-Object { $_.Name -notlike 'Microsoft.Web.WebView2.*.dll' })
    $native += Get-Item -LiteralPath "$stage\Dell Control.exe"
    foreach ($file in $native) {
        $reader = [IO.BinaryReader]::new($file.OpenRead())
        try {
            $reader.BaseStream.Position = 60
            $reader.BaseStream.Position = $reader.ReadInt32() + 4
            if ($reader.ReadUInt16() -ne 0xAA64) { throw "Not ARM64: $file" }
        } finally { $reader.Dispose() }
    }
}
if ($name -notmatch "^dell-control-[0-9]+[.][0-9]+[.][0-9]+-[0-9]+-windows-$cpu[.]zip$") {
    throw "Unexpected archive name: $name"
}
$archive = Join-Path $build $name
if ($signTool) {
    foreach ($file in 'Dell Control.exe','DellControlBridge.exe','Support\DellSupportView.exe') {
        Set-DellSignature $signTool $SigningThumbprint $TimestampUrl "$stage\$file"
    }
}
Write-DellManifest $stage
if ($signTool) {
    New-FileCatalog -Path "$stage\DellControl.portable" -CatalogFilePath "$stage\DellControl.cat" -CatalogVersion 2 | Out-Null
    Set-DellSignature $signTool $SigningThumbprint $TimestampUrl "$stage\DellControl.cat"
    if ((Test-FileCatalog -Path "$stage\DellControl.portable" -CatalogFilePath "$stage\DellControl.cat") -ne 'Valid') {
        throw 'Invalid portable file catalog.'
    }
}
Compress-Archive -Path "$stage\*" -DestinationPath $archive -Force
if ($env:GITHUB_OUTPUT) { "archive=$archive" | Out-File -FilePath $env:GITHUB_OUTPUT -Encoding utf8 -Append }
Write-Host "Portable build saved to $archive"
if ($Installer) {
    & "$PSScriptRoot\installer.ps1" -Archive $archive -ISCC $ISCC -SigningThumbprint $SigningThumbprint -TimestampUrl $TimestampUrl
}
