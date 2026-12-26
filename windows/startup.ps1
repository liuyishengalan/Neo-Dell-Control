# Embedded in the Qt application. Inputs are data, never interpolated PowerShell.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
Import-Module (Join-Path $PSHOME 'Modules\ScheduledTasks\ScheduledTasks.psd1')
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$name = 'Dell Control - ' + $identity.User.Value
$description = 'Start Dell Control in the notification area at sign-in.'
$exe = $env:DELL_CONTROL_EXE
$mode = $env:DELL_CONTROL_STARTUP
function Get-DellLogonTask {
    try {
        $item = Get-ScheduledTask -TaskPath '\' -TaskName $name
    } catch {
        if ($_.CategoryInfo.Category -eq 'ObjectNotFound') { return $null }
        throw
    }
    if ($item -and $item.Description -ne $description) { throw 'Task name conflict' }
    return $item
}
$task = Get-DellLogonTask
if ($mode -eq 'on') {
    if (!(Test-Path -LiteralPath $exe -PathType Leaf) -or $exe.StartsWith('\\') -or $exe.Contains('%')) {
        throw 'A local application path is required'
    }
    $options = @{
        TaskName = $name
        TaskPath = '\'
        Description = $description
        Action = New-ScheduledTaskAction -Execute $exe -Argument '--tray' -WorkingDirectory (Split-Path -LiteralPath $exe)
        Trigger = New-ScheduledTaskTrigger -AtLogOn -User $identity.Name
        Principal = New-ScheduledTaskPrincipal -UserId $identity.Name -LogonType Interactive -RunLevel Highest
        Settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew
    }
    Register-ScheduledTask @options -Force:([bool]$task) | Out-Null
    $task = Get-DellLogonTask
} elseif ($mode -eq 'off' -and $task) {
    Unregister-ScheduledTask -TaskName $name -TaskPath '\' -Confirm:$false
    $task = Get-DellLogonTask
}
$result = 'off'
if ($task -and $task.Settings.Enabled) {
    $result = 'other'
    if ($task.Actions.Count -eq 1 -and $task.Actions[0].Execute -eq $exe -and
        $task.Actions[0].Arguments -eq '--tray' -and $task.Triggers.Count -eq 1 -and
        $task.Triggers[0].Enabled -and $task.Triggers[0].CimClass.CimClassName -eq 'MSFT_TaskLogonTrigger' -and
        $task.Principal.RunLevel -eq 'Highest') { $result = 'on' }
}
if ($mode -ne 'status' -and $result -ne $mode) { throw 'Task verification failed' }
Write-Output $result
