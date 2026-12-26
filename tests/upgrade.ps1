# Only synthetic files in a fresh temporary directory. Never run an installer.
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\..\windows\portable.ps1"
. "$PSScriptRoot\..\windows\upgrade.ps1"
. "$PSScriptRoot\..\windows\sign.ps1"
Add-Type -AssemblyName System.IO.Compression.FileSystem
Add-Type -AssemblyName System.IO.Compression

function Assert-Update([bool]$Condition, [string]$Message) {
    if (!$Condition) { throw $Message }
}
function Expect-Rejection([scriptblock]$Action, [string]$Pattern) {
    try { $null = & $Action }
    catch {
        if ($_.Exception.Message -notmatch $Pattern) { throw }
        return
    }
    throw "Missing rejection: $Pattern"
}
function New-Fixture([string]$Directory, [string]$Version) {
    foreach ($file in 'Dell Control.exe','DellControlBridge.exe','Support\DellSupportView.exe',
                      'Qt6Core.dll','Qt6Quick.dll','platforms\qwindows.dll',
                      'qml\QtQuick\Controls\Basic\qmldir',"$Version-only.dll") {
        $path = "$Directory\$file"
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
        [IO.File]::WriteAllText($path, "$Version $file")
    }
    Write-DellManifest $Directory
}

