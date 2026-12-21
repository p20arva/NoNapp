#Requires -Version 5.1
[CmdletBinding()]
param([switch]$AllowAgentInterruption)
$ErrorActionPreference='Stop'
$root=(Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$tests=@(
 'Test-PowerShellProfileManager.ps1',
 'Test-NoNappClinkManager.ps1',
 'Test-InstallerRollback.ps1',
 'Test-UpgradeReadiness.ps1',
 'Test-RecoveryCheckpoint.ps1',
 'Test-RecoveryCommand.ps1',
 'Test-RecoveryConsent.ps1',
 'Test-RecoveryIntegration.ps1',
 'Test-RecoveryActiveHooksGuard.ps1',
 'Test-RecoveryAgentLease.ps1',
 'Test-ProductionRecoveryApply.ps1',
 'Test-ProductionRecoveryRollbackLease.ps1',
 'Test-RecoveryProductionEntrypoint.ps1',
 'Test-UninstallActiveHooksGuard.ps1',
 'Test-InstallerUninstallLifecycle.ps1'
)
foreach($name in $tests){
 Write-Host "[acceptance] Starting $name"
 & (Join-Path $PSScriptRoot $name)
 if(-not $?){throw "Acceptance test failed: $name"}
}
Write-Host '[PASS] Isolated installation, recovery, consent, PowerShell and Clink suites'
if(-not $AllowAgentInterruption){
 Write-Host '[acceptance] Real-binaries test skipped (requires -AllowAgentInterruption).'
 Write-Host '[acceptance] Installed Agent and real Windows startup were not changed.'
 return
}
Write-Host '[acceptance] Starting real Agent/CLI test; installed Agent is temporarily interrupted.'
& (Join-Path $PSScriptRoot 'Test-InstallerRealBinaries.ps1') -AllowAgentInterruption -TestCheckpointRecovery
if(-not $?){throw 'Real-binaries acceptance test failed.'}
Write-Host '[PASS] Final acceptance: isolated suites and real-binary Recovery/Consent completed'
