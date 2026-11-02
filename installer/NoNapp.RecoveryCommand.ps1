#Requires -Version 5.1
# Recovery command core. The default operations are read-only. A separate,
# explicit consent gate is required for a real restore.
. (Join-Path $PSScriptRoot 'NoNapp.RecoveryCheckpoint.ps1')
. (Join-Path $PSScriptRoot 'NoNapp.UpgradeReadiness.ps1')

function Resolve-NoNappRecoverySelection {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RecoveryRoot,
          [Parameter(Mandatory)][string]$CheckpointId,
          [Parameter(Mandatory)][string]$InstallDir)
    if ($CheckpointId -cnotmatch '^[a-f0-9]{32}$') {
        throw 'CheckpointId must be exactly 32 lowercase hexadecimal characters; external paths are not accepted.'
    }
    $root=[IO.Path]::GetFullPath($RecoveryRoot)
    $dir=Join-Path $root ('checkpoint-'+$CheckpointId)
    if (-not [IO.Directory]::Exists($dir)) {throw "Checkpoint not found: checkpoint-$CheckpointId"}
    $entries=@($root,$dir,(Join-Path $dir 'NoNapp.Agent.exe'),
                      (Join-Path $dir 'NoNapp.Cli.exe'),(Join-Path $dir 'checkpoint.json'))
    foreach($entry in $entries) {
        if (-not (Test-Path -LiteralPath $entry)) {throw "Checkpoint file missing: $entry"}
        $attributes=[IO.File]::GetAttributes($entry)
        if (($attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw "Reparse points are not permitted in recovery checkpoint paths: $entry"
        }
    }
    $meta=Test-NoNappRecoveryCheckpoint -Checkpoint $dir -InstallDir $InstallDir
    # Recovery must not introduce an alternate startup executable.
    if ([bool]$meta.RunExists) {
        $entry=[string]$meta.RunValue
        if ($entry.Length -ge 2 -and $entry[0] -eq '"' -and $entry[$entry.Length-1] -eq '"') {
            $entry=$entry.Substring(1,$entry.Length-2)
        }
        if ($entry.Contains('"')) {throw 'Checkpoint startup command contains embedded quotes.'}
        $actual=Resolve-NoNappCanonicalPath $entry
        $expected=Resolve-NoNappCanonicalPath (Join-Path $InstallDir 'NoNapp.Agent.exe')
        if (-not [string]::Equals($actual,$expected,[StringComparison]::OrdinalIgnoreCase)) {
            throw 'Checkpoint startup entry does not point to the installed NoNapp Agent.'
        }
    }
    return [pscustomobject]@{Id=$CheckpointId;Directory=$dir;Metadata=$meta}
}

function Get-NoNappRecoveryCatalog {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RecoveryRoot,[Parameter(Mandatory)][string]$InstallDir)
    $root=[IO.Path]::GetFullPath($RecoveryRoot)
    if (-not [IO.Directory]::Exists($root)) {return}
    foreach($item in @(Get-ChildItem -LiteralPath $root -Directory -Filter 'checkpoint-*' | Sort-Object Name)) {
        $id=$item.Name.Substring('checkpoint-'.Length)
        try {
            $selection=Resolve-NoNappRecoverySelection -RecoveryRoot $root -CheckpointId $id -InstallDir $InstallDir
            [pscustomobject]@{
                CheckpointId=$id;Status='VALID';PriorAgentRunning=[bool]$selection.Metadata.AgentRunning;
                PriorAutoStart=[bool]$selection.Metadata.RunExists;AgentSHA256=$selection.Metadata.AgentHash;
                CliSHA256=$selection.Metadata.CliHash;Problem=''
            }
        } catch {
            [pscustomobject]@{
                CheckpointId=$id;Status='INVALID';PriorAgentRunning=$null;
                PriorAutoStart=$null;AgentSHA256='';CliSHA256='';
                Problem=$_.Exception.Message
            }
        }
    }
}

function Invoke-NoNappRecoveryPlan {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RecoveryRoot,
          [Parameter(Mandatory)][string]$InstallDir,
          [Parameter(Mandatory)][string]$CheckpointId)
    $selected=Resolve-NoNappRecoverySelection -RecoveryRoot $RecoveryRoot -InstallDir $InstallDir -CheckpointId $CheckpointId
    $installedAgent=Join-Path $InstallDir 'NoNapp.Agent.exe'
    $installedCli=Join-Path $InstallDir 'NoNapp.Cli.exe'
    if (-not [IO.File]::Exists($installedAgent) -or -not [IO.File]::Exists($installedCli)) {
        throw 'Installed Agent/CLI must be present to preview recovery.'
    }
    return [pscustomobject]@{
        CheckpointId=$selected.Id
        ExistingAgentSHA256=(Get-FileHash -LiteralPath $installedAgent -Algorithm SHA256).Hash
        ExistingCliSHA256=(Get-FileHash -LiteralPath $installedCli -Algorithm SHA256).Hash
        RestoreAgentSHA256=$selected.Metadata.AgentHash
        RestoreCliSHA256=$selected.Metadata.CliHash
        RestoreRunning=[bool]$selected.Metadata.AgentRunning
        RestoreAutoStart=[bool]$selected.Metadata.RunExists
        WillModifySystem=$false
    }
}

