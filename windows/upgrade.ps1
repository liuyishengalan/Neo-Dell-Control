# Embedded in the elevated GUI. The release supplies only an MSI, never script text.
$ErrorActionPreference = 'Stop'
$msi = $env:DELL_MSI
$directory = [IO.Path]::GetDirectoryName($msi)
try {
    $app = Get-Process -Id ([int]$env:DELL_PID) -ErrorAction SilentlyContinue
    if ($app -and !$app.WaitForExit(30000)) { throw 'Dell Control is still running.' }
    if ((Get-FileHash -LiteralPath $msi -Algorithm SHA256).Hash -ne $env:DELL_SHA256) {
        throw 'MSI verification failed.'
    }
    $installer = [IO.Path]::Combine([Environment]::SystemDirectory, 'msiexec.exe')
    $result = Start-Process -FilePath $installer -ArgumentList ('/i "' + $msi + '" /passive /norestart') -Wait -PassThru
    if ($result.ExitCode -eq 3010) {
        Add-Type -AssemblyName PresentationFramework
        [void][Windows.MessageBox]::Show('Restart Windows to finish the update.', 'Dell Control')
    } elseif ($result.ExitCode -eq 0) {
        Start-Process -FilePath $env:DELL_EXE -WorkingDirectory ([IO.Path]::GetDirectoryName($env:DELL_EXE))
    } elseif ($result.ExitCode -ne 1602) {
        throw ('Windows Installer error ' + $result.ExitCode)
    }
} catch {
    Add-Type -AssemblyName PresentationFramework
    [void][Windows.MessageBox]::Show($_.Exception.Message, 'Dell Control')
} finally {
    [IO.File]::Delete($msi)
    [IO.Directory]::Delete($directory, $false)
}
