#Requires -Version 5.1
# Internal integration only. This file is not a production recovery entrypoint.
. (Join-Path $PSScriptRoot 'NoNapp.RecoveryConsent.ps1')
. (Join-Path $PSScriptRoot 'NoNapp.RecoveryCommand.ps1')
function Invoke-NoNappRecoveryWithConsent {
 [CmdletBinding()]
 param(
  [Parameter(Mandatory)][string]$CheckpointId,
  [switch]$AllowAgentInterruption,
  [Parameter(Mandatory)][string]$Confirmation,
  [Parameter(Mandatory)][string]$RecoveryRoot,
  [Parameter(Mandatory)][string]$InstallDir,
  [Parameter(Mandatory)][string]$HookStateRoot,
  [Parameter(Mandatory)][scriptblock]$ReadRunEntry,
  [Parameter(Mandatory)][scriptblock]$WriteRunEntry,
  [Parameter(Mandatory)][scriptblock]$GetAgentProcesses,
  [Parameter(Mandatory)][scriptblock]$IsRunning,
  [Parameter(Mandatory)][scriptblock]$StopAgent,
  [Parameter(Mandatory)][scriptblock]$StartAgent,
  [Parameter(Mandatory)][scriptblock]$GetAgentStatus,
  [scriptblock]$PreMutationGuard,
  [scriptblock]$BeforeRollbackFiles
 )
 $ErrorActionPreference='Stop'
 [void](Assert-NoNappRecoveryConsent -CheckpointId $CheckpointId -AllowAgentInterruption:$AllowAgentInterruption -Confirmation $Confirmation)
 Invoke-NoNappAuthorizedRecovery -CheckpointId $CheckpointId -ExplicitlyAuthorized $true -RecoveryRoot $RecoveryRoot -InstallDir $InstallDir -HookStateRoot $HookStateRoot -ReadRunEntry $ReadRunEntry -WriteRunEntry $WriteRunEntry -GetAgentProcesses $GetAgentProcesses -IsRunning $IsRunning -StopAgent $StopAgent -StartAgent $StartAgent -GetAgentStatus $GetAgentStatus -PreMutationGuard $PreMutationGuard -BeforeRollbackFiles $BeforeRollbackFiles
}
