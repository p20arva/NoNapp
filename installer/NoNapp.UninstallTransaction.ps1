#Requires -Version 5.1
# Shared uninstall transaction. Injectable callbacks make the exact removal
# logic testable in disposable paths without touching HKCU or a real Agent.
. (Join-Path $PSScriptRoot 'NoNapp.UninstallReadiness.ps1')

function Invoke-NoNappUninstallTransaction {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$InstallDir,
        [Parameter(Mandatory)][string]$HookStateRoot,
        [Parameter(Mandatory)][scriptblock]$StopAgent,
        [Parameter(Mandatory)][scriptblock]$GetAgentProcesses,
        [Parameter(Mandatory)][scriptblock]$RemoveRunEntry
    )
    $ErrorActionPreference='Stop'
    $install=[IO.Path]::GetFullPath($InstallDir)
    $cli=Join-Path $install 'NoNapp.Cli.exe'
    $agent=Join-Path $install 'NoNapp.Agent.exe'

    # Check immediately before any Agent stop, file deletion, or Run edit.
    Assert-NoNappUninstallHookReadiness -HookStateRoot $HookStateRoot
    if ([IO.File]::Exists($cli)) {
        & $StopAgent $cli
    }
    if (@(& $GetAgentProcesses).Count -gt 0) {
        throw 'NoNapp.Agent still running; files and startup entry unchanged.'
    }
    # Only delete known executables; preserve unrelated user files.
    foreach ($file in @($cli,$agent)) {
        if ([IO.File]::Exists($file)) {Remove-Item -LiteralPath $file -Force}
    }
    if ([IO.Directory]::Exists($install)) {
        if (@(Get-ChildItem -LiteralPath $install -Force).Count -eq 0) {
            Remove-Item -LiteralPath $install -Force
        } else {
            Write-Warning 'Unknown files remain in installation directory and were preserved.'
        }
    }
    & $RemoveRunEntry
    Write-Host 'NoNapp installed executables and login startup removed; logs and shell-hook state preserved.'
}
