# Compile only the contents of a trusted portable archive, never a live installation.
param([Parameter(Mandatory=$true)][string]$Archive, [string]$ISCC,
      [string]$SigningThumbprint = $env:DELL_SIGNING_THUMBPRINT,
      [string]$TimestampUrl = $env:DELL_TIMESTAMP_URL)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\sign.ps1"
. "$PSScriptRoot\portable.ps1"
$signTool = Get-DellSigningTool $SigningThumbprint $TimestampUrl
$zip = Get-Item -LiteralPath $Archive
if ($zip.Name -notmatch '^dell-control-(\d+\.\d+\.\d+)-([1-9]\d*)-windows-(x86_64|aarch64)\.zip$') {
    throw "Unexpected portable archive name: $($zip.Name)"
}
$version, $revision, $cpu = $Matches[1], $Matches[2], $Matches[3]
$work = Join-Path $zip.DirectoryName ('setup-' + [guid]::NewGuid().ToString('N'))
$payload = Join-Path $work 'app'
New-Item -ItemType Directory -Path $work | Out-Null
try {
    $null = Expand-DellPortable $zip.FullName $payload
    if ($signTool) {
        foreach ($file in 'Dell Control.exe','DellControlBridge.exe','Support\DellSupportView.exe','DellControl.cat') {
            $sig = Get-AuthenticodeSignature -LiteralPath "$payload\$file"
            if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Thumbprint -ne $SigningThumbprint) {
                throw "Unexpected or missing signature on $file"
            }
        }
        if ((Test-FileCatalog -Path "$payload\DellControl.portable" -CatalogFilePath "$payload\DellControl.cat") -ne 'Valid') {
            throw 'Unexpected portable file catalog.'
        }
    } elseif (Test-Path -LiteralPath "$payload\DellControl.cat") {
        throw 'A signed ZIP requires a matching installer signing identity.'
    }
    [IO.File]::Delete("$payload\DellControl.portable")
    [IO.File]::Delete("$payload\DellControl.cat")
    if (!$ISCC) { [IO.File]::WriteAllText("$payload\DellControl.msi-install", $version) }
    foreach ($file in 'Dell Control.exe','DellControlBridge.exe','Support\DellSupportView.exe',
             'Support\WebView2Loader.dll','Qt6Quick.dll','platforms\qwindows.dll','qml\QtQuick\Controls\Basic\qmldir',
             'LICENSE','msvcp140.dll','vcruntime140.dll') {
        if (!(Test-Path -LiteralPath "$payload\$file" -PathType Leaf)) { throw "Portable archive missing $file" }
    }
    $exe = Get-Item -LiteralPath "$payload\Dell Control.exe"
    if ($exe.VersionInfo.ProductVersion -ne "v$version") { throw 'Archive and program versions differ.' }
    $machine = if ($cpu -eq 'aarch64') { 0xAA64 } else { 0x8664 }
    foreach ($file in 'Dell Control.exe','Qt6Core.dll','Support\WebView2Loader.dll','vcruntime140.dll') {
        $reader = [IO.BinaryReader]::new([IO.File]::OpenRead("$payload\$file"))
        try {
            $reader.BaseStream.Position = 60
            $reader.BaseStream.Position = $reader.ReadInt32() + 4
            if ($reader.ReadUInt16() -ne $machine) { throw "Wrong CPU architecture for $file" }
        } finally { $reader.Dispose() }
    }
    if ($ISCC) {
        $lang = Join-Path $PSScriptRoot '..\build\installer-languages'
        New-Item -ItemType Directory -Force -Path $lang | Out-Null
        $hashes = @{
            ChineseSimplified = '7D544B9BB1D142CFA11F2E5D3CC8ABE2E55F8E066C5124E3772675AA236E1278'
            ChineseTraditional = 'AB22B0EBF82969D1C9A7208E0E9F60E5119C0C95B9DACC00EB8E5582C7D3C604'
        }
        foreach ($key in $hashes.Keys) {
            $file = Join-Path $lang "$key.isl"
            if (!(Test-Path -LiteralPath $file)) {
                $url = "https://raw.githubusercontent.com/jrsoftware/issrc/is-6_7_4/Files/Languages/Unofficial/$key.isl"
                Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $file
            }
            if ((Get-FileHash -LiteralPath $file).Hash -ne $hashes[$key]) { throw "Unexpected hash for $file" }
        }
        $output = Join-Path $zip.DirectoryName ($zip.BaseName + '-setup.exe')
        & $ISCC /Q "/DAppVersion=$version" "/DRevision=$revision" "/DCpu=$cpu" "/DPayload=$payload" `
            "/DLangDir=$lang" "/DOutDir=$($zip.DirectoryName)" "/DBaseName=$($zip.BaseName)" "$PSScriptRoot\installer.iss"
        if ($LASTEXITCODE -or !(Test-Path -LiteralPath $output)) { throw 'Inno Setup compilation failed.' }
    } else {
        $output = Join-Path $zip.DirectoryName ($zip.BaseName + ".msi")
        & "$PSScriptRoot\msi.ps1" -Payload $payload -Work $work -Cpu $cpu -Version $version -OutputPath $output
    }
    if ($signTool) { Set-DellSignature $signTool $SigningThumbprint $TimestampUrl $output }
    if ($env:GITHUB_OUTPUT) { "installer=$output" | Out-File -FilePath $env:GITHUB_OUTPUT -Encoding utf8 -Append }
    Write-Host "Installer saved to $output"
} finally {
    if ((Split-Path -Parent (Resolve-Path -LiteralPath $work).Path) -eq $zip.DirectoryName) {
        Remove-Item -LiteralPath $work -Recurse -Force
    }
}
