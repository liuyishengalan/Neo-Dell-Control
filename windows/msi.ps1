# Build a self-contained MSI directly from the validated portable payload.
param([string]$Payload, [string]$Work, [string]$Cpu, [string]$Version, [string]$OutputPath)
$ErrorActionPreference = 'Stop'
$arch = if ($Cpu -eq 'aarch64') { 'arm64' } else { 'x64' }
$dotnet = (Get-Command dotnet.exe -ErrorAction Stop).Source
$cache = Join-Path $PSScriptRoot '..\build\wix'
New-Item -ItemType Directory -Force -Path $cache | Out-Null
$packages = @{
    'wix' = 'a94dd42ae1fb56b32da180e2173ceda4f0d10b4c8871c5ee59ecb502131a1eb6'
    'wixtoolset.ui.wixext' = 'e92c4ddac5d17f5360291ab856c676e19fd92af14daffb5d5d4b8e1e9c716b47'
}
foreach ($name in $packages.Keys) {
    $package = "$name.4.0.6.nupkg"
    $src = Join-Path $cache $package
    if (!(Test-Path -LiteralPath $src)) {
        $download = Join-Path $Work $package
        Invoke-WebRequest -UseBasicParsing -Uri "https://api.nuget.org/v3-flatcontainer/$name/4.0.6/$package" -OutFile $download
        if ((Get-FileHash -LiteralPath $download).Hash -ne $packages[$name]) { throw "Invalid download: $name" }
        Copy-Item -LiteralPath $download -Destination $src -Force
    }
    if ((Get-FileHash -LiteralPath $src).Hash -ne $packages[$name]) { throw "Invalid cache: $src" }
    [IO.Compression.ZipFile]::ExtractToDirectory($src, "$Work\$name")
}

# A file per component lets WiX derive stable component GUIDs from target paths.
$components = [Collections.Generic.List[string]]::new()
function Write-PayloadDirectory([IO.DirectoryInfo]$Folder) {
    foreach ($item in ($Folder.GetFileSystemInfos() | Sort-Object Name)) {
        $name = [Security.SecurityElement]::Escape($item.Name)
        if ($item -is [IO.DirectoryInfo]) {
            $xml.WriteLine("<Directory Name=""$name"">")
            Write-PayloadDirectory $item
            $xml.WriteLine('</Directory>')
        } else {
            $id = 'File' + $components.Count
            $source = [Security.SecurityElement]::Escape($item.FullName)
            $components.Add("<ComponentRef Id=""$id"" />")
            $xml.WriteLine("<Component Id=""$id"" Guid=""*""><File Source=""$source"" KeyPath=""yes"">")
            if ($item.FullName -eq "$Payload\Dell Control.exe") {
                $xml.WriteLine('<Shortcut Id="StartMenu" Directory="ProgramMenuFolder" Name="Dell Control" Advertise="yes" WorkingDirectory="INSTALLFOLDER" Icon="Control.ico" />')
            }
            $xml.WriteLine('</File></Component>')
        }
    }
}
$xml = [IO.StreamWriter]::new("$Work\payload.wxi")
try {
    $xml.WriteLine('<Include xmlns="http://wixtoolset.org/schemas/v4/wxs">')
    Write-PayloadDirectory (Get-Item -LiteralPath $Payload)
    $xml.WriteLine('</Include>')
} finally { $xml.Dispose() }
$refs = $components -join "`n"
[IO.File]::WriteAllText("$Work\group.wxs", "<Wix xmlns=""http://wixtoolset.org/schemas/v4/wxs""><Fragment><ComponentGroup Id=""Payload"">$refs</ComponentGroup></Fragment></Wix>")
$license = Get-Content -LiteralPath "$Payload\LICENSE" -Raw
$rtf = $license.Replace('\','\\').Replace('{','\{').Replace('}','\}') -replace '\r?\n', '\par '
[IO.File]::WriteAllText("$Work\license.rtf", '{\rtf1\ansi\fs17 ' + $rtf + '}')
$wix = "$Work\wix\tools\net6.0\any\wix.dll"
$ui = "$Work\wixtoolset.ui.wixext\wixext4\WixToolset.UI.wixext.dll"
# Keep the cabinet compiler's scratch files in this build only.
$oldTemp, $oldTmp = $env:TEMP, $env:TMP
try {
    $env:TEMP = $env:TMP = $Work
    & $dotnet $wix build "$PSScriptRoot\installer.wxs" "$Work\group.wxs" -arch $arch -ext $ui -I $Work `
        -d "Version=$Version" -d "License=$Work\license.rtf" -d "Icon=$PSScriptRoot\..\src\control.ico" `
        -intermediateFolder "$Work\obj" -pdbtype none -out "$Work\installer.msi"
    if ($LASTEXITCODE) { throw 'MSI compilation failed.' }
} finally {
    $env:TEMP, $env:TMP = $oldTemp, $oldTmp
}
Move-Item -LiteralPath "$Work\installer.msi" -Destination $OutputPath -Force
