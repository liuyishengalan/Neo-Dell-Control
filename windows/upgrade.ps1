# Embedded together with portable.ps1. Release metadata never becomes script text.
function Get-DellPublisher([string]$File, [string]$Expected) {
    $sig = Get-AuthenticodeSignature -LiteralPath $File
    if ($sig.Status -eq 'NotSigned' -and !$Expected) { return }
    if ($sig.Status -ne 'Valid' -or !$sig.SignerCertificate -or
        ($Expected -and $sig.SignerCertificate.Thumbprint -ne $Expected)) {
        throw 'Signature verification failed.'
    }
    return $sig.SignerCertificate
}

function Assert-DellMsi([string]$File, [string]$Version, [string]$Cpu) {
    $msi = New-Object -ComObject WindowsInstaller.Installer
    $db = $msi.OpenDatabase($File, 0)
    try {
        $expected = if ($Cpu -eq 'aarch64') { 'Arm64' } else { 'x64' }
        if ($db.SummaryInformation(0).Property(7).Split(';')[0] -ne $expected) { throw 'Wrong MSI architecture.' }
        $properties = @{ ProductVersion = $Version; UpgradeCode = '{E1F85DD3-4832-4A86-970E-3556A365EE43}' }
        foreach ($key in $properties.Keys) {
            $view = $db.OpenView("SELECT Value FROM Property WHERE Property='$key'")
            $view.Execute()
            $value = $view.Fetch().StringData(1)
            $view.Close()
            if ($value -ne $properties[$key]) { throw 'Unexpected MSI product or version.' }
        }
    } finally {
        [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($db)
        [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($msi)
    }
}

function Get-DellPackage([string]$File, [string]$Payload, [string]$Folder) {
    $leaf = [IO.Path]::GetFileName($File)
    if ($leaf -notmatch '^dell-control-(\d+\.\d+\.\d+)-[1-9]\d*-windows-(x86_64|aarch64)\.(zip|msi)$') {
        throw 'Invalid package name.'
    }
    $version, $cpu, $format = $Matches[1], $Matches[2], $Matches[3]
    if ((Get-DellDigest $File) -ne $env:DELL_SHA256) { throw 'Checksum mismatch.' }
    $pin = $env:DELL_SIGNER
    $files = $null
    if ($format -eq 'zip') {
        $files = Expand-DellPortable $File $Payload
        $exe = "$Payload\Dell Control.exe"
        $machine = if ($cpu -eq 'aarch64') { 0xAA64 } else { 0x8664 }
        $reader = [IO.BinaryReader]::new([IO.File]::OpenRead($exe))
        try {
            $reader.BaseStream.Position = 60
            $reader.BaseStream.Position = $reader.ReadInt32() + 4
            if ($reader.ReadUInt16() -ne $machine) { throw 'Wrong architecture.' }
        } finally { $reader.Dispose() }
        if ([Diagnostics.FileVersionInfo]::GetVersionInfo($exe).ProductVersion -ne "v$version") { throw 'Wrong version.' }
        $identity = Get-DellPublisher $exe $pin
        if ($identity) {
            $null = Get-DellPublisher "$Payload\DellControl.cat" $identity.Thumbprint
            $catalog = Test-FileCatalog -Path "$Payload\DellControl.portable" -CatalogFilePath "$Payload\DellControl.cat" -Detailed
            if ($catalog.Status -ne 'Valid' -or $catalog.HashAlgorithm -ne 'SHA256') { throw 'Invalid file catalog.' }
        } elseif ($files.ContainsKey('DellControl.cat')) { throw 'Missing executable signature.' }
        foreach ($helper in 'DellControlBridge.exe','Support\DellSupportView.exe') {
            $other = Get-DellPublisher "$Payload\$helper" $identity.Thumbprint
            if ($other -and !$identity) { throw 'Mixed signature state.' }
        }
        if ([IO.File]::Exists("$Folder\DellControl.msi-install")) { throw 'Unexpected MSI folder.' }
    } else {
        $identity = Get-DellPublisher $File $pin
        Assert-DellMsi $File $version $cpu
        if (![IO.File]::Exists("$Folder\DellControl.msi-install") -or [IO.File]::Exists("$Folder\DellControl.portable")) {
            throw 'Unexpected installation type.'
        }
    }
    return @{ identity = $identity; files = $files; version = "v$version" }
}

function Start-DellDesktop([string]$Exe) {
    $process = Start-Process -FilePath $Exe -WorkingDirectory ([IO.Path]::GetDirectoryName($Exe)) -PassThru
    if ($process.WaitForExit(2500)) { throw 'Dell Control exited during startup.' }
}

function Invoke-DellMsi([string]$File) {
    $installer = [IO.Path]::Combine([Environment]::SystemDirectory, 'msiexec.exe')
    $result = Start-Process -FilePath $installer -ArgumentList ('/i "' + $File + '" /passive /norestart') -Wait -PassThru
    return $result.ExitCode
}

function Show-DellResult([string]$Text) {
    Add-Type -AssemblyName PresentationFramework
    [void][Windows.MessageBox]::Show($Text, 'Dell Control')
}

function Invoke-DellUpgrade([switch]$VerifyOnly) {
    $ErrorActionPreference = 'Stop'
    $file = $env:DELL_PACKAGE
    $work = [IO.Path]::GetDirectoryName($file)
    $exe = $env:DELL_EXE
    $folder = [IO.Path]::GetDirectoryName($exe)
    $payload = [IO.Path]::Combine($work, 'payload-' + [guid]::NewGuid().ToString('N'))
    $backup = "$work\backup"
    $keepBackup = $false
    $exited = $false
    try {
        if (!$VerifyOnly) {
            $app = Get-Process -Id ([int]$env:DELL_PID) -ErrorAction SilentlyContinue
            if ($app -and !$app.WaitForExit(30000)) { throw 'Dell Control is still running.' }
            $exited = $true
        }
        $package = Get-DellPackage $file $payload $folder
        $signer = if ($package.identity) { $package.identity.Thumbprint } else { 'unsigned' }
        if ($VerifyOnly) {
            if ($package.files) { $null = Test-DellDestination $folder $package.files }
            $name = if ($package.identity) { $package.identity.GetNameInfo('SimpleName', $false) } else { '' }
            [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
            [Console]::WriteLine((@{ signer = $signer; name = $name } | ConvertTo-Json -Compress))
            return
        }
        if ($signer -ne $env:DELL_VERIFIED_SIGNER) { throw 'The verified publisher changed.' }
        if ($package.files) {
            Install-DellPortable $folder $payload $backup $package.files { Start-DellDesktop $env:DELL_EXE }
        } else {
            $code = Invoke-DellMsi $file
            if ($code -eq 3010) { Show-DellResult $env:DELL_REBOOT; return }
            if ($code -ne 0) { throw "Windows Installer error $code" }
            if ([Diagnostics.FileVersionInfo]::GetVersionInfo($exe).ProductVersion -ne $package.version) {
                throw 'Installed version mismatch.'
            }
            Start-DellDesktop $exe
        }
    } catch {
        if ($VerifyOnly) { throw }
        $restored = $false
        $keepBackup = [IO.Directory]::Exists($backup) -and
                      [IO.Directory]::GetFiles($backup, '*', 'AllDirectories').Length -gt 0
        if ($exited -and !$keepBackup -and [IO.File]::Exists($exe)) {
            try {
                if ((Get-DellDigest $exe) -eq $env:DELL_OLD_HASH) {
                    if ($file.EndsWith('.zip')) { $null = Read-DellManifest $folder }
                    Start-DellDesktop $exe
                    $restored = $true
                }
            } catch { $restored = $false }
        }
        if ($restored) { Show-DellResult $env:DELL_RESTORED }
        elseif ($keepBackup) { Show-DellResult ($env:DELL_FAILED + [Environment]::NewLine + $backup) }
        else { Show-DellResult $env:DELL_FAILED }
    } finally {
        if ([IO.Directory]::Exists($payload)) { [IO.Directory]::Delete($payload, $true) }
        if (!$VerifyOnly) {
            [IO.File]::Delete($file)
            if (!$keepBackup) {
                if ([IO.Directory]::Exists($backup)) { [IO.Directory]::Delete($backup, $true) }
                [IO.Directory]::Delete($work, $false)
            }
        }
    }
}
