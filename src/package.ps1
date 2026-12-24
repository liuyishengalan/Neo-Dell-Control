param([switch]$Stage)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
$base=Split-Path -Parent $PSScriptRoot
$output=Join-Path (Split-Path -Parent $base) 'Dell-Control-Windows-x64.zip'
New-Item -ItemType Directory -Path (Join-Path $base 'checks') -Force | Out-Null
$temp=Join-Path $base ('checks\'+[Guid]::NewGuid().ToString()+'.zip')
$files=@(
    'Dell Control.exe','README.md','LICENSE',
    'docs\DellControlProMax16Plus.png','docs\DellControlProMax16Plus_2.png',
    'docs\DellControlProMax16Plus_3.png','docs\DellControlProMax16Plus_4.png',
    'docs\DellControlProMax16Plus_5.png',
    'Support\DellSupportView.exe','Support\Microsoft.Web.WebView2.Core.dll',
    'Support\Microsoft.Web.WebView2.Wpf.dll','Support\WebView2Loader.dll',
    'Support\LICENSE.txt','Support\NOTICE.txt'
)
$expected=@{}
$zip=[IO.Compression.ZipFile]::Open($temp,'Create')
try {
    foreach($file in $files){
        $target='Dell Control/'+$file.Replace('\','/')
        $path=Join-Path $base $file
        if($file -eq 'Dell Control.exe'){
            if($Stage){$path=Join-Path $base 'checks\Dell Control.new.exe'}
            if (![Text.Encoding]::UTF8.GetString([IO.File]::ReadAllBytes($path)).Contains('level="requireAdministrator"')){throw 'Expected administrator manifest'}
        }
        $expected[$target]=(Get-FileHash -Algorithm SHA256 -LiteralPath $path).Hash
        [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip,$path,$target)|Out-Null
    }
} finally {$zip.Dispose()}
$read=[IO.Compression.ZipFile]::OpenRead($temp)
try {
    if ($read.Entries.Count -ne $files.Count){throw 'Wrong file count'}
    foreach($item in $read.Entries){
        $stream=$item.Open()
        try {
            if((Get-FileHash -Algorithm SHA256 -InputStream $stream).Hash -ne $expected[$item.FullName]){throw 'Archive mismatch'}
        } finally {$stream.Dispose()}
    }
} finally {$read.Dispose()}
if(Test-Path -LiteralPath $output){
    $backup=Join-Path $base 'checks\previous.zip'
    [IO.File]::Replace($temp,$output,$backup)
}else{[IO.File]::Move($temp,$output)}
Get-Item -LiteralPath $output | Select-Object FullName,Length
