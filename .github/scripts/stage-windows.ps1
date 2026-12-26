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
    $sequence = @{}
    foreach ($action in 'InstallInitialize', 'RemoveExistingProducts', 'InstallFiles', 'InstallFinalize') {
        $view = $db.OpenView("SELECT Sequence FROM InstallExecuteSequence WHERE Action='$action'")
        $view.Execute()
        $sequence[$action] = $view.Fetch().IntegerData(1)
        $view.Close()
    }
    if ($sequence.InstallInitialize -ge $sequence.RemoveExistingProducts -or
        $sequence.RemoveExistingProducts -ge $sequence.InstallFiles -or
        $sequence.InstallFiles -ge $sequence.InstallFinalize) {
        throw "Previous installation is outside the rollback transaction: $msi"
    }
    $view = $db.OpenView("SELECT FileName FROM File")
    $view.Execute()
    $markers = while ($entry = $view.Fetch()) {
        $name = $entry.StringData(1).Split('|')[-1]
        if ($name -in 'DellControl.portable','DellControl.cat','DellControl.msi-install') { $name }
    }
    $view.Close()
    if (@($markers).Count -ne 1 -or $markers -ne 'DellControl.msi-install') {
        throw "Unexpected MSI update markers: $msi"
    }
    foreach ($name in $zip, $msi) {
        Copy-Item -LiteralPath "$dir/$name" -Destination dist
        $hash = (Get-FileHash -LiteralPath "dist/$name" -Algorithm SHA256).Hash.ToLowerInvariant()
        # The Linux release job expects LF after each checksum.
        "$hash  $name`n" | Add-Content -LiteralPath dist/windows.sha256 -Encoding ascii -NoNewline
    }
}
