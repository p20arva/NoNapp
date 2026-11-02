#Requires -Version 5.1
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '../../installer/NoNapp.RecoveryCheckpoint.ps1')
foreach($initialRunning in @($false,$true)){
 $root=Join-Path $env:TEMP ('NoNapp-RecoveryTest-'+[guid]::NewGuid().ToString('N'))
 $install=Join-Path $root 'install';$recovery=Join-Path $root 'recovery'
 [void][IO.Directory]::CreateDirectory($install)
 $agent=Join-Path $install 'NoNapp.Agent.exe';$cli=Join-Path $install 'NoNapp.Cli.exe'
 try{
  [IO.File]::WriteAllText($agent,'OLD_AGENT')
  [IO.File]::WriteAllText($cli,'OLD_CLI')
  $script:mockRunning=$initialRunning
  $script:mockPresent=$initialRunning
  $script:mockRun='"C:\original\Agent.exe"'
  $read={return @{Exists=$script:mockPresent;Value=$script:mockRun}}
  $write={param($present,$value) $script:mockPresent=$present;$script:mockRun=$value}
  $isRunning={param($exe) return $script:mockRunning}
  $stop={param($exe) $script:mockRunning=$false}
  $start={param($exe) $script:mockRunning=$true}
  $checkpoint=New-NoNappRecoveryCheckpoint -InstallDir $install -RecoveryRoot $recovery -ReadRunEntry $read -IsRunning $isRunning
  $metadata=Test-NoNappRecoveryCheckpoint -Checkpoint $checkpoint -InstallDir $install
  if($metadata.AgentRunning -ne $initialRunning){throw 'Checkpoint incorrectly recorded running state.'}
  [IO.File]::WriteAllText($agent,'NEW_AGENT');[IO.File]::WriteAllText($cli,'NEW_CLI')
  $script:mockRunning=$true;$script:mockPresent=$true;$script:mockRun='"C:\new\Agent.exe"'
  # A rejected restore must preserve the CURRENT pre-restore Run entry.
  $script:failRestoreStart=$true
  $failingStart={param($exe) if($script:failRestoreStart){throw 'Injected recovery start failure'}; $script:mockRunning=$true}
  if($initialRunning){
   $rejectedRestore=$false
   try{Restore-NoNappRecoveryCheckpoint -Checkpoint $checkpoint -InstallDir $install -RecoveryRoot $recovery -IsRunning $isRunning -StopAgent $stop -StartAgent $failingStart -ReadRunEntry $read -WriteRunEntry $write | Out-Null}catch{$rejectedRestore=$true}
   if(-not $rejectedRestore){throw 'Injected recovery restore failure was not detected.'}
   if($script:mockRun -ne '"C:\new\Agent.exe"' -or -not $script:mockPresent){throw 'Failed restore damaged pre-restore Run entry.'}
   # Reconstruct the upgraded state for the subsequent successful restore.
   [IO.File]::WriteAllText($agent,'NEW_AGENT');[IO.File]::WriteAllText($cli,'NEW_CLI')
   $script:mockRunning=$true
  }
  Restore-NoNappRecoveryCheckpoint -Checkpoint $checkpoint -InstallDir $install -RecoveryRoot $recovery -IsRunning $isRunning -StopAgent $stop -StartAgent $start -ReadRunEntry $read -WriteRunEntry $write
  if([IO.File]::ReadAllText($agent) -ne 'OLD_AGENT' -or [IO.File]::ReadAllText($cli) -ne 'OLD_CLI'){throw 'Recovery did not restore original binaries.'}
  if($script:mockRunning -ne $initialRunning -or $script:mockPresent -ne $initialRunning -or $script:mockRun -ne '"C:\original\Agent.exe"'){throw 'Recovery did not restore Agent/AutoStart state.'}
  if(-not [IO.Directory]::Exists($checkpoint)){throw 'Completed recovery checkpoint was deleted.'}
  [IO.File]::AppendAllText((Join-Path $checkpoint 'NoNapp.Agent.exe'),'TAMPER')
  $rejected=$false
  try{Test-NoNappRecoveryCheckpoint -Checkpoint $checkpoint -InstallDir $install | Out-Null}catch{$rejected=$true}
  if(-not $rejected){throw 'Tampered checkpoint was accepted.'}
  Write-Host "PASS: durable recovery restores Agent/CLI, startup and running=$initialRunning; tamper blocked"
 } finally {Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue}
}
Write-Host 'PASS: recovery checkpoint create, restore and tamper protection on isolated test roots'
