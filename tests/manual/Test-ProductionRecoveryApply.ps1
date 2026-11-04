#Requires -Version 5.1
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '../../installer/NoNapp.RecoveryProduction.ps1')
$root=Join-Path $env:TEMP ('NoNapp-ProductionRecovery-'+[guid]::NewGuid().ToString('N'))
$install=Join-Path $root 'install'
$recovery=Join-Path $root 'recovery'
$hooks=Join-Path $root 'hooks'
$agent=Join-Path $install 'NoNapp.Agent.exe'
$cli=Join-Path $install 'NoNapp.Cli.exe'
try {
 [void][IO.Directory]::CreateDirectory($install)
 [IO.File]::WriteAllText($agent,'OLD_AGENT')
 [IO.File]::WriteAllText($cli,'OLD_CLI')
 $script:running=$false
 $script:runPresent=$false
 $script:runValue=''
 $script:agentProcs=@()
 $script:status='Agent: STOPPED'
 $script:busy=@()
 $script:hookEvidence=@()
 $script:mutations=0
 $script:guardCalls=0
 $script:failSecondCheck=$false
 $script:expectMutexDuringWrite=$false
 $script:mutexCheckedDuringWrite=$false
 $script:mutexName='Local\NoNapp.RecoveryIsolated.'+[guid]::NewGuid().ToString('N')
 function Test-ExternalMutexAvailable([string]$name){
  $job=Start-Job -ArgumentList $name -ScriptBlock {
   param($name)
   $h=[System.Threading.Mutex]::new($false,[string]$name)
   $owned=$false
   try {
    try {$owned=$h.WaitOne(0)}
    catch [System.Threading.AbandonedMutexException] {$owned=$true}
    return $owned
   }finally {
    if($owned){$h.ReleaseMutex()}
    $h.Dispose()
   }
  }
  try {
   if(-not (Wait-Job -Job $job -Timeout 20)){throw 'External recovery race probe timed out.'}
   if($job.State -ne 'Completed'){throw "External recovery race probe failed: $($job.State)"}
   return [bool](Receive-Job -Job $job -ErrorAction Stop)
  }finally {
   Stop-Job -Job $job -ErrorAction SilentlyContinue
   Remove-Job -Job $job -Force -ErrorAction SilentlyContinue
  }
 }
 $read={return @{Exists=$script:runPresent;Value=$script:runValue}}
 $write={
  param($present,$value)
  if($script:expectMutexDuringWrite){
   if(Test-ExternalMutexAvailable $script:mutexName){
    throw 'Concurrent Agent-like process acquired singleton mutex during restore mutation.'
   }
   $script:mutexCheckedDuringWrite=$true
  }
  $script:mutations++;$script:runPresent=[bool]$present;$script:runValue=[string]$value
 }
 $isRunning={param($exe)return $script:running}
 $stop={param($exe)$script:mutations++;$script:running=$false}
 $start={param($exe)$script:mutations++;$script:running=$true}
 $processes={return $script:agentProcs}
 $statusProbe={param($exe)return $script:status}
 $busyProbe={return $script:busy}
 $hookProbe={return $script:hookEvidence}
 $checkpoint=New-NoNappRecoveryCheckpoint -InstallDir $install -RecoveryRoot $recovery -ReadRunEntry $read -IsRunning $isRunning
 $id=(Split-Path $checkpoint -Leaf).Substring(11)
 [IO.File]::WriteAllText($agent,'NEW_AGENT')
 [IO.File]::WriteAllText($cli,'NEW_CLI')
 $parameters=@{
   CheckpointId=$id;RecoveryRoot=$recovery;InstallDir=$install;HookStateRoot=$hooks
   ReadRunEntry=$read;WriteRunEntry=$write;GetAgentProcesses=$processes
   GetAgentStatus=$statusProbe;IsRunning=$isRunning;StopAgent=$stop;StartAgent=$start
   GetPotentialBusyProcesses=$busyProbe;GetUnexpectedHookEvidence=$hookProbe
   AgentLeaseName=$script:mutexName
 }
 function Assert-Refused([string]$label,[string]$expected) {
   $prior=@(Get-ChildItem -LiteralPath $recovery -Directory -Filter 'checkpoint-*').Count
   $script:mutations=0
   $rejected=$false;$msg=''
   try {Invoke-NoNappProductionRecovery @parameters -AllowAgentInterruption -Confirmation ('RESTORE '+$id)|Out-Null}
   catch {$rejected=$true;$msg=$_.Exception.Message}
   if(-not $rejected -or $msg -notmatch $expected){throw "$label was not refused as expected: $msg"}
   if($script:mutations -ne 0 -or [IO.File]::ReadAllText($agent) -ne 'NEW_AGENT' -or
      [IO.File]::ReadAllText($cli) -ne 'NEW_CLI' -or
      @(Get-ChildItem -LiteralPath $recovery -Directory -Filter 'checkpoint-*').Count -ne $prior){
      throw "$label performed a forbidden mutation before approval."
   }
   Write-Host "[PASS] $label refused before mutation."
 }
 $prior=@(Get-ChildItem -LiteralPath $recovery -Directory -Filter 'checkpoint-*').Count
 $denied=$false
 try {Invoke-NoNappProductionRecovery @parameters -Confirmation ('RESTORE '+$id)|Out-Null}catch{$denied=$true}
 if(-not $denied -or @(Get-ChildItem -LiteralPath $recovery -Directory -Filter 'checkpoint-*').Count -ne $prior){
   throw 'Missing interruption flag was not refused before checkpoint.'
 }
 Write-Host '[PASS] Apply missing interruption consent refused.'
 $script:status='Agent: RUNNING'
 $script:agentProcs=@([pscustomobject]@{Path=$agent})
 Assert-Refused 'running installed Agent' 'stop the installed Agent'
 $script:status='Agent: STOPPED';$script:agentProcs=@()
 $script:busy=@('python.exe PID=1234')
 Assert-Refused 'potential protected interpreter process' 'command interpreter'
 $script:busy=@()
 $script:hookEvidence=@('profile marker without journal')
 Assert-Refused 'stale hook marker' 'active/stale shell hooks'
 $script:hookEvidence=@()
 [void][IO.Directory]::CreateDirectory($hooks)
 [IO.File]::WriteAllText((Join-Path $hooks 'profile-test.json'),'{}')
 Assert-Refused 'managed PowerShell journal' 'PowerShell profile journal'
 [IO.File]::Delete((Join-Path $hooks 'profile-test.json'))
 [IO.File]::WriteAllText((Join-Path $checkpoint 'NoNapp.Agent.exe'),'TAMPER')
 Assert-Refused 'tampered checkpoint' 'hash mismatch'
 [IO.File]::WriteAllText((Join-Path $checkpoint 'NoNapp.Agent.exe'),'OLD_AGENT')
 # Recheck happens AFTER safety checkpoint. Injection must block the
 # dangerous restore and preserve both original installed version and safety.
 $script:probeCount=0
 $statusProbe={param($exe)
   $script:probeCount++
   if($script:probeCount -ge 4){return 'UNKNOWN'}
   return 'Agent: STOPPED'
 }
 $parameters.GetAgentStatus=$statusProbe
 $blocked=$false
 try {Invoke-NoNappProductionRecovery @parameters -AllowAgentInterruption -Confirmation ('RESTORE '+$id)|Out-Null}
 catch {if($_.Exception.Message -notmatch 'Production recovery BLOCKED'){throw};$blocked=$true}
 if(-not $blocked -or [IO.File]::ReadAllText($agent) -ne 'NEW_AGENT' -or
    [IO.File]::ReadAllText($cli) -ne 'NEW_CLI'){
    throw 'Final gate failure did not preserve current installed files.'
 }
 if(@(Get-ChildItem -LiteralPath $recovery -Directory -Filter 'checkpoint-*').Count -ne 2){
    throw 'Final gate failure did not preserve current-version safety checkpoint.'
 }
 Write-Host '[PASS] Second admission failure retains current binaries and safety checkpoint.'
 $script:probeCount=0
 $parameters.GetAgentStatus={param($exe) return 'Agent: STOPPED'}
 $script:expectMutexDuringWrite=$true
 $result=Invoke-NoNappProductionRecovery @parameters -AllowAgentInterruption -Confirmation ('RESTORE '+$id)
 $script:expectMutexDuringWrite=$false
 if(-not $script:mutexCheckedDuringWrite){
  throw 'Expected external process race probe was not exercised during restored startup mutation.'
 }
 if(-not (Test-ExternalMutexAvailable $script:mutexName)){
  throw 'Recovery singleton mutex was not released after a successful restore.'
 }
 Write-Host '[PASS] Concurrent Agent-like start blocked during file replacement; mutex released after restore.'
 if([IO.File]::ReadAllText($agent) -ne 'OLD_AGENT' -or [IO.File]::ReadAllText($cli) -ne 'OLD_CLI'){
    throw 'Authorized stopped-Agent recovery failed.'
 }
 if(-not $result.PreviousVersionSafetyCheckpoint -or
    -not [IO.Directory]::Exists($result.PreviousVersionSafetyCheckpoint)){
    throw 'Successful recovery failed to retain safety checkpoint.'
 }
 Write-Host 'PASS: production admission, exact consent, no-mutation refusals, final recheck and successful isolated recovery.'
}finally {
 Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}
