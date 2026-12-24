$ErrorActionPreference='Stop'
Push-Location $PSScriptRoot
try {
[xml]$testStrings=Get-Content -LiteralPath Resources\zh-Hans.xml -Raw -Encoding UTF8
$refusalHint=$testStrings.SelectSingleNode("//text[@id='StageRejectedHint']").InnerText -f 2,3
$abnormalRpm=$testStrings.SelectSingleNode("//text[@id='AbnormalRpm']").InnerText
$unconfirmed=$testStrings.SelectSingleNode("//text[@id='TargetUnconfirmed']").InnerText -f 1,3428,65535
Set-Location ..; & .\src\build.ps1 -Check; if(-not $?){exit 1}
Set-Location checks
function Start-RenderTest([string]$opt) {
 if(Test-Path -LiteralPath error.txt){Move-Item -LiteralPath error.txt -Destination previous-error.log -Force}
 $p=[Diagnostics.ProcessStartInfo]::new((Resolve-Path Check.exe).Path,$opt); $p.UseShellExecute=$false;$p.WorkingDirectory=$pwd.Path; $p.WindowStyle='Hidden';$test=[Diagnostics.Process]::Start($p);if (-not $test.WaitForExit(45000)){throw "timeout"}; if($test.ExitCode -ne 0 -or (Test-Path error.txt)){ throw "Render or logic checks failed" }
}
Start-RenderTest ''
Get-Content report.txt

Start-RenderTest '--dark'
Get-Content report.txt
function Test-Session([string]$type) {
 $p=[Diagnostics.ProcessStartInfo]::new((Resolve-Path Check.exe).Path,"--guard 70 3 10 0 2,1 0_1_2_3_4_5_6_7-0_0_2800_3900-1_0_2800_3900");$p.UseShellExecute=$false; $p.RedirectStandardInput=$true; $p.RedirectStandardOutput=$true;$p.WindowStyle="Hidden";$p.CreateNoWindow=$true;
 if ($type -in 'pro-refuse','pro-new'){
   $p.EnvironmentVariables['DC_TEST_PROMAX']='yes'
   $p.EnvironmentVariables['DC_TEST_HOT']='yes'
   $p.Arguments='--guard 70 3 10 1 3,3,3 0_1_2_3_4_5_6_7-0_0_2100_3100_4300-1_0_2100_3100_4300-2_0_2100_3100_4300'
   if($type -eq 'pro-refuse'){$p.EnvironmentVariables['DC_TEST_REFUSAL']='yes'}
 }
 if ($type -in 'zero','zero-hot'){
   $p.Arguments=$p.Arguments.Replace(' 2,1 ',' 0,0 ')
   $p.EnvironmentVariables['DC_TEST_ZERO']='yes'
   if($type -eq 'zero-hot'){$p.EnvironmentVariables['DC_TEST_HOT']='yes'}
 }
 if ($type -eq 'refusal') {$p.EnvironmentVariables['DC_TEST_REFUSAL']='yes'}
 if ($type -eq 'hot') {$p.EnvironmentVariables['DC_TEST_HOT']='yes'}
 $guard=[Diagnostics.Process]::Start($p);$guard.StandardInput.WriteLine('beat')
 if ($type -in 'pro-refuse','pro-new') {Start-Sleep -Milliseconds 2700; $guard.StandardInput.Close()}
 if ($type -in 'hot','zero-hot') {Start-Sleep -Milliseconds 3900; $guard.StandardInput.Close()}
 if ($type -eq 'cancel') { Start-Sleep -Milliseconds 1400; $guard.StandardInput.Close() }
 if ($type -in 'timer','zero') {for($x=0;$x -lt 12;$x++){if ($guard.HasExited){break};$guard.StandardInput.WriteLine('beat');Start-Sleep -Seconds 1}}
 if (-not $guard.WaitForExit(9500)){throw 'timeout'}
 $output=$guard.StandardOutput.ReadToEnd()
 if($type -in 'zero','zero-hot'){
    if($guard.ExitCode -ne 0 -or $output.Contains('!') -or $output -notmatch '(?s)take.*set0=0.*set1=0.*restored'){throw "Stage 0 failure $output"}
    if($type -eq 'zero-hot' -and $output -match 'set[01]=2'){throw "Stage 0 protection failed $output"}
    if($type -eq 'zero' -and (($output -split 'set0=0').Count -ne 2 -or $output -notmatch '2420,0,')){throw "Stage 0 monitor failed $output"}
    "$type passed";return
 }
 if ($type -in 'pro-refuse','pro-new'){
    $logline=($output -split '\r?\n' | Where-Object { $_.StartsWith('#') })
    $proTrace=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($logline.Substring(1)))
    if($type -eq 'pro-refuse'){
       $reason=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String(($output -split '\r?\n' | Where-Object { $_.StartsWith('!') }).Substring(1)))
       if($reason -ne $refusalHint){throw "Missing slider hint $reason"}
       if($guard.ExitCode -ne 0 -or $proTrace -notmatch 'EBX=0x0301 EAX=0x0000FFFF' -or ($proTrace -split 'EBX=0x0301').Count -ne 2 -or $output -notmatch 'restored' -or $output -match '@saved|@error' -or !$output.Contains('!')){throw "Pro Max refusal failed $output"}
       'Guard: fan 2 stage 3 refused once, restored without persistence';return
    }
    if($proTrace -notmatch 'Fan 1 request=3 readback=3' -or $output.Contains('!')){throw "Missing Pro Max readback $output"}
    if($type -eq 'pro-new'){
       if($guard.ExitCode -ne 0 -or $output -notmatch '(?s)set0=3.*set1=3.*set2=3.*restored'){throw "Pro Max unrestricted failed $output"}
       'Guard: Pro Max without a rejection uses 3/3/3 and restores';return
    }
    return
 }
 if ($type -eq 'refusal'){
    $parts=$output -split '\r?\n'
    $reason=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String(($parts | Where-Object { $_.StartsWith('!') }).Substring(1)))
    $trace=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String(($parts | Where-Object { $_.StartsWith('#') }).Substring(1)))
    if ($guard.ExitCode -ne 0 -or $output -notmatch 'restored' -or $reason -notmatch '2.+1' -or $trace -notmatch '0x0101.+0x0000FFFF'){throw 'rejection test failed'}
    "rejection and restore passed $trace"
    return
 }
 if ($type -eq 'cancel' -and !(($output -split '\r?\n') | Where-Object { ($_ -split ',').Count -eq 45 })){throw 'Legacy sample format'}
 if ($type -eq 'hot' -and ($output -match 'set1=2' -or ($output -split 'set0=2').Count -ne 2)){throw 'boost or recovery failed'}
 "$type $($guard.ExitCode)";if ($guard.ExitCode -ne 0 -or $output -notmatch 'restored' -or $output -notmatch 'set0=2' -or $output -notmatch 'set1=1'){throw 'guard failed'}
}
function Test-RpmSession([string]$scenario) {
 $targets=if($scenario -eq 'invalid'){'3901,0'}else{'3428,0'}
 $info=[Diagnostics.ProcessStartInfo]::new((Resolve-Path Check.exe).Path,"--guard 70 3 30 0 2,2 0_1_2_3_4_5_6_7-0_0_2800_3900-1_0_2800_3900 rpm=$targets")
 $info.UseShellExecute=$false;$info.RedirectStandardInput=$true;$info.RedirectStandardOutput=$true;$info.WindowStyle='Hidden';$info.CreateNoWindow=$true
 $info.EnvironmentVariables['DC_TEST_RPM']=$scenario
 if($scenario -eq 'low-zero'){
    $info.Arguments=$info.Arguments.Replace(' 2,2 ',' 2,0 ').Replace('rpm=3428,0','rpm=1800,0')
    $info.EnvironmentVariables['DC_TEST_HOT']='yes'
 }
 if($scenario -eq 'stop-hot'){$info.Arguments=$info.Arguments.Replace('rpm=3428,0','speed=0,s')}
 if($scenario -in 'stop-hot','overheat'){$info.EnvironmentVariables['DC_TEST_HOT']='yes'}
 $worker=[Diagnostics.Process]::Start($info)
 try {
    $worker.StandardInput.WriteLine('beat')
    if($scenario -in 'overheat','low-zero','stop-hot'){Start-Sleep -Milliseconds 4300;$worker.StandardInput.Close()}
    if($scenario -eq 'drift'){
       for($n=0;$n -lt 19;$n++){if($worker.WaitForExit(1000)){break};$worker.StandardInput.WriteLine('beat')}
    }
    if(!$worker.WaitForExit(8000)){throw "RPM timeout $scenario"}
    $output=$worker.StandardOutput.ReadToEnd()
    if($scenario -eq 'low-zero'){
       if($worker.ExitCode -ne 0 -or $output.Contains('!') -or $output -match 'set[01]=2' -or $output -notmatch '(?s)rpm0=1800.*set1=0.*restored' -or $output.Contains('rpm1=')){throw "Low RPM and zero failed $output"}
    }elseif($scenario -eq 'stop-hot'){
       if($worker.ExitCode -ne 0 -or $output.Contains('!') -or $output.Contains('set0=2') -or $output -notmatch '(?s)rpm0=0.*restored' -or $output.Contains('set0=0')){throw "Stop RPM and protection failed $output"}
    }elseif($scenario -eq 'invalid'){
       if($worker.ExitCode -ne 4 -or $output.Contains('take')){throw "Invalid target accepted"}
    }else{
       if($worker.ExitCode -ne 0 -or $output -notmatch '(?s)take.*set1=2.*rpm0=3428.*restored'){throw "RPM session failed $scenario $output"}
       if($scenario -eq 'overheat'){
           if($output.Contains('set0=2') -or ($output -split 'rpm0=').Count -ne 2 -or $output.Contains('!')){throw "RPM overheat failed $output"}
       }else{
           if(($output -split 'rpm0=').Count -ne 2 -or !$output.Contains('!')){throw "RPM abort failed $scenario $output"}
           $reason=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String((($output -split '\r?\n')|Where-Object { $_.StartsWith('!') }).Substring(1)))
           if(($scenario -eq 'drift' -and $reason -notmatch '3428.+2800') -or ($scenario -eq 'stall' -and !$reason.Contains($abnormalRpm)) -or ($scenario -eq 'reject' -and $reason -ne $unconfirmed)){throw "$scenario $reason"}
       }
    }
    "RPM $scenario passed"
 }finally{$worker.Dispose()}
}
function Test-LiveSession {
 $stamp='0_1_2_3_4_5_6_7-0_0_2800_3900-1_0_2800_3900'
 $info=[Diagnostics.ProcessStartInfo]::new((Resolve-Path Check.exe).Path,"--guard-v2 70 3 0 0 2,2 $stamp rpm=110,0")
 $info.UseShellExecute=$false;$info.RedirectStandardInput=$true;$info.RedirectStandardOutput=$true;$info.WindowStyle='Hidden';$info.CreateNoWindow=$true
 $info.EnvironmentVariables['DC_TEST_RPM']='floor'
 $worker=[Diagnostics.Process]::Start($info)
 $trace=[Text.StringBuilder]::new()
 function Read-GuardSample([string]$instruction) {
    $worker.StandardInput.WriteLine('beat')
    if($instruction){$worker.StandardInput.WriteLine($instruction)}
    while($true){
       $read=$worker.StandardOutput.ReadLineAsync()
       if(!$read.Wait(4500) -or $null -eq $read.Result){throw "Live session lost: $trace"}
       $line=$read.Result
       [void]$trace.AppendLine($line)
       if($line.StartsWith('!') -or $line -eq 'restored'){throw "Unexpected recovery: $trace"}
       if(($line -split ',').Count -eq 46){return $line -split ','}
    }
 }
 try{
    $worker.StandardInput.AutoFlush=$true
    for($i=0;$i -lt 17;$i++){$reading=Read-GuardSample ''}
    if($reading[10] -ne '287' -or $reading[42] -ne '-1' -or $reading[44] -ne '1'){throw "Low RPM hold failed: $trace"}
    $reading=Read-GuardSample "plan 70 3 30 0 2,2 $stamp rpm=1900,0"
    $initial=[int]$reading[42]
    $reading=Read-GuardSample 'mode 1'
    $reading=Read-GuardSample "plan 70 3 30 0 2,2 $stamp rpm=2200,0"
    if([int]$reading[42] -ge $initial -or $initial -lt 29){throw "Timer reset on mode or fan edit: $trace"}
    $reading=Read-GuardSample "plan 70 3 0 0 2,2 $stamp rpm=5000,0"
    if([int]$reading[42] -le 0){throw 'Invalid plan changed deadline'}
    $reading=Read-GuardSample 'mode 3'
    $reading=Read-GuardSample "plan 70 3 0 0 1,2 $stamp"
    if($reading[42] -ne '-1'){throw 'Timer not cancelled'}
    $reading=Read-GuardSample "plan 70 3 0 1 2,2 $stamp"
    $map='r25:1200,40:1500,50:1800,60:2400,70:3200,78:3700,85:3900/s25:2800,40:2800,50:3900,60:3900,70:3900,78:3900,85:3900'
    $reading=Read-GuardSample "plan 70 3 0 1 2,2 $stamp map=$map"
    $invalidMap=$map.Replace('25:1200','25:-1')
    $reading=Read-GuardSample "plan 70 3 0 1 2,2 $stamp map=$invalidMap"
    if($reading[10] -ne '2040' -or $reading[27] -ne '2' -or $trace.ToString() -notmatch '(?s)set1=2.*rpm0=2040.*@applied.*@invalid'){throw "Mapped curve and invalid rejection: $trace"}
    $reading=Read-GuardSample "plan 70 3 0 0 1,1 $stamp"
    $reading=Read-GuardSample "plan 70 3 0 0 2,2 $stamp speed=0,s"
    $reading=Read-GuardSample ''
    if($reading[10] -ne '0' -or $reading[45] -ne '0' -or $trace.ToString() -notmatch 'rpm0=0'){throw "Zero RPM request failed $trace"}
    $reading=Read-GuardSample "plan 70 3 0 0 2,2 $stamp"
    if($reading[45] -ne '1'){throw "Full speed flag $trace"}
    $worker.StandardInput.Close()
    if(!$worker.WaitForExit(5000)){throw 'No restore on shutdown'}
    [void]$trace.Append($worker.StandardOutput.ReadToEnd())
    $log=$trace.ToString()
    if($worker.ExitCode -ne 0 -or ($log -split 'restored').Count -ne 2 -or ($log -split 'rpm0=110').Count -ne 2 -or $log.Contains('rpm0=5000') -or $log -notmatch '(?s)rpm0=1900.*@applied.*profile=1.*rpm0=1900.*@mode 1.*rpm0=2200.*@invalid.*profile=3.*rpm0=2200.*@modeError.*set0=1.*@applied.*set1=1.*@applied.*restored'){throw "Live plan/profile validation: $log"}
    'Live session: 110/287 held, timer on/off, edits, profile success/refusal, settings retained and exit restoration passed'
 }finally{
    try{$worker.StandardInput.Close()}catch{}
    $worker.Dispose()
 }
}
Test-LiveSession
Test-Session 'zero-hot'
Test-Session 'zero'
Test-RpmSession 'stop-hot'
Test-RpmSession 'low-zero'
Test-RpmSession 'invalid'
Test-RpmSession 'overheat'
Test-RpmSession 'reject'
Test-RpmSession 'stall'
Test-RpmSession 'drift'
Test-Session 'pro-refuse'
Test-Session 'pro-new'
Test-Session 'refusal'
Test-Session 'hot'
Test-Session 'cancel'
Test-Session 'pulse loss'
Test-Session 'timer'
} finally {Pop-Location}
