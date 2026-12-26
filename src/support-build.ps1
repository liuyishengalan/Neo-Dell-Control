param([string]$OutputFile="..\Support\DellSupportView.exe", [ValidateSet('x64','anycpu')][string]$Platform='x64')
$ErrorActionPreference="Stop"
Push-Location $PSScriptRoot
try {
  $fx="$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319"
  $flags=@('/nologo','/target:winexe','/optimize+',"/platform:$Platform",'/codepage:65001','/r:System.Management.dll','/r:System.Xaml.dll',"/lib:$fx\WPF",'/r:PresentationFramework.dll','/r:PresentationCore.dll','/r:WindowsBase.dll','/r:System.Web.Extensions.dll','/r:..\Support\Microsoft.Web.WebView2.Core.dll','/r:..\Support\Microsoft.Web.WebView2.Wpf.dll','/win32manifest:app.manifest','/win32icon:control.ico')
  foreach($item in 'en','fr','es','zh-Hans','zh-Hant','DellSupport'){
    $flags+="/resource:Resources\$item.xml,$item.xml"
  }
  $flags+="/out:$OutputFile"
  & "$fx\csc.exe" @flags SupportView.cs SupportData.cs Locale.cs WindowFrame.cs
  if($LASTEXITCODE){throw "Build failed"}
} finally {Pop-Location}
