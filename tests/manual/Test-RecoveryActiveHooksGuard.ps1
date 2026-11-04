#Requires -Version 5.1
# Tests the actual Recovery preflight with a temporary installation only.
# NO live installed Agent, HKCU Run value, profiles or Clink settings are touched.
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '../../installer/NoNapp.RecoveryIntegration.ps1')
$root=Join-Path $env:TEMP ('NoNapp-ActiveHookRecovery-'+[guid]::NewGuid().ToString('N'))
$install=Join-Path $root 'isolated-install'
$recovery=Join-Path $root 'isolated-recovery'
$hooks=Join-Path $root 'isolated-hooks'
$agent=Join-Path $install 'NoNapp.Agent.exe'
$cli=Join-Path $install 'NoNapp.Cli.exe'
$profileJournal=Join-Path $hooks 'profile-test.json'
$clinkJournal=Join-Path $hooks 'Clink/clink-managed.json'
try {
 [void][IO.Directory]::CreateDirectory($install)
 [IO.File]::WriteAllText($agent,'OLD_AGENT')
 [IO.File]::WriteAllText($cli,'OLD_CLI')
 $readRun={return @{Exists=$false;Value=''}}
 $isRunning={param($exe) return $false}
 $checkpoint=New-NoNappRecoveryCheckpoint -InstallDir $install -RecoveryRoot $recovery -ReadRunEntry $readRun -IsRunning $isRunning
 $id=(Split-Path $checkpoint -Leaf).Substring('checkpoint-'.Length)
 [IO.File]::WriteAllText($agent,'NEW_AGENT')
 [IO.File]::WriteAllText($cli,'NEW_CLI')
 $beforeAgentHash=(Get-FileHash -LiteralPath $agent -Algorithm SHA256).Hash
 $beforeCliHash=(Get-FileHash -LiteralPath $cli -Algorithm SHA256).Hash
 $beforeCheckpointCount=@(Get-ChildItem -LiteralPath $recovery -Directory -Filter 'checkpoint-*').Count
 $plan=Invoke-NoNappRecoveryPlan -RecoveryRoot $recovery -InstallDir $install -CheckpointId $id
 if($plan.WillModifySystem -ne $false){throw 'Read-only recovery plan indicates mutation.'}
 $mutations=0
 $writeRun={param($present,$value) $script:mutations++;throw 'Unexpected startup mutation.'}
 $stop={param($exe) $script:mutations++;throw 'Unexpected Agent stop.'}
 $start={param($exe) $script:mutations++;throw 'Unexpected Agent start.'}
 $processes={return @()}
 $status={param($exe) return 'Agent: STOPPED'}
 $args=@{
  CheckpointId=$id;RecoveryRoot=$recovery;InstallDir=$install;HookStateRoot=$hooks;
  ReadRunEntry=$readRun;WriteRunEntry=$writeRun;GetAgentProcesses=$processes;
  IsRunning=$isRunning;StopAgent=$stop;StartAgent=$start;GetAgentStatus=$status;
  AllowAgentInterruption=$true;Confirmation=('RESTORE '+$id)
 }
 foreach($kind in @('PowerShell','Clink','Both')){
  [void][IO.Directory]::CreateDirectory($hooks)
  if($kind -in @('PowerShell','Both')){[IO.File]::WriteAllText($profileJournal,'{}')}
  if($kind -in @('Clink','Both')){
   [void][IO.Directory]::CreateDirectory((Split-Path $clinkJournal -Parent))
   [IO.File]::WriteAllText($clinkJournal,'{}')
  }
  $blocked=$false;$message=''
  try {Invoke-NoNappRecoveryWithConsent @args | Out-Null}
  catch {$message=$_.Exception.Message;$blocked=$true}
  if(-not $blocked -or $message -notmatch 'Restore BLOCKED by readiness preflight'){
   throw "$kind active hook recovery not blocked by readiness. Error: $message"
  }
  if($kind -in @('PowerShell','Both') -and $message -notmatch 'PowerShell profile journal'){
   throw 'PowerShell journal was not recognized by readiness.'
  }
  if($kind -in @('Clink','Both') -and $message -notmatch 'Clink journal'){
   throw 'Clink journal was not recognized by readiness.'
  }
  if((Get-FileHash -LiteralPath $agent -Algorithm SHA256).Hash -ne $beforeAgentHash -or
     (Get-FileHash -LiteralPath $cli -Algorithm SHA256).Hash -ne $beforeCliHash){
   throw "$kind blocked recovery changed isolated executables."
  }
  if(@(Get-ChildItem -LiteralPath $recovery -Directory -Filter 'checkpoint-*').Count -ne $beforeCheckpointCount){
   throw "$kind blocked recovery created an unwanted safety checkpoint."
  }
  if($mutations -ne 0){throw "$kind blocked recovery attempted a system mutation."}
  if(-not [IO.File]::Exists($profileJournal) -and $kind -in @('PowerShell','Both')){
   throw 'Recovery unexpectedly removed a PowerShell journal.'
  }
  Write-Host "[PASS] $kind active hook(s) reject fully consented recovery before mutation."
  Remove-Item -LiteralPath $profileJournal -Force -ErrorAction SilentlyContinue
  Remove-Item -LiteralPath $clinkJournal -Force -ErrorAction SilentlyContinue
 }
 Write-Host 'PASS: isolated recovery is fail-closed for PowerShell, Clink and combined hooks, preserving all state.'
}finally {
 Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}
