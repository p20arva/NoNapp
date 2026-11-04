#Requires -Version 5.1
# Production admission gate. Public entrypoint always supplies fixed current-user
# paths and real Windows callbacks. Injectable callbacks are for isolated tests.
. (Join-Path $PSScriptRoot 'NoNapp.RecoveryIntegration.ps1')
. (Join-Path $PSScriptRoot 'NoNapp.RecoveryAgentLease.ps1')

function Assert-NoNappProductionRecoveryReadiness {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$CheckpointId,
        [Parameter(Mandatory)][string]$RecoveryRoot,
        [Parameter(Mandatory)][string]$InstallDir,
        [Parameter(Mandatory)][string]$HookStateRoot,
        [Parameter(Mandatory)][scriptblock]$ReadRunEntry,
        [Parameter(Mandatory)][scriptblock]$GetAgentProcesses,
        [Parameter(Mandatory)][scriptblock]$GetAgentStatus,
        [Parameter(Mandatory)][scriptblock]$GetPotentialBusyProcesses,
        [Parameter(Mandatory)][scriptblock]$GetUnexpectedHookEvidence
    )
    $ErrorActionPreference='Stop'
    # Validate selected checkpoint before making any changes.
    $plan=Invoke-NoNappRecoveryPlan -RecoveryRoot $RecoveryRoot -InstallDir $InstallDir -CheckpointId $CheckpointId
    if ($plan.WillModifySystem) {throw 'Recovery preview is not read-only; refusing Apply.'}
    $check=Test-NoNappUpgradeReadiness -InstallDir $InstallDir -HookStateRoot $HookStateRoot -ReadRunEntry $ReadRunEntry -GetAgentProcesses $GetAgentProcesses -GetAgentStatus $GetAgentStatus
    if (-not $check.Ready) {
        throw ('Production recovery BLOCKED: '+($check.Reasons -join '; '))
    }
    # Production Apply is stricter than the reusable internal engine: do not
    # interrupt a running installed Agent while its jobs might be protected.
    if ($check.Status -ne 'STOPPED') {
        throw 'Production recovery BLOCKED: stop the installed Agent after finishing protected work and disabling all managed hooks.'
    }
    if (@(& $GetAgentProcesses).Count -ne 0) {
        throw 'Production recovery BLOCKED: an Agent process is still present.'
    }
    # Fail closed for fragments left behind without a journal, and for
    # other supported command interpreters. Even idle OTHER shells must close.
    $hooks=@(& $GetUnexpectedHookEvidence)
    if ($hooks.Count -ne 0) {
        throw ('Production recovery BLOCKED: potential active/stale shell hooks: '+(($hooks | ForEach-Object { [string]$_ }) -join '; '))
    }
    $busy=@(& $GetPotentialBusyProcesses)
    if ($busy.Count -ne 0) {
        throw ('Production recovery BLOCKED: other supported command interpreter processes exist. Close or finish them first: '+(($busy | ForEach-Object { [string]$_ }) -join '; '))
    }
    return $plan
}

function Invoke-NoNappProductionRecovery {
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
        [Parameter(Mandatory)][scriptblock]$GetAgentStatus,
        [Parameter(Mandatory)][scriptblock]$IsRunning,
        [Parameter(Mandatory)][scriptblock]$StopAgent,
        [Parameter(Mandatory)][scriptblock]$StartAgent,
        [Parameter(Mandatory)][scriptblock]$GetPotentialBusyProcesses,
        [Parameter(Mandatory)][scriptblock]$GetUnexpectedHookEvidence,
        [string]$AgentLeaseName='Local\NoNapp.Agent.SingleInstance.v1'
    )
    $ErrorActionPreference='Stop'
    [void](Assert-NoNappRecoveryConsent -CheckpointId $CheckpointId -AllowAgentInterruption:$AllowAgentInterruption -Confirmation $Confirmation)
    $admission=@{
        CheckpointId=$CheckpointId;RecoveryRoot=$RecoveryRoot;InstallDir=$InstallDir;HookStateRoot=$HookStateRoot;
        ReadRunEntry=$ReadRunEntry;GetAgentProcesses=$GetAgentProcesses;GetAgentStatus=$GetAgentStatus;
        GetPotentialBusyProcesses=$GetPotentialBusyProcesses;GetUnexpectedHookEvidence=$GetUnexpectedHookEvidence
    }
    # The original Agent singleton mutex protects the copy interval even
    # against a newly arriving compatible Agent, including older builds.
    # Acquire only after read-only admission; recheck while holding it.
    [void](Assert-NoNappProductionRecoveryReadiness @admission)
    $state=[pscustomobject]@{Lease=$null}
    try {
        $state.Lease=Enter-NoNappRecoveryAgentLease -MutexName $AgentLeaseName
        [void](Assert-NoNappProductionRecoveryReadiness @admission)
        $recheck={ [void](Assert-NoNappProductionRecoveryReadiness @admission) }
        # The real Agent must acquire its singleton mutex to start. Release
        # immediately before the intentional start, never during file copy.
        $guardedStart={
            param([string]$exe)
            if($state.Lease -and $state.Lease.Owned){
                Exit-NoNappRecoveryAgentLease -Lease $state.Lease
            }
            try {
                & $StartAgent $exe
            } catch {
                $original=$_
                if(-not [bool](& $IsRunning $exe)){
                    # Failure happened before an Agent acquired the mutex.
                    # Reacquire it for transactional rollback to old binaries.
                    $state.Lease=Enter-NoNappRecoveryAgentLease -MutexName $AgentLeaseName
                }
                throw $original
            }
        }
        $guardedStop={
            param([string]$exe)
            & $StopAgent $exe
            if([bool](& $IsRunning $exe)){
                throw 'Recovery Agent did not stop; refusing to reacquire singleton mutex.'
            }
            # During rollback, stop and own the mutex BEFORE restoring files.
            $state.Lease=Enter-NoNappRecoveryAgentLease -MutexName $AgentLeaseName
        }
        $apply=@{
            CheckpointId=$CheckpointId;AllowAgentInterruption=$AllowAgentInterruption;Confirmation=$Confirmation;
            RecoveryRoot=$RecoveryRoot;InstallDir=$InstallDir;HookStateRoot=$HookStateRoot;
            ReadRunEntry=$ReadRunEntry;WriteRunEntry=$WriteRunEntry;GetAgentProcesses=$GetAgentProcesses;
            GetAgentStatus=$GetAgentStatus;IsRunning=$IsRunning;StopAgent=$guardedStop;
            StartAgent=$guardedStart;PreMutationGuard=$recheck
        }
        Invoke-NoNappRecoveryWithConsent @apply
    } finally {
        if($state.Lease -and $state.Lease.Owned){
            Exit-NoNappRecoveryAgentLease -Lease $state.Lease
        }
    }
}
