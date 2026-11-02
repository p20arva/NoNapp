#Requires -Version 5.1
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '../../installer/NoNapp.RecoveryIntegration.ps1')
$root=Join-Path $env:TEMP ('NoNapp-IntegratedRecovery-'+[guid]::NewGuid().ToString('N'))
$install=Join-Path $root 'install'
$recovery=Join-Path $root 'recovery'
[void][IO.Directory]::CreateDirectory($install)
$agent=Join-Path $install 'NoNapp.Agent.exe'
$cli=Join-Path $install 'NoNapp.Cli.exe'
try {
 [IO.File]::WriteAllText($agent,'OLD_AGENT')
 [IO.File]::WriteAllText($cli,'OLD_CLI')
 $script:running=$false
 $script:runPresent=$false
 $script:runValue=''
 $read={return @{Exists=$script:runPresent;Value=$script:runValue}}
 $write={param($present,$value) $script:runPresent=[bool]$present;$script:runValue=[string]$value}
 $isRunning={param($exe) return $script:running}
 $stop={param($exe) $script:running=$false}
 $start={param($exe) $script:running=$true}
 $processes={return @()}
 $status={param($exe) return 'Agent: STOPPED'}
 $checkpoint=New-NoNappRecoveryCheckpoint -InstallDir $install -RecoveryRoot $recovery -ReadRunEntry $read -IsRunning $isRunning
 $id=(Split-Path $checkpoint -Leaf).Substring(11)
 [IO.File]::WriteAllText($agent,'NEW_AGENT')
 [IO.File]::WriteAllText($cli,'NEW_CLI')
 $args=@{
   CheckpointId=$id;RecoveryRoot=$recovery;InstallDir=$install;HookStateRoot=(Join-Path $root 'hooks');
   ReadRunEntry=$read;WriteRunEntry=$write;GetAgentProcesses=$processes;IsRunning=$isRunning;
   StopAgent=$stop;StartAgent=$start;GetAgentStatus=$status
 }
 $refused=$false
 try {Invoke-NoNappRecoveryWithConsent @args -Confirmation ('RESTORE '+$id)|Out-Null}catch{$refused=$true}
 if(-not $refused){throw 'Missing interruption permission was accepted.'}
 if([IO.File]::ReadAllText($agent) -ne 'NEW_AGENT'){throw 'Refused action changed installed binary.'}
 $refused=$false
 try {Invoke-NoNappRecoveryWithConsent @args -AllowAgentInterruption -Confirmation 'wrong'|Out-Null}catch{$refused=$true}
 if(-not $refused){throw 'Wrong confirmation was accepted.'}
 if(@(Get-ChildItem -LiteralPath $recovery -Directory -Filter 'checkpoint-*').Count -ne 1){throw 'Refused actions created extra checkpoint.'}
 $result=Invoke-NoNappRecoveryWithConsent @args -AllowAgentInterruption -Confirmation ('RESTORE '+$id)
 if([IO.File]::ReadAllText($agent) -ne 'OLD_AGENT' -or [IO.File]::ReadAllText($cli) -ne 'OLD_CLI'){throw 'Recovery did not restore executables.'}
 if($script:running -or $script:runPresent){throw 'Recovery did not preserve STOPPED/no AutoStart.'}
 if(-not $result.PreviousVersionSafetyCheckpoint -or -not [IO.Directory]::Exists($result.PreviousVersionSafetyCheckpoint)){throw 'Current-version safety checkpoint missing.'}
 $backup=Test-NoNappRecoveryCheckpoint -Checkpoint $result.PreviousVersionSafetyCheckpoint -InstallDir $install
 if($backup.AgentRunning -or $backup.RunExists){throw 'Safety checkpoint state differs from original.'}
 Write-Host 'PASS: integrated recovery refuses unauthorized requests and restores files/state with safety checkpoint'
} finally {Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue}
