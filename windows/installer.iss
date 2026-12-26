#define AppName "Dell Control"
#define ExeName "Dell Control.exe"
#define ProjectUrl "https://github.com/liuyishengalan/Neo-Dell-Control"

[Setup]
AppId={{4E03C12E-74A2-4A3F-9E92-A94D04A9EE07}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher=Yisheng Liu
AppPublisherURL={#ProjectUrl}
AppSupportURL={#ProjectUrl}/issues
AppUpdatesURL={#ProjectUrl}/releases
AppCopyright=Copyright (C) 2026 Yisheng Liu
VersionInfoVersion={#AppVersion}.{#Revision}
VersionInfoProductVersion={#AppVersion}.0
VersionInfoDescription={#AppName} Setup ({#Cpu})
DefaultDirName={autopf}\{#AppName}
DisableDirPage=yes
DisableProgramGroupPage=yes
PrivilegesRequired=admin
#if Cpu == "aarch64"
ArchitecturesAllowed=arm64
ArchitecturesInstallIn64BitMode=arm64
MinVersion=10.0.22000
AppVerName={#AppName} {#AppVersion} (ARM64 Beta)
#else
ArchitecturesAllowed=x64os
ArchitecturesInstallIn64BitMode=x64os
MinVersion=10.0.17763
#endif
AppMutex=Global\DellControlQt.Running
CloseApplications=no
RestartApplications=no
UninstallDisplayIcon={app}\{#ExeName}
SetupIconFile=..\src\control.ico
WizardStyle=modern dynamic
OutputDir={#OutDir}
OutputBaseFilename={#BaseName}-setup
Compression=lzma2/fast
SolidCompression=yes
SetupLogging=no
ChangesAssociations=no
UsePreviousTasks=yes
ShowLanguageDialog=auto

[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"
Name: "zhcn"; MessagesFile: "{#LangDir}\ChineseSimplified.isl"
Name: "zhtw"; MessagesFile: "{#LangDir}\ChineseTraditional.isl"
Name: "fr"; MessagesFile: "compiler:Languages\French.isl"
Name: "es"; MessagesFile: "compiler:Languages\Spanish.isl"

[Messages]
en.SetupAppRunningError=Exit %1 from the system tray to return fan control to the BIOS, then click OK.
en.UninstallAppRunningError=Exit %1 from the system tray before uninstalling, then click OK.
zhcn.SetupAppRunningError=请先从系统托盘退出 %1，确认风扇已交由 BIOS 管理，再单击“确定”。
zhcn.UninstallAppRunningError=请先从系统托盘退出 %1，再单击“确定”继续卸载。
zhtw.SetupAppRunningError=請先從系統匣結束 %1，確認風扇已交由 BIOS 管理，再按「確定」。
zhtw.UninstallAppRunningError=請先從系統匣結束 %1，再按「確定」繼續解除安裝。
fr.SetupAppRunningError=Quittez %1 depuis la zone de notification pour rendre le contrôle des ventilateurs au BIOS, puis cliquez sur OK.
fr.UninstallAppRunningError=Quittez %1 depuis la zone de notification, puis cliquez sur OK pour désinstaller.
es.SetupAppRunningError=Salga de %1 desde la bandeja del sistema para devolver el control de los ventiladores al BIOS y pulse Aceptar.
es.UninstallAppRunningError=Salga de %1 desde la bandeja del sistema y pulse Aceptar para desinstalar.

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; Flags: unchecked

[Files]
Source: "{#Payload}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs

[Icons]
Name: "{commonprograms}\{#AppName}"; Filename: "{app}\{#ExeName}"; WorkingDir: "{app}"
Name: "{commondesktop}\{#AppName}"; Filename: "{app}\{#ExeName}"; WorkingDir: "{app}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#ExeName}"; WorkingDir: "{app}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: postinstall nowait skipifsilent unchecked shellexec

[Code]
// Pass no user-controlled path as PowerShell source. Only clean up sign-in
// tasks with the exact action and description registered by startup.ps1.
procedure CurUninstallStepChanged(Step: TUninstallStep);
var
  Script: String;
  ExitCode: Integer;
begin
  if Step <> usUninstall then Exit;
  Script :=
    '$ErrorActionPreference = ''Stop''; ' +
    'Import-Module (Join-Path $PSHOME ''Modules\ScheduledTasks\ScheduledTasks.psd1''); ' +
    '$exe = Join-Path ([Environment]::CurrentDirectory) ''Dell Control.exe''; ' +
    'foreach ($t in Get-ScheduledTask -TaskPath ''\'') { ' +
    'if ($t.TaskName -like ''Dell Control - S-1-*'' -and ' +
    '$t.Description -eq ''Start Dell Control in the notification area at sign-in.'' -and ' +
    '$t.Actions.Count -eq 1 -and $t.Actions[0].Execute -eq $exe -and ' +
    '$t.Actions[0].Arguments -eq ''--tray'') { ' +
    'Unregister-ScheduledTask -InputObject $t -Confirm:$false } }';
  if not Exec(ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe'),
      '-NoProfile -NonInteractive -Command "' + Script + '"',
      ExpandConstant('{app}'), SW_HIDE, ewWaitUntilTerminated, ExitCode) or (ExitCode <> 0) then
    Log('Could not clean up the sign-in task: ' + IntToStr(ExitCode))
  else
    Log('Checked sign-in tasks for this installation.');
end;
