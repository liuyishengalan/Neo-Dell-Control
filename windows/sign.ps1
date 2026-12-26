# The private key stays in the Windows certificate store or its hardware provider.
function Get-DellSigningTool([string]$Thumbprint, [string]$TimestampUrl) {
    if (!$Thumbprint) {
        if ($TimestampUrl) { throw 'A timestamp URL requires a signing certificate thumbprint.' }
        Write-Warning 'Unsigned Windows build. No publisher identity will be claimed.'
        return
    }
    if ($Thumbprint -notmatch '^[0-9a-f]{40}$' -or $TimestampUrl -notmatch '^https?://\S+$') {
        throw 'Specify a certificate thumbprint and an RFC 3161 timestamp URL.'
    }
    $cert = Get-ChildItem Cert:\CurrentUser\My -CodeSigningCert |
        Where-Object { $_.Thumbprint -eq $Thumbprint -and $_.HasPrivateKey }
    if (!$cert -or $cert.NotAfter -le (Get-Date) -or $cert.NotBefore -gt (Get-Date)) {
        throw 'The selected code signing identity is unavailable or expired.'
    }
    $tool = Get-Command signtool.exe -CommandType Application -ErrorAction SilentlyContinue |
        Select-Object -First 1 -ExpandProperty Source
    if (!$tool) {
        $base = [Environment]::GetFolderPath('ProgramFilesX86')
        $tool = Get-ChildItem "$base\Windows Kits\10\bin\*\x64\signtool.exe" |
            Sort-Object FullName -Descending | Select-Object -First 1 -ExpandProperty FullName
    }
    if (!$tool) { throw 'Install the Windows SDK signing tools.' }
    return $tool
}

function Set-DellSignature([string]$Tool, [string]$Thumbprint, [string]$TimestampUrl, [string]$File) {
    if (!$Tool) { throw 'Missing signing tool.' }
    & $Tool sign /sha1 $Thumbprint /fd SHA256 /tr $TimestampUrl /td SHA256 $File
    if ($LASTEXITCODE) { throw "Signing failed for $File" }
    & $Tool verify /pa /all /tw $File
    if ($LASTEXITCODE) { throw "Signature verification failed for $File" }
    $sig = Get-AuthenticodeSignature -LiteralPath $File
    if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Thumbprint -ne $Thumbprint -or !$sig.TimeStamperCertificate) {
        throw "Unexpected signing or timestamp identity for $File"
    }
}
