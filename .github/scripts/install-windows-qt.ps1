# Match the host tools and target libraries. Keep ARM64 tools off the host PATH.
param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$Version)
$ErrorActionPreference = 'Stop'
$hostKit = "$Root\$Version\msvc2022_64"
$targetKit = "$Root\$Version\msvc2022_arm64"
python -m aqt install-qt windows desktop $Version win64_msvc2022_64 -O $Root
if ($LASTEXITCODE) { throw 'Failed to install Qt for x64.' }

# Qt 6.10 ships host-*.bat launchers. aqt 3.3.0 still patches the four
# unprefixed names. Point them directly at the matching x64 host tools.
New-Item -ItemType Directory -Path "$targetKit\bin" -Force | Out-Null
foreach ($tool in 'qmake', 'qmake6', 'qtpaths', 'qtpaths6') {
    if (!(Test-Path -LiteralPath "$hostKit\bin\$tool.exe")) { throw "Missing host tool $tool" }
    Set-Content -LiteralPath "$targetKit\bin\$tool.bat" -Encoding ascii -Value (
        '@"%~dp0..\..\msvc2022_64\bin\' + $tool + '.exe" -qtconf "%~dp0target_qt.conf" %*')
}
python -m aqt install-qt windows desktop $Version win64_msvc2022_arm64_cross_compiled -O $Root
if ($LASTEXITCODE) { throw 'Failed to install Qt for ARM64.' }
