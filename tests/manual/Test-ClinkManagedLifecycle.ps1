#Requires -Version 5.1
[CmdletBinding()]
param([string]$ClinkExe = 'C:\Tools\clink\clink_x64.exe')
$ErrorActionPreference='Stop'
$root=(Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$manager=Join-Path $root 'integrations/shellhooks/Manage-NoNappClink.ps1'
$agent=Join-Path $root 'src/NoNapp.Agent/bin/Release/net10.0-windows/NoNapp.Agent.exe'
$cli=Join-Path $root 'src/NoNapp.Cli/bin/Release/net10.0-windows/NoNapp.Cli.exe'
$installed=Join-Path $env:LOCALAPPDATA 'Programs/NoNapp/NoNapp.Cli.exe'
foreach($f in @($manager,$agent,$cli,$ClinkExe)){if(-not (Test-Path -LiteralPath $f -PathType Leaf)){throw "Missing file: $f"}}
$clink=(Resolve-Path -LiteralPath $ClinkExe).Path
if((Split-Path $clink -Leaf) -notmatch '^clink_(x64|x86)\.exe$'){throw 'Use portable clink_x64.exe or clink_x86.exe.'}
$temp=Join-Path $env:TEMP ('NoNapp-ClinkLifecycle-'+[guid]::NewGuid().ToString('N'))
$scripts=Join-Path $temp 'scripts'
$state=Join-Path $temp 'state'
$profile=Join-Path $temp 'profile'
$cmdPath=Join-Path $temp 'start.cmd'
$oldCli=[Environment]::GetEnvironmentVariable('NONAPP_CLI_PATH','Process')
$oldTrace=[Environment]::GetEnvironmentVariable('NONAPP_CLINK_TRACE','Process')
$oldPath=[Environment]::GetEnvironmentVariable('CLINK_PATH','Process')
$oldAutorun=[Environment]::GetEnvironmentVariable('CLINK_NOAUTORUN','Process')
$installedWasRunning=$false; $featureStarted=$false; $managed=$false; $finished=$false; $cmd=$null
try {
 [void][IO.Directory]::CreateDirectory($scripts)
 [void][IO.Directory]::CreateDirectory($profile)
 foreach($p in @($clink,$scripts,$profile,$temp)){if($p.IndexOfAny([char[]]'"%!') -ge 0){throw 'Unsupported CMD metacharacters in test paths.'}}
 if(Test-Path -LiteralPath $installed){
  $status=(& $installed status|Out-String).Trim()
  if($LASTEXITCODE -ne 0){throw 'Installed CLI status failed.'}
  if($status -eq 'Agent: RUNNING'){$installedWasRunning=$true; & $installed stop|Out-Host; if($LASTEXITCODE -ne 0){throw 'Installed agent did not stop.'}}
 }
 $proc=Start-Process -FilePath $agent -WorkingDirectory (Split-Path $agent -Parent) -PassThru
 $featureStarted=$true
 $ready=$false
 for($n=0;$n -lt 40;$n++){if((& $cli status|Out-String).Trim() -eq 'Agent: RUNNING'){$ready=$true;break};if($proc.HasExited){break};Start-Sleep -Milliseconds 150}
 $proc.Dispose()
 if(-not $ready){throw 'Feature agent did not become ready.'}
 & $manager -Action Enable -ScriptsDirectory $scripts -StateRoot $state -CliPath $cli
 $managed=$true
 if((-not [IO.File]::Exists((Join-Path $scripts 'nonapp-managed.lua'))) -or ((& $manager -Action Status -ScriptsDirectory $scripts -StateRoot $state|Out-String) -notmatch 'ENABLED')){throw 'Manager did not enable script.'}
 [Environment]::SetEnvironmentVariable('NONAPP_CLI_PATH',$null,'Process') # prove embedded CLI path works
 [Environment]::SetEnvironmentVariable('NONAPP_CLINK_TRACE','1','Process')
 [Environment]::SetEnvironmentVariable('CLINK_NOAUTORUN','1','Process')
 [Environment]::SetEnvironmentVariable('CLINK_PATH',$profile,'Process')
 $lines=@('@echo off',('"'+$clink+'" inject --scripts "'+$scripts+'" --profile "'+$profile+'"'),'if errorlevel 1 echo [NoNapp test] CLINK INJECTION FAILED','echo [NoNapp test] Managed Clink live lifecycle test','echo [NoNapp test] Expected: [NoNapp test] Clink hook active','echo [NoNapp test] Run timeout /t 45 /nobreak, then check elevated powercfg /requests','echo [NoNapp test] Type exit to close this temporary CMD')
 $lines|Set-Content -LiteralPath $cmdPath -Encoding ASCII
 Write-Host '[test] Starting disposable CMD with managed Clink Lua; no registry/AutoRun/PATH edits.'
 $cmd=Start-Process -FilePath "$env:WINDIR\System32\cmd.exe" -ArgumentList ('/D /K ""'+$cmdPath+'""') -WorkingDirectory $root -PassThru
 Write-Host '[test] A/B/C: SYSTEM None at idle; held while timeout /t 45 /nobreak runs; None when idle again.'
 Write-Host '[test] Verify the Clink hook-active banner in CMD. Type exit in that CMD when finished.'
 $cmd.WaitForExit()
 $cmd.Dispose();$cmd=$null
 & $manager -Action Disable -ScriptsDirectory $scripts -StateRoot $state
 $managed=$false
 if([IO.File]::Exists((Join-Path $scripts 'nonapp-managed.lua'))){throw 'Managed Lua still exists after Disable.'}
 if(((& $manager -Action Status -ScriptsDirectory $scripts -StateRoot $state)|Out-String) -notmatch 'DISABLED'){throw 'Manager did not report DISABLED.'}
 Write-Host '[PASS] Managed Clink Lua enabled for disposable CMD then removed after exit.'
 Write-Host '[test] Power-state A/B/C and Clink banner require operator confirmation; this script does not automatically certify those observations.'
 $finished=$true
} finally {
 if($cmd){try{if(-not $cmd.HasExited){$cmd.Kill();$cmd.WaitForExit()}}catch{}finally{$cmd.Dispose()}}
 if($managed){try{& $manager -Action Disable -ScriptsDirectory $scripts -StateRoot $state|Out-Host}catch{Write-Warning "Temporary Clink Disable failed: $($_.Exception.Message)"}}
 if($featureStarted){try{& $cli stop|Out-Host}catch{Write-Warning 'Feature agent shutdown failed.'}}
 if($installedWasRunning){
  Write-Host '[test] Restoring installed agent.'
  try{$restore=Start-Process -FilePath $installed -ArgumentList 'start' -WorkingDirectory (Split-Path $installed -Parent) -PassThru;$restore.Dispose();$ok=$false;for($i=0;$i -lt 40;$i++){if((& $installed status|Out-String).Trim() -eq 'Agent: RUNNING'){$ok=$true;break};Start-Sleep -Milliseconds 150};if($ok){Write-Host '[test] Installed agent restored: RUNNING'}else{Write-Warning 'Installed agent restoration not confirmed.'}}catch{Write-Warning "Restoration error: $($_.Exception.Message)"}
 }
 [Environment]::SetEnvironmentVariable('NONAPP_CLI_PATH',$oldCli,'Process')
 [Environment]::SetEnvironmentVariable('NONAPP_CLINK_TRACE',$oldTrace,'Process')
 [Environment]::SetEnvironmentVariable('CLINK_PATH',$oldPath,'Process')
 [Environment]::SetEnvironmentVariable('CLINK_NOAUTORUN',$oldAutorun,'Process')
 if($finished){Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue}else{Write-Warning "Test incomplete; temporary diagnostics preserved at $temp"}
 Write-Host '[test] Original PowerShell prompt should return.'
}
