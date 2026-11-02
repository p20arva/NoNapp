#Requires -Version 5.1
[CmdletBinding()]
param(
 [ValidateSet('List','Preview')][string]$Action='List',
 [string]$CheckpointId
)
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'NoNapp.RecoveryCommand.ps1')
$install=Join-Path $env:LOCALAPPDATA 'Programs/NoNapp'
$root=Join-Path $env:LOCALAPPDATA 'NoNapp/Recovery'
Write-Host '[recovery] READ-ONLY. No Agent, installed file or registry changes.'
if($Action -eq 'List'){
 $items=@(Get-NoNappRecoveryCatalog -RecoveryRoot $root -InstallDir $install)
 if($items.Count -eq 0){Write-Host '[recovery] No completed checkpoints found.'}
 else{$items|Format-Table CheckpointId,Status,PriorAgentRunning,PriorAutoStart,Problem -AutoSize|Out-Host}
 return
}
if(-not $CheckpointId){throw 'Preview requires -CheckpointId <32 lowercase hexadecimal characters>.'}
$plan=Invoke-NoNappRecoveryPlan -RecoveryRoot $root -InstallDir $install -CheckpointId $CheckpointId
$plan|Format-List|Out-Host
Write-Host '[recovery] Preview only. Restore application is not enabled through this command.'
