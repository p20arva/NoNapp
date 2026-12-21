#Requires -Version 5.1
[CmdletBinding()]
param([switch]$KeepLogs)
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'NoNapp.LoginStartup.ps1')
$installDir=Join-Path $env:LOCALAPPDATA 'Programs\NoNapp'
$runKey='HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$hookRoot=Join-Path $env:LOCALAPPDATA 'NoNapp\ShellHooks'
$documents=[Environment]::GetFolderPath([Environment+SpecialFolder]::MyDocuments)
$profilePaths=@('PowerShell','WindowsPowerShell') | ForEach-Object {
    Join-Path (Join-Path $documents $_) 'Microsoft.PowerShell_profile.ps1'
}
# Refuse uninstall before stopping any Agent if managed shell hooks still exist.
# This decision is tested against isolated roots in Test-UninstallActiveHooksGuard.ps1.
. (Join-Path $PSScriptRoot 'NoNapp.UninstallReadiness.ps1')
Assert-NoNappUninstallHookReadiness -HookStateRoot $hookRoot -ProfilePaths $profilePaths

# Production entrypoint retains fixed current-user paths and no test-only inputs.
# The separate transaction accepts temporary paths only when called explicitly
# from isolated tests; this user-facing script never accepts InstallDir overrides.
. (Join-Path $PSScriptRoot 'NoNapp.UninstallTransaction.ps1')
$stopInstalledAgent={
    param([string]$exe)
    & $exe stop | Out-Host
    if ($LASTEXITCODE -ne 0) {throw 'Agent could not stop; files and startup entry unchanged.'}
    for ($i=0; $i -lt 40 -and (Get-Process -Name 'NoNapp.Agent' -ErrorAction SilentlyContinue); $i++) {
        Start-Sleep -Milliseconds 150
    }
}
$startInstalledAgent={
    param([string]$exe)
    $start=Start-Process -FilePath $exe -ArgumentList 'start' -WorkingDirectory $installDir -WindowStyle Hidden -PassThru
    try {
        if (-not $start.WaitForExit(15000) -or $start.ExitCode -ne 0) { throw 'Installed Agent restart failed.' }
    } finally { $start.Dispose() }
}
$getInstalledAgentProcesses={
    Get-Process -Name 'NoNapp.Agent' -ErrorAction SilentlyContinue
}
$readInstalledStartup={
    if (-not (Test-Path -LiteralPath $runKey)) { return @{Exists=$false;Value=''} }
    $key=Get-Item -LiteralPath $runKey
    $value=$key.GetValue('NoNapp',$null,'DoNotExpandEnvironmentNames')
    if ($null -ne $value -and $key.GetValueKind('NoNapp') -ne [Microsoft.Win32.RegistryValueKind]::String) {
        throw 'NoNapp startup entry has an unexpected registry value type.'
    }
    return @{Exists=($null -ne $value);Value=[string]$value}
}
$writeInstalledStartup={
    param([bool]$present,[string]$value)
    Set-NoNappLoginStartup -Present $present -Value $value
}
# Logs, shell-hook backups and state retained for recovery. -KeepLogs remains
# accepted for backward compatibility; no user data is deleted by default.
Invoke-NoNappUninstallTransaction -InstallDir $installDir -HookStateRoot $hookRoot `
    -ProfilePaths $profilePaths -StopAgent $stopInstalledAgent -StartAgent $startInstalledAgent `
    -GetAgentProcesses $getInstalledAgentProcesses -ReadRunEntry $readInstalledStartup -WriteRunEntry $writeInstalledStartup
