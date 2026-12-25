param([switch]$Check,[switch]$Stage)
$ErrorActionPreference="Stop"
Push-Location $PSScriptRoot
try {
  $fx="$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319"
  $flags=@('/nologo','/target:winexe','/optimize+','/platform:x64','/codepage:65001','/resource:..\gui\laptop-placeholder.png,laptop-placeholder.png','/resource:dell.path,dell.path','/r:System.Management.dll','/r:System.Xaml.dll',"/lib:$fx\WPF",'/r:PresentationFramework.dll','/r:PresentationCore.dll','/r:WindowsBase.dll','/r:UIAutomationTypes.dll','/r:System.Drawing.dll','/r:System.Windows.Forms.dll')
  if($Check -or $Stage){New-Item -ItemType Directory -Path ..\checks -Force | Out-Null}
  foreach($item in 'en','fr','es','zh-Hans','zh-Hant','DellSupport'){
    $flags+="/resource:Resources\$item.xml,$item.xml"
  }
  if($Check){$flags+='/resource:Resources\Fixtures.xml,Fixtures.xml'}
  if(Test-Path control.ico){$flags+='/win32icon:control.ico'}
  if($Check){$flags+='/win32manifest:app.manifest';$flags+='/define:CHECK';$flags+='/out:..\checks\Check.exe'}else{$flags+='/win32manifest:admin.manifest';$flags+=if($Stage){'/out:..\checks\Dell Control.new.exe'}else{'/out:..\Dell Control.exe'}}
  & "$fx\csc.exe" @flags App.cs Locale.cs LanguageMenu.cs WindowFrame.cs Shell.cs Device.cs SupportData.cs Hardware.cs EnergyMeter.cs Gpu.cs Graphics.cs Pages.cs Rpm.cs FanCurve.cs Check.cs
  if($LASTEXITCODE){throw "Build failed"}
  if(!$Check -and !$Stage){& .\support-build.ps1}
} finally {Pop-Location}
