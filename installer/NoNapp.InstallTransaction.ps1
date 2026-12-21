#Requires -Version 5.1
# Shared deployment transaction. Callbacks allow isolated fault injection without
# touching the actual Windows installation, registry, or agent.
function Invoke-NoNappInstallTransaction {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$InstallDir,
        [Parameter(Mandatory)][string]$NewAgent,
        [Parameter(Mandatory)][string]$NewCli,
        [Parameter(Mandatory)][string]$BackupDir,
        [Parameter(Mandatory)][scriptblock]$IsRunning,
        [Parameter(Mandatory)][scriptblock]$StopAgent,
        [Parameter(Mandatory)][scriptblock]$StartAgent,
        [Parameter(Mandatory)][scriptblock]$ReadRunEntry,
        [Parameter(Mandatory)][scriptblock]$WriteRunEntry,
        [bool]$ConfigureRun = $true,
        [bool]$RunEntryPresent = $true,
        [bool]$StartAfterInstall = $true,
        [string]$NewRunValue,
        # Optional fail-closed pre-rollback gate. Used by Production Recovery
        # to prove singleton mutex ownership before copying previous binaries.
        [scriptblock]$BeforeRollbackFiles,
        [ValidateSet('None','BeforeStop','AfterAgentCopy','AfterCliCopy','AfterRunEntry','AfterStart')]
        [string]$InjectFault='None'
    )
    $ErrorActionPreference='Stop'
    $targetAgent=Join-Path $InstallDir 'NoNapp.Agent.exe'
    $targetCli=Join-Path $InstallDir 'NoNapp.Cli.exe'
    if (-not [IO.File]::Exists($NewAgent) -or -not [IO.File]::Exists($NewCli)) {
        throw 'Both staged Agent and CLI executables are required.'
    }
    if ([IO.Path]::GetFullPath($NewAgent) -eq [IO.Path]::GetFullPath($targetAgent) -or
        [IO.Path]::GetFullPath($NewCli) -eq [IO.Path]::GetFullPath($targetCli)) {
        throw 'Staged executables must be separate from the installation.'
    }
    $oldAgent=[IO.File]::Exists($targetAgent)
    $oldCli=[IO.File]::Exists($targetCli)
    $oldDir=[IO.Directory]::Exists($InstallDir)
    $runBefore=& $ReadRunEntry
    if ($null -eq $runBefore -or $null -eq $runBefore.Exists) {throw 'Could not capture previous login startup state.'}
    $runningBefore=[bool](& $IsRunning $targetCli)
    if ($runningBefore -and -not $oldCli) {
        throw 'Agent is running but no installed CLI is present; refusing replacement.'
    }
    [void][IO.Directory]::CreateDirectory($BackupDir)
    if ($oldAgent) {[IO.File]::Copy($targetAgent,(Join-Path $BackupDir 'NoNapp.Agent.exe'),$false)}
    if ($oldCli) {[IO.File]::Copy($targetCli,(Join-Path $BackupDir 'NoNapp.Cli.exe'),$false)}
    $mutated=$false
    $runChanged=$false
    $stopAttempted=$false
    try {
        if ($InjectFault -eq 'BeforeStop') {throw 'Injected failure: BeforeStop'}
        if ($runningBefore) {
            $stopAttempted=$true
            & $StopAgent $targetCli
            if ([bool](& $IsRunning $targetCli)) {throw 'Agent did not stop; deployment aborted.'}
        } elseif ([bool](& $IsRunning $targetCli)) {
            throw 'Unexpected running agent; refusing replacement.'
        }
        $mutated=$true
        [void][IO.Directory]::CreateDirectory($InstallDir)
        [IO.File]::Copy($NewAgent,$targetAgent,$true)
        if ($InjectFault -eq 'AfterAgentCopy') {throw 'Injected failure: AfterAgentCopy'}
        [IO.File]::Copy($NewCli,$targetCli,$true)
        if ($InjectFault -eq 'AfterCliCopy') {throw 'Injected failure: AfterCliCopy'}
        if ($ConfigureRun) {
            $runChanged=$true
            & $WriteRunEntry $RunEntryPresent $NewRunValue
        }
        if ($InjectFault -eq 'AfterRunEntry') {throw 'Injected failure: AfterRunEntry'}
        if ($StartAfterInstall) {
            & $StartAgent $targetCli
            if (-not [bool](& $IsRunning $targetCli)) {throw 'New Agent did not report RUNNING.'}
        } elseif ([bool](& $IsRunning $targetCli)) {
            throw 'New Agent unexpectedly started despite requested STOPPED state.'
        }
        if ($InjectFault -eq 'AfterStart') {throw 'Injected failure: AfterStart'}
        Write-Output ('PASS: deployment transaction installed Agent/CLI and verified ' + $(if ($StartAfterInstall) {'RUNNING'} else {'STOPPED'}) + '.')
    }
    catch {
        $originalError=$_.Exception.Message
        $rollbackErrors=New-Object 'System.Collections.Generic.List[string]'
        $safeToRestore=$true
        try {
            if ([bool](& $IsRunning $targetCli)) {& $StopAgent $targetCli}
            if ([bool](& $IsRunning $targetCli)) {
                $safeToRestore=$false
                [void]$rollbackErrors.Add('Agent still running; binaries were not overwritten during rollback.')
            }
        } catch {
            $safeToRestore=$false
            [void]$rollbackErrors.Add("Agent stop/check: $($_.Exception.Message)")
        }
        if ($safeToRestore -and $mutated -and $BeforeRollbackFiles) {
            try { & $BeforeRollbackFiles }
            catch {
                $safeToRestore=$false
                [void]$rollbackErrors.Add("Rollback file guard: $($_.Exception.Message). Binaries preserved for manual recovery.")
            }
        }
        if ($safeToRestore -and $mutated) {
            foreach ($entry in @(
                @{Name='NoNapp.Agent.exe';Exists=$oldAgent},
                @{Name='NoNapp.Cli.exe';Exists=$oldCli}
            )) {
                try {
                    $destination=Join-Path $InstallDir $entry.Name
                    if ($entry.Exists) {
                        $saved=Join-Path $BackupDir $entry.Name
                        if (-not [IO.File]::Exists($saved)) {throw 'Missing backup file.'}
                        [IO.File]::Copy($saved,$destination,$true)
                    } elseif ([IO.File]::Exists($destination)) {
                        [IO.File]::Delete($destination)
                    }
                } catch {[void]$rollbackErrors.Add("Restore $($entry.Name): $($_.Exception.Message)")}
            }
        }
        if ($runChanged -and -not $safeToRestore) {
            [void]$rollbackErrors.Add('Startup rollback skipped: exclusive recovery file guard unavailable; original startup state retained in backups.')
        }
        if ($runChanged -and $safeToRestore) {
            try {& $WriteRunEntry ([bool]$runBefore.Exists) ([string]$runBefore.Value)}
            catch {[void]$rollbackErrors.Add("Restore login startup: $($_.Exception.Message)")}
        }
        if ($runningBefore -and $safeToRestore) {
            try {
                if (-not [bool](& $IsRunning $targetCli)) {& $StartAgent $targetCli}
                if (-not [bool](& $IsRunning $targetCli)) {throw 'Previous agent not running.'}
            } catch {[void]$rollbackErrors.Add("Restart previous Agent: $($_.Exception.Message)")}
        }
        if ($safeToRestore -and -not $oldDir -and [IO.Directory]::Exists($InstallDir)) {
            try {
                if (@(Get-ChildItem -LiteralPath $InstallDir -Force).Count -eq 0) {
                    [IO.Directory]::Delete($InstallDir)
                }
            } catch {[void]$rollbackErrors.Add("Remove empty installation folder: $($_.Exception.Message)")}
        }
        if ($rollbackErrors.Count -gt 0) {
            throw "Deployment failure: $originalError. ROLLBACK INCOMPLETE: $($rollbackErrors -join '; '). Backups: $BackupDir"
        }
        throw "Deployment failure: $originalError. Rollback completed; previous files/startup/running state restored."
    }
}
