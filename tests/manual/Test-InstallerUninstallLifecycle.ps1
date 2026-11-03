#Requires -Version 5.1
# Isolated lifecycle: sentinel files and simulated Agent/Run callbacks only.
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '../../installer/NoNapp.InstallTransaction.ps1')
. (Join-Path $PSScriptRoot '../../installer/NoNapp.UninstallTransaction.ps1')
$root=Join-Path $env:TEMP ('NoNapp-Lifecycle-'+[guid]::NewGuid().ToString('N'))
$install=Join-Path $root 'install'
$stage=Join-Path $root 'stage'
$hooks=Join-Path $root 'hooks'
$agent=Join-Path $install 'NoNapp.Agent.exe'
$cli=Join-Path $install 'NoNapp.Cli.exe'
$sourceAgent=Join-Path $stage 'NoNapp.Agent.exe'
$sourceCli=Join-Path $stage 'NoNapp.Cli.exe'
$personal=Join-Path $install 'personal.txt'
$runValue='"'+$agent+'"'
$script:running=$false;$script:runExists=$false;$script:runValue='';$script:stops=0;$script:edits=0
$read={return @{Exists=$script:runExists;Value=$script:runValue}}
$write={param($present,$value) $script:runExists=[bool]$present;$script:runValue=[string]$value;$script:edits++}
$isRunning={param($exe) return $script:running}
$stop={param($exe) $script:stops++;$script:running=$false}
$start={param($exe) $script:running=$true}
$processes={if($script:running){[pscustomobject]@{Path=$agent}}}
$removeRun={$script:runExists=$false;$script:runValue='';$script:edits++}
$uninstall=@{InstallDir=$install;HookStateRoot=$hooks;StopAgent=$stop;GetAgentProcesses=$processes;RemoveRunEntry=$removeRun}
function Install-Test([string]$version) {
 [IO.File]::WriteAllText($sourceAgent,('AGENT_'+$version))
 [IO.File]::WriteAllText($sourceCli,('CLI_'+$version))
 $params=@{
  InstallDir=$install;NewAgent=$sourceAgent;NewCli=$sourceCli;
  BackupDir=(Join-Path $root ('backup-'+$version));
  ReadRunEntry=$read;WriteRunEntry=$write;
  IsRunning=$isRunning;StopAgent=$stop;StartAgent=$start;
  ConfigureRun=$true;RunEntryPresent=$true;NewRunValue=$runValue
 }
 Invoke-NoNappInstallTransaction @params | Out-Host
 if(-not $script:running -or -not $script:runExists -or $script:runValue -cne $runValue){
  throw 'Isolated installation did not restore running/startup.'
 }
}
function Assert-Binaries([string]$version) {
 if([IO.File]::ReadAllText($agent) -cne ('AGENT_'+$version) -or
    [IO.File]::ReadAllText($cli) -cne ('CLI_'+$version)){
  throw 'Isolated binaries were unexpectedly modified.'
 }
}
try {
 [void][IO.Directory]::CreateDirectory($stage)
 Install-Test 'ONE'
 Assert-Binaries 'ONE'
 Write-Host '[PASS] Isolated initial install.'
 [void][IO.Directory]::CreateDirectory($hooks)
 $journal=Join-Path $hooks 'profile-test.json'
 [IO.File]::WriteAllText($journal,'{}')
 $beforeStops=$script:stops;$beforeEdits=$script:edits
 $blocked=$false
 try{Invoke-NoNappUninstallTransaction @uninstall}catch{
  if($_.Exception.Message -notmatch 'Active managed shell hooks found'){throw};$blocked=$true
 }
 if(-not $blocked -or $script:stops -ne $beforeStops -or $script:edits -ne $beforeEdits){
  throw 'Active-hook uninstall was not stopped before mutation.'
 }
 Assert-Binaries 'ONE'
 [IO.File]::Delete($journal)
 Write-Host '[PASS] Active hooks reject uninstall before mutation.'

 $fault=$uninstall.Clone()
 $fault.StopAgent={param($exe)throw 'SIMULATED_STOP_FAILURE'}
 $blocked=$false
 try{Invoke-NoNappUninstallTransaction @fault}catch{
  if($_.Exception.Message -notmatch 'SIMULATED_STOP_FAILURE'){throw};$blocked=$true
 }
 if(-not $blocked){throw 'Stop failure was ignored.'}
 Assert-Binaries 'ONE'
 if(-not $script:running -or -not $script:runExists){throw 'Failed stop changed state.'}
 Write-Host '[PASS] Stop failure preserves binaries and startup.'

 $stuck=$uninstall.Clone()
 $stuck.GetAgentProcesses={return [pscustomobject]@{Path='STILL_RUNNING'}}
 $blocked=$false
 try{Invoke-NoNappUninstallTransaction @stuck}catch{
  if($_.Exception.Message -notmatch 'NoNapp.Agent still running'){throw};$blocked=$true
 }
 if(-not $blocked){throw 'Still-running Agent was ignored.'}
 Assert-Binaries 'ONE'
 if(-not $script:runExists){throw 'Still-running Agent refusal changed startup.'}
 $script:running=$true
 Write-Host '[PASS] Remaining Agent blocks removal.'

 [IO.File]::WriteAllText($personal,'PRESERVE PERSONAL DATA')
 Invoke-NoNappUninstallTransaction @uninstall
 if([IO.File]::Exists($agent) -or [IO.File]::Exists($cli) -or
    -not [IO.File]::Exists($personal) -or $script:running -or $script:runExists){
  throw 'Uninstall did not clean known files/startup or preserve other files.'
 }
 Write-Host '[PASS] Uninstall preserves unrelated file.'

 Install-Test 'TWO'
 Assert-Binaries 'TWO'
 if(-not [IO.File]::Exists($personal)){throw 'Reinstall removed personal data.'}
 Write-Host '[PASS] Reinstall restores different version and startup.'

 [IO.File]::Delete($personal)
 Invoke-NoNappUninstallTransaction @uninstall
 if([IO.Directory]::Exists($install) -or $script:running -or $script:runExists){
  throw 'Final uninstall left an empty directory or Agent/Run state.'
 }
 Invoke-NoNappUninstallTransaction @uninstall
 Write-Host 'PASS: isolated install/uninstall/reinstall lifecycle and repeated uninstall.'
}finally{
 Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}
