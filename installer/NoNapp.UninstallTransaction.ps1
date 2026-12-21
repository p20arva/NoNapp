#Requires -Version 5.1
# Shared uninstall transaction. Injectable callbacks make the exact removal
# logic testable in disposable paths without touching HKCU or a real Agent.
. (Join-Path $PSScriptRoot 'NoNapp.UninstallReadiness.ps1')
. (Join-Path $PSScriptRoot 'NoNapp.UpgradeReadiness.ps1')

function Get-NoNappUninstallProcess([scriptblock]$ReadProcesses, [string]$ExpectedAgent) {
    $instances = @(& $ReadProcesses)
    if ($instances.Count -gt 1) { throw 'Multiple NoNapp Agent processes detected. Uninstall blocked.' }
    if ($instances.Count -eq 1) {
        $path = [string]$instances[0].Path
        if (-not $path -or [IO.Path]::GetFullPath($path) -ine $ExpectedAgent) {
            throw 'Cannot verify that the running Agent is the installed NoNapp executable.'
        }
        return $instances[0]
    }
}

function Invoke-NoNappUninstallTransaction {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$InstallDir,
        [Parameter(Mandatory)][string]$HookStateRoot,
        [string[]]$ProfilePaths = @(),
        [Parameter(Mandatory)][scriptblock]$StopAgent,
        [Parameter(Mandatory)][scriptblock]$StartAgent,
        [Parameter(Mandatory)][scriptblock]$GetAgentProcesses,
        [Parameter(Mandatory)][scriptblock]$ReadRunEntry,
        [Parameter(Mandatory)][scriptblock]$WriteRunEntry
    )
    $ErrorActionPreference='Stop'
    $install=[IO.Path]::GetFullPath($InstallDir)
    $cli=Join-Path $install 'NoNapp.Cli.exe'
    $agent=Join-Path $install 'NoNapp.Agent.exe'

    # Check immediately before any Agent stop, file deletion, or Run edit.
    Assert-NoNappUninstallHookReadiness -HookStateRoot $HookStateRoot -ProfilePaths $ProfilePaths
    $runBefore = & $ReadRunEntry
    if ($null -eq $runBefore -or $null -eq $runBefore.Exists) { throw 'Cannot read the NoNapp startup entry.' }
    $runningBefore = $null -ne (Get-NoNappUninstallProcess $GetAgentProcesses $agent)
    $agentExists = [IO.File]::Exists($agent)
    $cliExists = [IO.File]::Exists($cli)
    if (-not $agentExists -and -not $cliExists -and -not $runBefore.Exists -and -not $runningBefore) {
        Write-Host 'NoNapp executable files and startup entry are already absent.'
        return
    }
    if (-not $agentExists -or -not $cliExists) { throw 'Installed Agent or CLI executable is missing. Uninstall blocked.' }
    if ($runBefore.Exists -and -not (Test-NoNappInstalledRunValue -Value ([string]$runBefore.Value) -AgentPath $agent)) {
        throw 'NoNapp startup entry targets a different executable or includes arguments. Uninstall blocked.'
    }
    foreach ($path in @($install, $cli, $agent)) {
        if ([IO.File]::GetAttributes($path) -band [IO.FileAttributes]::ReparsePoint) {
            throw 'Managed installation path is a reparse point. Uninstall blocked.'
        }
    }
    if (Get-ChildItem -LiteralPath $install -Directory -Force -Filter '.uninstall-*') {
        throw 'An earlier uninstall left staging files. Inspect them before retrying.'
    }

    # Rename both executables on the same volume before removing the Run entry.
    # Until then both files can be moved back without overwriting existing files.
    $stage = Join-Path $install ('.uninstall-' + [guid]::NewGuid().ToString('N'))
    $runWriteAttempted = $false
    try {
        if ($runningBefore) { & $StopAgent $cli }
        if (Get-NoNappUninstallProcess $GetAgentProcesses $agent) { throw 'NoNapp.Agent still running. Uninstall blocked.' }
        Assert-NoNappUninstallHookReadiness -HookStateRoot $HookStateRoot -ProfilePaths $ProfilePaths
        [void][IO.Directory]::CreateDirectory($stage)
        foreach ($file in @($cli, $agent)) {
            [IO.File]::Move($file, (Join-Path $stage ([IO.Path]::GetFileName($file))))
        }
        $runNow = & $ReadRunEntry
        if ($null -eq $runNow -or $runNow.Exists -ne $runBefore.Exists -or $runNow.Value -cne $runBefore.Value) {
            throw 'NoNapp startup entry changed during uninstall.'
        }
        if ($runBefore.Exists) {
            $runWriteAttempted = $true
            & $WriteRunEntry $false ''
            $after = & $ReadRunEntry
            if ($null -eq $after -or $null -eq $after.Exists -or $after.Exists) { throw 'NoNapp startup entry was not removed.' }
        }
    } catch {
        $failure = $_.Exception.Message
        $errors = New-Object 'System.Collections.Generic.List[string]'
        $filesRestored = $true
        foreach ($file in @($agent, $cli)) {
            try {
                $saved = Join-Path $stage ([IO.Path]::GetFileName($file))
                if ([IO.File]::Exists($saved)) { [IO.File]::Move($saved, $file) }
                if (-not [IO.File]::Exists($file)) { throw 'Original file could not be located.' }
            } catch {
                $filesRestored = $false
                $errors.Add("Restore $file`: $($_.Exception.Message)")
            }
        }
        if ($runWriteAttempted) {
            try {
                $runNow = & $ReadRunEntry
                if ($null -eq $runNow -or $null -eq $runNow.Exists) { throw 'Cannot read the current startup value.' }
                if (-not $runNow.Exists) { & $WriteRunEntry $true $runBefore.Value }
                $runNow = & $ReadRunEntry
                if (-not $runNow.Exists -or $runNow.Value -cne $runBefore.Value) { throw 'Could not restore the startup value without overwriting a different entry.' }
            } catch { $errors.Add("Restore login startup: $($_.Exception.Message)") }
        }
        if ($runningBefore -and $filesRestored) {
            try {
                if (-not (Get-NoNappUninstallProcess $GetAgentProcesses $agent)) { & $StartAgent $cli }
                if (-not (Get-NoNappUninstallProcess $GetAgentProcesses $agent)) { throw 'Agent did not restart.' }
            } catch { $errors.Add("Restore running Agent: $($_.Exception.Message)") }
        }
        if ($errors.Count) { throw "Uninstall failed: $failure. ROLLBACK INCOMPLETE: $($errors -join '; '). Staging: $stage" }
        if ([IO.Directory]::Exists($stage)) {
            try { [IO.Directory]::Delete($stage) }
            catch { Write-Warning "Rollback restored the installation. Could not clean up staging at $stage`: $($_.Exception.Message)" }
        }
        throw "Uninstall failed: $failure. Rollback completed."
    }

    try {
        foreach ($name in 'NoNapp.Cli.exe','NoNapp.Agent.exe') { [IO.File]::Delete((Join-Path $stage $name)) }
        [IO.Directory]::Delete($stage)
        if (-not (Get-ChildItem -LiteralPath $install -Force)) { [IO.Directory]::Delete($install) }
        else { Write-Warning 'Unknown files remain in installation directory and were preserved.' }
    } catch {
        Write-Warning "Uninstall committed. Could not clean up staging at $stage`: $($_.Exception.Message)"
    }
    Write-Host 'NoNapp installed executables and login startup removed; logs and shell-hook state preserved.'
}
