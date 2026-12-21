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
$expectedRunValue='"'+$agent+'"'
$script:running=$false;$script:runExists=$false;$script:runValue='';$script:stops=0;$script:edits=0
$read={return @{Exists=$script:runExists;Value=$script:runValue}}
$write={param($present,$value) $script:runExists=[bool]$present;$script:runValue=[string]$value;$script:edits++}
$isRunning={param($exe) return $script:running}
$stop={param($exe) $script:stops++;$script:running=$false}
$start={param($exe) $script:running=$true}
$processes={if($script:running){[pscustomobject]@{Path=$agent}}}
$uninstall=@{InstallDir=$install;HookStateRoot=$hooks;StopAgent=$stop;StartAgent=$start;GetAgentProcesses=$processes;ReadRunEntry=$read;WriteRunEntry=$write}
function Install-Test([string]$version, [string]$injectFault='None') {
 [IO.File]::WriteAllText($sourceAgent,('AGENT_'+$version))
 [IO.File]::WriteAllText($sourceCli,('CLI_'+$version))
 $params=@{
  InstallDir=$install;NewAgent=$sourceAgent;NewCli=$sourceCli;
  BackupDir=(Join-Path $root ('backup-'+$version));
  ReadRunEntry=$read;WriteRunEntry=$write;
  IsRunning=$isRunning;StopAgent=$stop;StartAgent=$start;
  ConfigureRun=$true;RunEntryPresent=$true;NewRunValue=$expectedRunValue;InjectFault=$injectFault
 }
 Invoke-NoNappInstallTransaction @params | Out-Host
 if(-not $script:running -or -not $script:runExists -or $script:runValue -cne $expectedRunValue){
  throw 'Isolated installation did not restore running/startup.'
 }
}
function Assert-Binaries([string]$version) {
 if([IO.File]::ReadAllText($agent) -cne ('AGENT_'+$version) -or
    [IO.File]::ReadAllText($cli) -cne ('CLI_'+$version)){
  throw 'Isolated binaries were unexpectedly modified.'
 }
}
function Assert-UninstallRollback([hashtable]$options, [string]$scenario, [bool]$wasRunning = $true) {
 $failed=$false
 try { Invoke-NoNappUninstallTransaction @options }
 catch {
  if($_.Exception.Message -notmatch 'Rollback completed'){throw}
  $failed=$true
 }
 if(-not $failed){throw "$scenario unexpectedly succeeded."}
 Assert-Binaries 'ONE'
 if($script:running -ne $wasRunning -or -not $script:runExists -or $script:runValue -cne $expectedRunValue -or
    [IO.File]::ReadAllText($personal) -cne 'PRESERVE PERSONAL DATA' -or
    (Get-ChildItem -LiteralPath $install -Directory -Force -Filter '.uninstall-*')){
  throw "$scenario did not restore the expected Agent, startup, files and staging state."
 }
 Write-Host "[PASS] $scenario restored the original binaries, startup, running state and unrelated file."
}
function Assert-UninstallRefusal([hashtable]$options, [string]$reason) {
 $beforeStops=$script:stops
 $beforeEdits=$script:edits
 $blocked=$false
 try { Invoke-NoNappUninstallTransaction @options }
 catch {
  if($_.Exception.Message -notmatch $reason){throw}
  $blocked=$true
 }
 if(-not $blocked -or $beforeStops -ne $script:stops -or $beforeEdits -ne $script:edits){
  throw "Uninstall did not refuse before mutation: $reason"
 }
 Write-Host "[PASS] Uninstall refused before mutation: $reason"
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

 [IO.File]::WriteAllText($personal,'PRESERVE PERSONAL DATA')
 $fault=$uninstall.Clone()
 $fault.StopAgent={param($exe)throw 'SIMULATED_STOP_FAILURE'}
 Assert-UninstallRollback $fault 'Stop failure before Agent exits'
 $fault.StopAgent={param($exe) $script:running=$false;throw 'SIMULATED_STOP_FAILURE_AFTER_EXIT'}
 Assert-UninstallRollback $fault 'Stop failure after Agent exits'
 $fault.StopAgent={param($exe) $script:stops++}
 Assert-UninstallRollback $fault 'Stop returns without exiting'

 $lock=[IO.File]::Open($agent,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
 try { Assert-UninstallRollback $uninstall 'Agent file locked after CLI was staged' }
 finally { $lock.Dispose() }

 $fault=$uninstall.Clone()
 $fault.WriteRunEntry={param($present,$value) throw 'SIMULATED_RUN_FAILURE'}
 Assert-UninstallRollback $fault 'Startup removal denied before changing the value'
 $fault.WriteRunEntry={
  param($present,$value)
  $script:runExists=$present;$script:runValue=$value
  if(-not $present){throw 'SIMULATED_RUN_FAILURE_AFTER_REMOVAL'}
 }
 Assert-UninstallRollback $fault 'Startup removal fails after deleting the value'
 $fault.WriteRunEntry={param($present,$value) return}
 $script:running=$false
 Assert-UninstallRollback $fault 'Startup removal silently does nothing' $false
 $script:running=$true

 $fault=$uninstall.Clone()
 $fault.GetAgentProcesses={ [pscustomobject]@{Path=$sourceAgent} }
 Assert-UninstallRefusal $fault 'Cannot verify that the running Agent'
 $fault.GetAgentProcesses={ 1..2 | ForEach-Object { [pscustomobject]@{Path=$agent} } }
 Assert-UninstallRefusal $fault 'Multiple NoNapp Agent processes'
 $script:runValue='"'+$sourceAgent+'"'
 Assert-UninstallRefusal $uninstall 'startup entry targets a different executable'
 if($script:runValue -cne ('"'+$sourceAgent+'"')){throw 'Foreign login startup changed.'}
 $script:runValue=$expectedRunValue
 foreach($binary in @($agent,$cli)){
  $bytes=[IO.File]::ReadAllBytes($binary)
  [IO.File]::Delete($binary)
  Assert-UninstallRefusal $uninstall 'executable is missing'
  if([IO.File]::Exists($binary)){throw 'Missing binary changed during refusal.'}
  [IO.File]::WriteAllBytes($binary,$bytes)
 }
 Assert-Binaries 'ONE'

 Invoke-NoNappUninstallTransaction @uninstall
 if([IO.File]::Exists($agent) -or [IO.File]::Exists($cli) -or
    -not [IO.File]::Exists($personal) -or $script:running -or $script:runExists){
  throw 'Uninstall did not clean known files/startup or preserve other files.'
 }
 Write-Host '[PASS] Uninstall preserves unrelated file.'

 foreach($fault in @('AfterRunEntry','AfterStart')){
  $failed=$false
  try { Install-Test $fault $fault }
  catch { if($_.Exception.Message -notmatch 'Rollback completed'){throw};$failed=$true }
  if(-not $failed -or [IO.File]::Exists($agent) -or [IO.File]::Exists($cli) -or $script:running -or
     $script:runExists -or [IO.File]::ReadAllText($personal) -cne 'PRESERVE PERSONAL DATA'){
   throw "Failed clean reinstall ($fault) did not restore the uninstalled state."
  }
  Write-Host "[PASS] Clean reinstall fault $fault restored the uninstalled state."
 }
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
