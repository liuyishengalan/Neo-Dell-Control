# Validate real release artifacts with the embedded verifier. All replacements
# happen in scratch folders. Neither an EXE from the payload nor msiexec runs.
param([Parameter(Mandatory=$true)][string]$Archive,
      [Parameter(Mandatory=$true)][string]$Verifier,
      [switch]$Simulate)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\..\windows\portable.ps1"
. "$PSScriptRoot\..\windows\upgrade.ps1"
$archive = (Get-Item -LiteralPath $Archive).FullName
$msi = [IO.Path]::ChangeExtension($archive, '.msi')
$root = [IO.Path]::Combine([IO.Path]::GetTempPath(), 'dc-' + [guid]::NewGuid().ToString('N'))
$app = "$root\Dell Control"
$fixture = "$root\Installed"
$env:DELL_SIGNER = $env:DELL_SIGNING_THUMBPRINT
[void][IO.Directory]::CreateDirectory($fixture)
try {
    $files = Expand-DellPortable $archive $app
    $env:DELL_EXE = "$app\Dell Control.exe"
    [IO.File]::WriteAllText("$fixture\DellControl.msi-install", 'fixture')
    & $Verifier --verify $msi "$fixture\Dell Control.exe"
    if ($LASTEXITCODE) { throw 'MSI verification failed.' }
    & $Verifier --verify $archive $env:DELL_EXE
    if ($LASTEXITCODE) { throw 'ZIP verification failed.' }
    $signature = Get-AuthenticodeSignature -LiteralPath $msi
    $signer = if ($env:DELL_SIGNER) { $env:DELL_SIGNER } else { 'unsigned' }
    if (($signer -eq 'unsigned' -and $signature.Status -ne 'NotSigned') -or
        ($signer -ne 'unsigned' -and ($signature.Status -ne 'Valid' -or
         $signature.SignerCertificate.Thumbprint -ne $signer))) {
        throw 'Unexpected installer signature.'
    }
    Write-Output "Verified $([IO.Path]::GetFileName($archive)) and MSI, $($files.Count) portable files, $signer."
    if (!$Simulate) { return }

    # Simulate an existing release with a distinct digest and an obsolete file.
    [IO.File]::Delete("$app\DellControl.portable")
    [IO.File]::Delete("$app\DellControl.cat")
    [IO.File]::WriteAllText($env:DELL_EXE, 'old executable fixture')
    [IO.File]::WriteAllText("$app\obsolete.dat", 'old')
    Write-DellManifest $app
    [IO.File]::WriteAllText("$app\user.txt", 'user')
    $env:DELL_SHA256 = Get-DellDigest $archive
    $env:DELL_VERIFIED_SIGNER = $signer
    $env:DELL_OLD_HASH = Get-DellDigest $env:DELL_EXE
    $env:DELL_RESTORED = 'restored'
    $env:DELL_FAILED = 'failed'
    $env:DELL_PID = '2147483647'
    function Invoke-DellMsi { throw 'Unexpected installer invocation.' }
    function Show-DellResult([string]$Text) { $script:result = $Text }
    function Start-DellDesktop([string]$Exe) {
        if ($Exe -ne $env:DELL_EXE) { throw 'Incorrect launcher path.' }
        $script:launches += Get-DellDigest $Exe
        if ($script:simulateCrash -and $script:launches.Count -eq 1) { throw 'Startup failure' }
    }
    foreach ($crash in $true, $false) {
        $script:simulateCrash = $crash
        $script:launches = @()
        $script:result = ''
        $stage = "$root\stage"
        [void][IO.Directory]::CreateDirectory($stage)
        $env:DELL_PACKAGE = [IO.Path]::Combine($stage, [IO.Path]::GetFileName($archive))
        [IO.File]::Copy($archive, $env:DELL_PACKAGE)
        Invoke-DellUpgrade
        $actual = Read-DellManifest $app
        if ([IO.Directory]::Exists($stage) -or [IO.File]::ReadAllText("$app\user.txt") -ne 'user' -or
            $script:launches[0] -ne $files['Dell Control.exe']) { throw 'Failed replacement or cleanup.' }
        if ($crash) {
            if ($script:result -ne 'restored' -or $script:launches.Count -ne 2 -or
                $script:launches[1] -ne $env:DELL_OLD_HASH -or !$actual.ContainsKey('obsolete.dat')) {
                throw 'Failed to restore the old portable application.'
            }
            Write-Output 'Startup failure restored the previous portable files and launcher.'
        } else {
            if ($script:result -or $script:launches.Count -ne 1 -or $actual.Count -ne $files.Count -or
                $actual.ContainsKey('obsolete.dat')) { throw 'Failed to upgrade the portable application.' }
            foreach ($file in $files.Keys) {
                if ($actual[$file] -ne $files[$file]) { throw "Unexpected replacement: $file" }
            }
            Write-Output 'In-place upgrade verified. User files intact.'
        }
    }
} finally {
    if ([IO.Path]::GetDirectoryName($root) -eq [IO.Path]::GetTempPath().TrimEnd('\') -and
        [IO.Path]::GetFileName($root) -match '^dc-[0-9a-f]{32}$') {
        [IO.Directory]::Delete($root, $true)
    }
}