$base = [IO.Path]::Combine([IO.Path]::GetTempPath(), 'Dell test ' + [guid]::NewGuid().ToString('N'))
$old = "$base\app"
$source = "$base\source"
$payload = "$base\payload"
$backup = "$base\backup"
[void][IO.Directory]::CreateDirectory($base)
try {
    New-Fixture $old 'old'
    New-Fixture $source 'new'
    [IO.File]::WriteAllText("$old\personal.txt", 'keep me')
    $before = Read-DellManifest $old
    [IO.Compression.ZipFile]::CreateFromDirectory($source, "$base\update.zip")
    $next = Expand-DellPortable "$base\update.zip" $payload

    foreach ($name in '..\file','file:stream','\\remote\file','C:\bad','CON.txt','qml\..\a',
                      'filename.','a\ b','a\b ','NUL','dir\\b','Prn.exe') {
        Expect-Rejection { Assert-DellName $name } 'package path'
    }
    $zip = [IO.Compression.ZipFile]::Open("$base\bad.zip", 'Create')
    try { [void]$zip.CreateEntry('../outside.txt') } finally { $zip.Dispose() }
    Expect-Rejection { Expand-DellPortable "$base\bad.zip" "$base\unsafe" } 'package path'
    Assert-Update (![IO.File]::Exists("$base\outside.txt")) 'Traversal wrote outside the destination.'
    [IO.File]::WriteAllText("$payload\extra.dll",'surprise')
    Expect-Rejection { Read-DellManifest $payload -Strict } 'Unlisted'
    [IO.File]::Delete("$payload\extra.dll")
    [IO.File]::WriteAllText("$old\new-only.dll",'mine')
    Expect-Rejection { Install-DellPortable $old $payload $backup $next {} } 'User file conflict'
    Assert-Update ([IO.File]::ReadAllText("$old\new-only.dll") -eq 'mine') 'Overwrote a user file.'
    [IO.File]::Delete("$old\new-only.dll")
    [IO.File]::AppendAllText("$old\Qt6Quick.dll",'tamper')
    Expect-Rejection { Install-DellPortable $old $payload $backup $next {} } 'Modified file'
    [IO.File]::WriteAllText("$old\Qt6Quick.dll",'old Qt6Quick.dll')
    $lock = [IO.File]::Open("$old\Qt6Quick.dll", 'Open', 'Read', 'Read')
    try {
        Expect-Rejection { Install-DellPortable $old $payload "$base\locked" $next {} } 'Move'
    } finally { $lock.Dispose() }
    $null = Read-DellManifest $old
    Expect-Rejection {
        Install-DellPortable $old $payload "$base\crash" $next { throw 'Simulated startup crash' }
    } 'Simulated startup crash'
    $restored = Read-DellManifest $old
    foreach ($name in $before.Keys) { Assert-Update ($before[$name] -eq $restored[$name]) "Rollback failed: $name" }
    Assert-Update (![IO.File]::Exists("$old\new-only.dll")) 'Rollback left a new file.'
    Assert-Update ([IO.File]::ReadAllText("$old\personal.txt") -eq 'keep me') 'Rollback damaged a user file.'
    Install-DellPortable $old $payload $backup $next {}
    $updated = Read-DellManifest $old
    foreach ($name in $next.Keys) { Assert-Update ($next[$name] -eq $updated[$name]) "Replacement failed: $name" }
    Assert-Update (![IO.File]::Exists("$old\old-only.dll")) 'Obsolete file remains.'
    Assert-Update ([IO.File]::ReadAllText("$old\personal.txt") -eq 'keep me') 'Successful update damaged a user file.'
    $null = Read-DellManifest $backup -Strict
    Expect-Rejection { Get-DellSigningTool 'bogus' '' } 'thumbprint'
    Expect-Rejection { Get-DellSigningTool '' 'https://example.org' } 'thumbprint'
    Expect-Rejection { Get-DellSigningTool ('A'*40) '' } 'timestamp'

    # Signatures are mocked only in this process. No certificates are installed.
    function Get-AuthenticodeSignature([string]$LiteralPath) {
        return @{Status=$script:status;SignerCertificate=@{Thumbprint='A'*40}}
    }
    $script:status = 'NotSigned'
    Assert-Update ($null -eq (Get-DellPublisher 'file' '')) 'Explicit unsigned channel rejected.'
    Expect-Rejection { Get-DellPublisher 'file' ('A'*40) } 'Signature'
    $script:status = 'HashMismatch'
    Expect-Rejection { Get-DellPublisher 'file' '' } 'Signature'
    $script:status = 'Valid'
    Expect-Rejection { Get-DellPublisher 'file' ('B'*40) } 'Signature'
    Assert-Update ((Get-DellPublisher 'file' ('A'*40)).Thumbprint -eq ('A'*40)) 'Valid signer rejected.'

    # Model a Windows Installer transaction that returns an error. Relaunch only
    # when the exact previous executable is still present after the transaction.
    function Get-DellPackage { return @{files=$null; identity=$null; version='v2.0.0'} }
    function Invoke-DellMsi { return $script:result }
    function Start-DellDesktop { $script:restarts++ }
    function Show-DellResult([string]$Text) { $script:message = $Text }
    $env:DELL_EXE = "$old\Dell Control.exe"
    $env:DELL_PID = '2147483647'
    $env:DELL_VERIFIED_SIGNER = 'unsigned'
    $env:DELL_RESTORED = 'restored'
    $env:DELL_FAILED = 'failed'
    $env:DELL_REBOOT = 'reboot'
    $script:restarts = 0
    foreach ($test in 'restored','failed','reboot') {
        $work = "$base\$test"
        [void][IO.Directory]::CreateDirectory($work)
        $env:DELL_PACKAGE = "$work\sample.msi"
        [IO.File]::WriteAllText($env:DELL_PACKAGE, 'fixture')
        $env:DELL_OLD_HASH = if ($test -eq 'failed') { 'bad' } else { Get-DellDigest $env:DELL_EXE }
        $script:result = if ($test -eq 'reboot') { 3010 } else { 1603 }
        $script:message = ''
        Invoke-DellUpgrade
        Assert-Update ($script:message -eq $test) "Incorrect MSI result: $test"
        Assert-Update ($script:restarts -eq 1) 'Incorrect MSI restart behavior.'
    }
    Write-Output 'Portable replacement, rollback, isolation, signer checks and MSI recovery passed.'
} finally {
    if ([IO.Path]::GetDirectoryName($base) -eq [IO.Path]::GetTempPath().TrimEnd('\') -and
        [IO.Path]::GetFileName($base) -match '^Dell test [0-9a-f]{32}$') {
        [IO.Directory]::Delete($base, $true)
    }
}
