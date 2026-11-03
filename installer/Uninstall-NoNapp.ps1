#Requires -Version 5.1
[CmdletBinding()]
param([switch]$KeepLogs)
$ErrorActionPreference='Stop'
$installDir=Join-Path $env:LOCALAPPDATA 'Programs\NoNapp'
$cli=Join-Path $installDir 'NoNapp.Cli.exe'
$agent=Join-Path $installDir 'NoNapp.Agent.exe'
$runKey='HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$hookRoot=Join-Path $env:LOCALAPPDATA 'NoNapp\ShellHooks'
# Refuse uninstall before stopping any Agent if managed shell hooks still exist.
# This decision is tested against isolated roots in Test-UninstallActiveHooksGuard.ps1.
. (Join-Path $PSScriptRoot 'NoNapp.UninstallReadiness.ps1')
Assert-NoNappUninstallHookReadiness -HookStateRoot $hookRoot

# Production entrypoint retains fixed current-user paths and no test-only inputs.
# The separate transaction accepts temporary paths only when called explicitly
# from isolated tests; this user-facing script never accepts InstallDir overrides.
. (Join-Path $PSScriptRoot 'NoNapp.UninstallTransaction.ps1')
$stopInstalledAgent={
    param([string]$exe)
    & $exe stop | Out-Host
    if ($LASTEXITCODE -ne 0) {throw 'Agent could not stop; files and startup entry unchanged.'}
}
$getInstalledAgentProcesses={
    Get-Process -Name 'NoNapp.Agent' -ErrorAction SilentlyContinue
}
$clearInstalledStartup={
    if (Test-Path -LiteralPath $runKey) {
        Remove-ItemProperty -Path $runKey -Name 'NoNapp' -ErrorAction SilentlyContinue
    }
}
# Logs, shell-hook backups and state retained for recovery. -KeepLogs remains
# accepted for backward compatibility; no user data is deleted by default.
Invoke-NoNappUninstallTransaction -InstallDir $installDir -HookStateRoot $hookRoot `
    -StopAgent $stopInstalledAgent -GetAgentProcesses $getInstalledAgentProcesses `
    -RemoveRunEntry $clearInstalledStartup
