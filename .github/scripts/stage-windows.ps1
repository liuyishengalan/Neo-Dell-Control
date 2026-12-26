# Only stage the current build's named files, even on a reused runner.
$ErrorActionPreference = 'Stop'
$installer = New-Object -ComObject WindowsInstaller.Installer
New-Item -ItemType Directory -Path dist | Out-Null
$expected = $null
foreach ($cpu in 'x86_64', 'aarch64') {
    $dir = if ($cpu -eq 'aarch64') { 'build/windows-arm64' } else { 'build/windows' }
    $platform = if ($cpu -eq 'aarch64') { 'Arm64' } else { 'x64' }
    $zip = (Get-Content -LiteralPath "$dir/windows-archive.txt" -Raw).Trim()
    if ($zip -cnotmatch "^dell-control-(\d+\.\d+\.\d+)-([1-9]\d*)-windows-$cpu\.zip$") {
        throw "Unexpected archive name: $zip"
    }
    $version = $Matches[1]
    $suffix = "$version-$($Matches[2])"
    if ($expected -and $expected -ne $suffix) { throw 'The Windows package versions differ.' }
    $expected = $suffix
    if ($env:GITHUB_REF_TYPE -eq 'tag' -and $env:GITHUB_REF_NAME -cne "v$version") {
        throw "Archive version does not match tag: $zip"
    }

    $msi = [IO.Path]::ChangeExtension($zip, '.msi')
    $db = $installer.OpenDatabase((Resolve-Path -LiteralPath "$dir/$msi").Path, 0)
    $view = $db.OpenView("SELECT Value FROM Property WHERE Property='ProductVersion'")
    $view.Execute()
    $productVersion = $view.Fetch().StringData(1)
    $view.Close()
    if ($productVersion -ne $version -or $db.SummaryInformation(0).Property(7).Split(';')[0] -ne $platform) {
        throw "MSI product version or platform mismatch: $msi"
    }
    foreach ($name in $zip, $msi) {
        Copy-Item -LiteralPath "$dir/$name" -Destination dist
        $hash = (Get-FileHash -LiteralPath "dist/$name" -Algorithm SHA256).Hash.ToLowerInvariant()
        # The Linux release job expects LF after each checksum.
        "$hash  $name`n" | Add-Content -LiteralPath dist/windows.sha256 -Encoding ascii -NoNewline
    }
}