function Assert-NoNappRecoveryConfirmation {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$CheckpointId,
          [switch]$AllowAgentInterruption,
          [string]$Confirmation)
    if ($CheckpointId -cnotmatch '^[a-f0-9]{32}
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RecoveryRoot,
          [Parameter(Mandatory)][string]$InstallDir,
          [Parameter(Mandatory)][string]$HookStateRoot,
          [Parameter(Mandatory)][string]$CheckpointId,
          [Parameter(Mandatory)][bool]$ExplicitlyAuthorized,
          [Parameter(Mandatory)][scriptblock]$ReadRunEntry,
          [Parameter(Mandatory)][scriptblock]$WriteRunEntry,
          [Parameter(Mandatory)][scriptblock]$GetAgentProcesses,
          [Parameter(Mandatory)][scriptblock]$IsRunning,
          [Parameter(Mandatory)][scriptblock]$StopAgent,
          [Parameter(Mandatory)][scriptblock]$StartAgent,
          [Parameter(Mandatory)][scriptblock]$GetAgentStatus)
    if (-not $ExplicitlyAuthorized) {throw 'Restore requires explicit interruption authorization.'}
    $selected=Resolve-NoNappRecoverySelection -RecoveryRoot $RecoveryRoot -InstallDir $InstallDir -CheckpointId $CheckpointId
    $check=Test-NoNappUpgradeReadiness -InstallDir $InstallDir -HookStateRoot $HookStateRoot -ReadRunEntry $ReadRunEntry -GetAgentProcesses $GetAgentProcesses -GetAgentStatus $GetAgentStatus
    if (-not $check.Ready) {throw ('Restore BLOCKED by readiness preflight: '+($check.Reasons -join '; '))}
    # Preserve the version being replaced, including current Run state.
    $safety=New-NoNappRecoveryCheckpoint -InstallDir $InstallDir -RecoveryRoot $RecoveryRoot -ReadRunEntry $ReadRunEntry -IsRunning $IsRunning
    Write-Host "[recovery] Current installation checkpoint retained: $safety"
    try {
        # Verify the selected source a second time immediately before mutation.
        $selected=Resolve-NoNappRecoverySelection -RecoveryRoot $RecoveryRoot -InstallDir $InstallDir -CheckpointId $CheckpointId
        Restore-NoNappRecoveryCheckpoint -Checkpoint $selected.Directory -InstallDir $InstallDir -RecoveryRoot $RecoveryRoot -IsRunning $IsRunning -StopAgent $StopAgent -StartAgent $StartAgent -ReadRunEntry $ReadRunEntry -WriteRunEntry $WriteRunEntry
        $after=Test-NoNappRecoveryCheckpoint -Checkpoint $selected.Directory -InstallDir $InstallDir
        $shaAgent=(Get-FileHash -LiteralPath (Join-Path $InstallDir 'NoNapp.Agent.exe') -Algorithm SHA256).Hash
        $shaCli=(Get-FileHash -LiteralPath (Join-Path $InstallDir 'NoNapp.Cli.exe') -Algorithm SHA256).Hash
        if ($shaAgent -ne $after.AgentHash -or $shaCli -ne $after.CliHash) {
            throw 'Restored executables do not match selected checkpoint hashes.'
        }
        $run=& $ReadRunEntry
        if ([bool]$run.Exists -ne [bool]$after.RunExists -or
            ([bool]$run.Exists -and [string]$run.Value -ne [string]$after.RunValue)) {
            throw 'Restored login startup differs from selected checkpoint.'
        }
        $running=[bool](& $IsRunning (Join-Path $InstallDir 'NoNapp.Cli.exe'))
        if ($running -ne [bool]$after.AgentRunning) {throw 'Restored Agent running state differs from selected checkpoint.'}
        $processes=@(& $GetAgentProcesses)
        if ($running -and $processes.Count -ne 1 -or -not $running -and $processes.Count -ne 0){
            throw 'Restored Agent process count differs from checkpoint state.'
        }
        if ($running) {
            $actual=[string]$processes[0].Path
            if (-not $actual) {throw 'Cannot verify restored Agent process path.'}
            if (-not [string]::Equals((Resolve-NoNappCanonicalPath $actual),
                  (Resolve-NoNappCanonicalPath (Join-Path $InstallDir 'NoNapp.Agent.exe')),
                  [StringComparison]::OrdinalIgnoreCase)) {
                throw 'Unexpected restored Agent executable path.'
            }
        }
        Write-Host '[PASS] Recovery applied and verified; safety checkpoint retained.'
        return [pscustomobject]@{RestoredCheckpoint=$CheckpointId;PreviousVersionSafetyCheckpoint=$safety}
    } catch {
        throw "Recovery was not verified: $($_.Exception.Message). Current-version safety checkpoint remains: $safety. Inspect Agent status before further action."
    }
}
) {
        throw 'Recovery confirmation requires a valid 32-character checkpoint ID.'
    }
    if (-not $AllowAgentInterruption) {
        throw 'Recovery apply requires -AllowAgentInterruption.'
    }
    if ($Confirmation -cne ('RESTORE ' + $CheckpointId)) {
        throw 'Recovery apply requires the exact confirmation: RESTORE <checkpoint-id>.'
    }
    return $true
}

