# Shared by packaging and the embedded Windows updater. All paths are literal.
function Get-DellDigest([string]$Path) {
    $sha = [Security.Cryptography.SHA256]::Create()
    $stream = [IO.File]::OpenRead($Path)
    try { return [BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-', '') }
    finally { $stream.Dispose(); $sha.Dispose() }
}

function Assert-DellName([string]$Name) {
    if (!$Name -or $Name.Length -gt 220 -or $Name -notmatch '^[a-zA-Z0-9_@+. \\-]+$') {
        throw "Unsupported package path: $Name"
    }
    foreach ($part in $Name.Split('\')) {
        if (!$part -or $part -ne $part.Trim() -or $part.EndsWith('.') -or
            $part -match '^(con|prn|aux|nul|com[0-9]|lpt[0-9])(\.|$)') {
            throw "Unsafe package path: $Name"
        }
    }
}

function Assert-DellLocalFolder([string]$Folder) {
    if ($Folder -notmatch '^[A-Za-z]:\\.' -or $Folder -ne [IO.Path]::GetFullPath($Folder)) {
        throw 'A dedicated local portable folder is required.'
    }
    $parent = [IO.DirectoryInfo]::new($Folder)
    while ($parent) {
        if ($parent.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Linked folder.' }
        $parent = $parent.Parent
    }
}

function Assert-DellTarget([string]$Folder, [string]$Name) {
    Assert-DellName $Name
    $path = $Folder
    foreach ($part in $Name.Split('\')) {
        $path = [IO.Path]::Combine($path, $part)
        try { $flags = [IO.File]::GetAttributes($path) }
        catch [IO.FileNotFoundException] { return }
        catch [IO.DirectoryNotFoundException] { return }
        if ($flags -band [IO.FileAttributes]::ReparsePoint) { throw "Linked path: $Name" }
    }
    if ($flags -band [IO.FileAttributes]::Directory) { throw "Directory conflict: $Name" }
}

function Write-DellManifest([string]$Folder) {
    $lines = foreach ($path in [IO.Directory]::GetFiles($Folder, '*', 'AllDirectories')) {
        $name = $path.Substring($Folder.Length + 1)
        Assert-DellName $name
        if ($name -in 'DellControl.portable','DellControl.cat','DellControl.msi-install') {
            throw 'Expected a fresh portable staging folder.'
        }
        (Get-DellDigest $path) + '  ' + $name
    }
    [IO.File]::WriteAllLines("$Folder\DellControl.portable", [string[]]$lines, [Text.UTF8Encoding]::new($false))
}

function Read-DellManifest([string]$Folder, [switch]$Strict) {
    Assert-DellLocalFolder $Folder
    Assert-DellTarget $Folder 'DellControl.portable'
    Assert-DellTarget $Folder 'DellControl.cat'
    $index = "$Folder\DellControl.portable"
    if ([IO.FileInfo]::new($index).Length -gt 4MB) { throw 'Oversized manifest.' }
    $files = @{}
    foreach ($line in [IO.File]::ReadAllLines($index)) {
        if ($line -notmatch '^([0-9A-F]{64})  (.+)$') { throw 'Invalid portable manifest.' }
        $name = $Matches[2]
        $hash = $Matches[1]
        Assert-DellTarget $Folder $name
        if ($files.ContainsKey($name) -or $name -in 'DellControl.portable','DellControl.cat','DellControl.msi-install') {
            throw "Invalid package entry: $name"
        }
        if ((Get-DellDigest "$Folder\$name") -ne $hash) { throw "Modified file: $name" }
        $files[$name] = $hash
    }
    foreach ($key in 'Dell Control.exe','DellControlBridge.exe','Support\DellSupportView.exe',
                     'Qt6Core.dll','Qt6Quick.dll','platforms\qwindows.dll','qml\QtQuick\Controls\Basic\qmldir') {
        if (!$files.ContainsKey($key)) { throw "Missing file: $key" }
    }
    $files['DellControl.portable'] = Get-DellDigest $index
    if ([IO.File]::Exists("$Folder\DellControl.cat")) {
        $files['DellControl.cat'] = Get-DellDigest "$Folder\DellControl.cat"
    }
    if ($Strict -and [IO.Directory]::GetFiles($Folder, '*', 'AllDirectories').Length -ne $files.Count) {
        throw 'Unlisted files in the new package.'
    }
    return $files
}

function Expand-DellPortable([string]$Archive, [string]$Folder) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    if ([IO.Directory]::Exists($Folder)) { throw 'Staging directory already exists.' }
    [void][IO.Directory]::CreateDirectory($Folder)
    $zip = [IO.Compression.ZipFile]::OpenRead($Archive)
    try {
        if ($zip.Entries.Count -gt 12000) { throw 'Too many files in archive.' }
        $total = 0L
        foreach ($item in $zip.Entries) {
            $name = $item.FullName.Replace('/', '\')
            if ($name.EndsWith('\') -and !$item.Length) { Assert-DellName $name.TrimEnd('\'); continue }
            Assert-DellName $name
            $total += $item.Length
            if ($total -gt 1GB -or $item.Length -gt 256MB) { throw 'Oversized archive.' }
            $path = "$Folder\$name"
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
            [IO.Compression.ZipFileExtensions]::ExtractToFile($item, $path, $false)
        }
    } finally { $zip.Dispose() }
    return Read-DellManifest $Folder -Strict
}

function Test-DellDestination([string]$Folder, [hashtable]$NewFiles) {
    $old = Read-DellManifest $Folder
    foreach ($name in $NewFiles.Keys) {
        Assert-DellTarget $Folder $name
        if (!$old.ContainsKey($name) -and [IO.File]::Exists("$Folder\$name")) {
            throw "User file conflict: $name"
        }
    }
    return $old
}

function Install-DellPortable([string]$Folder, [string]$Payload, [string]$Backup,
                              [hashtable]$NewFiles, [scriptblock]$Launch) {
    $old = Test-DellDestination $Folder $NewFiles
    if ([IO.Directory]::Exists($Backup)) { throw 'Backup directory already exists.' }
    # Move the launcher out first and restore it last. Never replace the
    # containing folder or remove user files that are absent from the manifest.
    $saved = [Collections.Generic.Stack[string]]::new()
    $created = [Collections.Generic.Stack[string]]::new()
    try {
        $launcher = 'Dell Control.exe'
        foreach ($name in (@($launcher) + @($old.Keys | Where-Object { $_ -ne $launcher }))) {
            Assert-DellTarget $Folder $name
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName("$Backup\$name"))
            [IO.File]::Move("$Folder\$name", "$Backup\$name")
            $saved.Push($name)
        }
        foreach ($name in (@($NewFiles.Keys | Where-Object { $_ -ne $launcher }) + @($launcher))) {
            Assert-DellTarget $Folder $name
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName("$Folder\$name"))
            [IO.File]::Copy("$Payload\$name", "$Folder\$name", $false)
            $created.Push($name)
            if ((Get-DellDigest "$Folder\$name") -ne $NewFiles[$name]) { throw "Copy failed: $name" }
        }
        & $Launch
    } catch {
        $failure = $_
        $problems = 0
        foreach ($name in $created) {
            try {
                Assert-DellTarget $Folder $name
                if ((Get-DellDigest "$Folder\$name") -ne $NewFiles[$name]) { throw 'Unexpected file.' }
                [IO.File]::Delete("$Folder\$name")
            } catch { $problems++ }
        }
        foreach ($name in $saved) {
            try {
                Assert-DellTarget $Folder $name
                [IO.File]::Move("$Backup\$name", "$Folder\$name")
            } catch { $problems++ }
        }
        if ($problems) { throw "Incomplete rollback. Backup: $Backup" }
        $null = Read-DellManifest $Folder
        throw $failure
    }
}
