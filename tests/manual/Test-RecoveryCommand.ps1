#Requires -Version 5.1
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '../../installer/NoNapp.RecoveryCommand.ps1')
$root=Join-Path $env:TEMP ('NoNapp-RecoveryCommand-'+[guid]::NewGuid().ToString('N'))
$install=Join-Path $root 'install'
$recovery=Join-Path $root 'recovery'
try {
 [void][IO.Directory]::CreateDirectory($install)
 [IO.File]::WriteAllText((Join-Path $install 'NoNapp.Agent.exe'),'version-one-agent')
 [IO.File]::WriteAllText((Join-Path $install 'NoNapp.Cli.exe'),'version-one-cli')
 $run={return @{Exists=$true;Value=('"'+(Join-Path $install 'NoNapp.Agent.exe')+'"')}}
 $status={return $false}
 $dir=New-NoNappRecoveryCheckpoint -InstallDir $install -RecoveryRoot $recovery -ReadRunEntry $run -IsRunning $status
 $id=(Split-Path $dir -Leaf).Substring('checkpoint-'.Length)
 $list=@(Get-NoNappRecoveryCatalog -RecoveryRoot $recovery -InstallDir $install)
 if($list.Count -ne 1 -or $list[0].Status -ne 'VALID'){throw 'Catalog did not recognize checkpoint.'}
 $plan=Invoke-NoNappRecoveryPlan -RecoveryRoot $recovery -InstallDir $install -CheckpointId $id
 if($plan.WillModifySystem -ne $false){throw 'Preview unexpectedly indicates mutation.'}
 $rejected=$false
 try{Invoke-NoNappRecoveryPlan -RecoveryRoot $recovery -InstallDir $install -CheckpointId '../other'|Out-Null}catch{$rejected=$true}
 if(-not $rejected){throw 'Path traversal was accepted.'}
 $rejected=$false
 $read={return @{Exists=$true;Value=('"'+(Join-Path $install 'NoNapp.Agent.exe')+'"')}}
 $write={param($present,$value)throw 'Mutation must not happen.'}
 $processes={return @()}
 $isRunning={param($exe)return $false}
 $stop={throw 'Mutation must not happen.'}
 $start={throw 'Mutation must not happen.'}
 $agentStatus={param($exe)return 'Agent: STOPPED'}
 $rejected=$false
 try{
  Invoke-NoNappAuthorizedRecovery -RecoveryRoot $recovery -InstallDir $install -HookStateRoot (Join-Path $root 'hooks') -CheckpointId $id -ExplicitlyAuthorized $false -ReadRunEntry $read -WriteRunEntry $write -GetAgentProcesses $processes -IsRunning $isRunning -StopAgent $stop -StartAgent $start -GetAgentStatus $agentStatus|Out-Null
 }catch{$rejected=$true}
 if(-not $rejected){throw 'Unauthorized restore accepted.'}
 [IO.File]::AppendAllText((Join-Path $dir 'NoNapp.Agent.exe'),'TAMPER')
 if((@(Get-NoNappRecoveryCatalog -RecoveryRoot $recovery -InstallDir $install))[0].Status -ne 'INVALID'){throw 'Tamper not flagged in catalog.'}
 if([IO.File]::ReadAllText((Join-Path $install 'NoNapp.Agent.exe')) -ne 'version-one-agent'){throw 'Installed file changed.'}
 Write-Host 'PASS: recovery catalog, preview, checkpoint tamper, traversal and unauthorized restore rejection'
}finally{Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue}