function Invoke-NoNappAuthorizedRecovery {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RecoveryRoot,
          [Parameter(Mandatory)][string]$InstallDir,
          [Parameter(Mandatory)][string]$HookStateRoot,
          [Parameter(Mandatory)][string]$CheckpointId,
          [Parameter(Mandatory)][bool]$ExplicitlyAuthorized,
          [Parameter(Mandatory)][scriptblock]$ReadRunEntry,
          [Parameter(Mandatory)][scriptblock]$WriteRunEntry,
          [Parameter(Mandatory)][scriptblock]$GetAgentProcesses,
          [Parameter(Mandatory)][scriptblock]$IsRunning,
          [Parameter(Mandatory)][scriptblock]$StopAgent,
          [Parameter(Mandatory)][scriptblock]$StartAgent,
          [Parameter(Mandatory)][scriptblock]$GetAgentStatus)
    if (-not $ExplicitlyAuthorized) {throw 'Restore requires explicit interruption authorization.'}
    $selected=Resolve-NoNappRecoverySelection -RecoveryRoot $RecoveryRoot -InstallDir $InstallDir -CheckpointId $CheckpointId
    $check=Test-NoNappUpgradeReadiness -InstallDir $InstallDir -HookStateRoot $HookStateRoot -ReadRunEntry $ReadRunEntry -GetAgentProcesses $GetAgentProcesses -GetAgentStatus $GetAgentStatus
    if (-not $check.Ready) {throw ('Restore BLOCKED by readiness preflight: '+($check.Reasons -join '; '))}
    # Preserve the version being replaced, including current Run state.
    $safety=New-NoNappRecoveryCheckpoint -InstallDir $InstallDir -RecoveryRoot $RecoveryRoot -ReadRunEntry $ReadRunEntry -IsRunning $IsRunning
    Write-Host "[recovery] Current installation checkpoint retained: $safety"
    try {
        # Verify the selected source a second time immediately before mutation.
        $selected=Resolve-NoNappRecoverySelection -RecoveryRoot $RecoveryRoot -InstallDir $InstallDir -CheckpointId $CheckpointId
        Restore-NoNappRecoveryCheckpoint -Checkpoint $selected.Directory -InstallDir $InstallDir -RecoveryRoot $RecoveryRoot -IsRunning $IsRunning -StopAgent $StopAgent -StartAgent $StartAgent -ReadRunEntry $ReadRunEntry -WriteRunEntry $WriteRunEntry
        $after=Test-NoNappRecoveryCheckpoint -Checkpoint $selected.Directory -InstallDir $InstallDir
        $shaAgent=(Get-FileHash -LiteralPath (Join-Path $InstallDir 'NoNapp.Agent.exe') -Algorithm SHA256).Hash
        $shaCli=(Get-FileHash -LiteralPath (Join-Path $InstallDir 'NoNapp.Cli.exe') -Algorithm SHA256).Hash
        if ($shaAgent -ne $after.AgentHash -or $shaCli -ne $after.CliHash) {
            throw 'Restored executables do not match selected checkpoint hashes.'
        }
        $run=& $ReadRunEntry
        if ([bool]$run.Exists -ne [bool]$after.RunExists -or
            ([bool]$run.Exists -and [string]$run.Value -ne [string]$after.RunValue)) {
            throw 'Restored login startup differs from selected checkpoint.'
        }
        $running=[bool](& $IsRunning (Join-Path $InstallDir 'NoNapp.Cli.exe'))
        if ($running -ne [bool]$after.AgentRunning) {throw 'Restored Agent running state differs from selected checkpoint.'}
        $processes=@(& $GetAgentProcesses)
        if ($running -and $processes.Count -ne 1 -or -not $running -and $processes.Count -ne 0){
            throw 'Restored Agent process count differs from checkpoint state.'
        }
        if ($running) {
            $actual=[string]$processes[0].Path
            if (-not $actual) {throw 'Cannot verify restored Agent process path.'}
            if (-not [string]::Equals((Resolve-NoNappCanonicalPath $actual),
                  (Resolve-NoNappCanonicalPath (Join-Path $InstallDir 'NoNapp.Agent.exe')),
                  [StringComparison]::OrdinalIgnoreCase)) {
                throw 'Unexpected restored Agent executable path.'
            }
        }
        Write-Host '[PASS] Recovery applied and verified; safety checkpoint retained.'
        return [pscustomobject]@{RestoredCheckpoint=$CheckpointId;PreviousVersionSafetyCheckpoint=$safety}
    } catch {
        throw "Recovery was not verified: $($_.Exception.Message). Current-version safety checkpoint remains: $safety. Inspect Agent status before further action."
    }
}
