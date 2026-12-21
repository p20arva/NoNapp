#Requires -Version 5.1
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '../../installer/NoNapp.RecoveryProduction.ps1')

# Entirely disposable installation, metadata, mutex, startup and process callbacks.
# The live installed NoNapp Agent and real HKCU Run are never accessed.
foreach($mode in @('Silent','Throw','StartedThenThrow','Contended')){
 $root=Join-Path $env:TEMP ('NoNapp-RollbackLease-'+[guid]::NewGuid().ToString('N'))
 $install=Join-Path $root 'install'
 $recovery=Join-Path $root 'recovery'
 $agent=Join-Path $install 'NoNapp.Agent.exe'
 $cli=Join-Path $install 'NoNapp.Cli.exe'
 $mutexName='Local\NoNapp.RollbackLease.'+[guid]::NewGuid().ToString('N')
 $blocker=$null
 try {
  [void][IO.Directory]::CreateDirectory($install)
  [IO.File]::WriteAllText($agent,'CHECKPOINT_AGENT')
  [IO.File]::WriteAllText($cli,'CHECKPOINT_CLI')
  $script:running=$true
  $script:runPresent=$false
  $script:runValue=''
  $script:runWrites=0
  $script:stopCalls=0
  $script:rollbackWriteProtected=$false
  $script:expectedMutexName=$mutexName
  $script:failureMode=$mode
  $script:contenderJob=$null
  $readRun={return @{Exists=$script:runPresent;Value=$script:runValue}}
  $isRunning={param($exe) return $script:running}
  $readProcesses={
   if($script:running){return [pscustomobject]@{Path=$agent}}
  }
  $status={param($exe) if($script:running){return 'Agent: RUNNING'};return 'Agent: STOPPED'}
  $checkpoint=New-NoNappRecoveryCheckpoint -InstallDir $install -RecoveryRoot $recovery -ReadRunEntry $readRun -IsRunning $isRunning
  $id=(Split-Path $checkpoint -Leaf).Substring(11)
  # The installed version is STOPPED, but the chosen checkpoint expects RUNNING.
  $script:running=$false
  [IO.File]::WriteAllText($agent,'CURRENT_AGENT')
  [IO.File]::WriteAllText($cli,'CURRENT_CLI')
  $write={
   param([bool]$present,[string]$value)
   $script:runWrites++
   if($script:runWrites -eq 2){
    # The independent-process mutex behavior is covered by
    # Test-RecoveryAgentLease.ps1. Avoid launching a nested PowerShell
    # job from this deeply nested transaction callback.
    if(-not $script:NoNappRecoveryActiveAgentLeases -or
       -not $script:NoNappRecoveryActiveAgentLeases.ContainsKey($script:expectedMutexName)){
      throw 'Rollback modified startup without an active recovery lease.'
    }
    $script:rollbackWriteProtected=$true
   }
   $script:runPresent=$present;$script:runValue=$value
  }
  $start={
   param($exe)
   if($script:failureMode -eq 'Throw'){throw 'Injected restore start exception'}
   if($script:failureMode -eq 'StartedThenThrow'){
    $script:running=$true
    throw 'Injected failure after Agent started'
   }
   if($script:failureMode -eq 'Contended'){
    # A separate process was started before entering the recovery engine.
    # Trigger it here, after guardedStart releases the singleton mutex.
    [IO.File]::WriteAllText((Join-Path $root 'signal-start'),'GO')
    $ready=$false
    for($n=0;$n -lt 100;$n++){
     if([IO.File]::Exists((Join-Path $root 'contender-ready'))){$ready=$true;break}
     if($script:contenderJob.State -ne 'Running'){break}
     Start-Sleep -Milliseconds 100
    }
    if(-not $ready){throw 'Injected contender could not acquire mutex.'}
   }
   # Silent and Contended deliberately return without starting the Agent.
  }
  $stop={param($exe) $script:stopCalls++; $script:running=$false}
  $args=@{
   CheckpointId=$id;RecoveryRoot=$recovery;InstallDir=$install
   HookStateRoot=(Join-Path $root 'hooks');ReadRunEntry=$readRun
   WriteRunEntry=$write;GetAgentProcesses=$readProcesses
   GetAgentStatus=$status;IsRunning=$isRunning;StopAgent=$stop;StartAgent=$start
   GetPotentialBusyProcesses={return @()};GetUnexpectedHookEvidence={return @()}
   AgentLeaseName=$mutexName;AllowAgentInterruption=$true;Confirmation=('RESTORE '+$id)
  }
  if($mode -eq 'Contended'){
   # Launch the contender OUTSIDE transaction callbacks to avoid excessive
   # PowerShell dynamic scope nesting in the Windows CI runtime.
   $script:contenderJob=Start-Job -ArgumentList $mutexName,$root -ScriptBlock {
    param($name,$base)
    $signal=Join-Path $base 'signal-start'
    $ready=Join-Path $base 'contender-ready'
    $go=$false
    for($n=0;$n -lt 300;$n++){
     if([IO.File]::Exists($signal)){$go=$true;break}
     Start-Sleep -Milliseconds 100
    }
    if(-not $go){throw 'Contender never received start signal.'}
    $h=[System.Threading.Mutex]::new($false,$name)
    $owned=$false
    try {
     $owned=$h.WaitOne(5000)
     if(-not $owned){throw 'Contender failed to acquire released singleton.'}
     [IO.File]::WriteAllText($ready,'READY')
     Start-Sleep -Seconds 20
    }finally {
     if($owned){$h.ReleaseMutex()}
     $h.Dispose()
    }
   }
  }
  $failed=$false;$errorText=''
  try {Invoke-NoNappProductionRecovery @args | Out-Null}
  catch {$failed=$true;$errorText=$_.Exception.Message}
  if(-not $failed){throw "$mode startup fault unexpectedly succeeded."}
  $expectedStopCalls=if($mode -eq 'StartedThenThrow'){1}else{0}
  if($script:running -or $script:stopCalls -ne $expectedStopCalls){
   throw "$mode left unexpected Agent state or stop call count."
  }
  if($mode -eq 'Contended'){
   if($errorText -notmatch 'ROLLBACK INCOMPLETE'){
    throw "Mutex contention did not report incomplete rollback: $errorText"
   }
   if([IO.File]::ReadAllText($agent) -ne 'CHECKPOINT_AGENT' -or
      [IO.File]::ReadAllText($cli) -ne 'CHECKPOINT_CLI'){
    throw 'Mutex contention allowed unprotected rollback file changes.'
   }
   if($script:runWrites -ne 1){throw 'Contended rollback unexpectedly wrote startup more than once.'}
   Write-Host '[PASS] Contested singleton rejects rollback, preserves staged binaries/backups.'
  }else{
   if($errorText -notmatch 'Rollback completed'){
    throw "$mode startup fault did not complete rollback: $errorText"
   }
   if([IO.File]::ReadAllText($agent) -ne 'CURRENT_AGENT' -or
      [IO.File]::ReadAllText($cli) -ne 'CURRENT_CLI'){
    throw "$mode startup fault did not restore current binaries."
   }
   if(-not $script:rollbackWriteProtected){
    throw "$mode startup fault did not prove mutex ownership during rollback."
   }
   Write-Host "[PASS] $mode failed startup reacquires singleton and safely rolls back."
  }
  if(@(Get-ChildItem -LiteralPath $recovery -Directory -Filter 'checkpoint-*').Count -ne 2){
   throw "$mode fault did not retain original and current-version safety checkpoints."
  }
 }finally {
  if($script:contenderJob){
   Stop-Job -Job $script:contenderJob -ErrorAction SilentlyContinue
   Remove-Job -Job $script:contenderJob -Force -ErrorAction SilentlyContinue
   $script:contenderJob=$null
  }
  if([IO.Directory]::Exists($root)){
   Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
  }
 }
}
Write-Host 'PASS: silent, thrown, partial, and contended startup fail closed with guarded rollback.'
