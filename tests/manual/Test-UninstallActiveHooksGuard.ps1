#Requires -Version 5.1
# Tests the exact production uninstall readiness function using temporary
# files ONLY. Never runs Uninstall-NoNapp.ps1 and never stops the real Agent.
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '../../installer/NoNapp.UninstallReadiness.ps1')
$root=Join-Path $env:TEMP ('NoNapp-UninstallGuard-'+[guid]::NewGuid().ToString('N'))
$hooks=Join-Path $root 'hooks'
$profile=Join-Path $hooks 'profile-isolated.json'
$clink=Join-Path $hooks 'Clink/clink-managed.json'
$persistent=Join-Path $hooks 'PersistentClink.json'
$lua=Join-Path $hooks 'ClinkScripts/nonapp-managed.lua'
$untrackedProfile=Join-Path $root 'Microsoft.PowerShell_profile.ps1'
$dummyAgent=Join-Path $root 'NoNapp.Agent.exe'
$dummyCli=Join-Path $root 'NoNapp.Cli.exe'
try {
 [void][IO.Directory]::CreateDirectory($root)
 [IO.File]::WriteAllText($dummyAgent,'UNCHANGED_AGENT')
 [IO.File]::WriteAllText($dummyCli,'UNCHANGED_CLI')
 $agentHash=(Get-FileHash -LiteralPath $dummyAgent -Algorithm SHA256).Hash
 $cliHash=(Get-FileHash -LiteralPath $dummyCli -Algorithm SHA256).Hash
 # Make sure the user-facing uninstaller actually calls this testable guard
 # before its first Agent stop. No script is executed by this source check.
 $uninstaller=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '../../installer/Uninstall-NoNapp.ps1'))
 $transaction=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '../../installer/NoNapp.UninstallTransaction.ps1'))
 $guard=$uninstaller.IndexOf('Assert-NoNappUninstallHookReadiness -HookStateRoot $hookRoot',[StringComparison]::Ordinal)
 $invoke=$uninstaller.IndexOf('Invoke-NoNappUninstallTransaction -InstallDir $installDir',[StringComparison]::Ordinal)
 $stop=$uninstaller.IndexOf('& $exe stop',[StringComparison]::Ordinal)
 $innerGuard=$transaction.IndexOf('Assert-NoNappUninstallHookReadiness -HookStateRoot $HookStateRoot',[StringComparison]::Ordinal)
 $innerStop=$transaction.IndexOf('& $StopAgent $cli',[StringComparison]::Ordinal)
 if($guard -lt 0 -or $invoke -lt 0 -or $stop -lt 0 -or $guard -gt $invoke -or
    $innerGuard -lt 0 -or $innerStop -lt 0 -or $innerGuard -gt $innerStop) {
  throw 'The production uninstaller does not enforce active-hook readiness before stopping the Agent.'
 }
 Assert-NoNappUninstallHookReadiness -HookStateRoot $hooks
 [void][IO.Directory]::CreateDirectory($hooks)
 [IO.File]::WriteAllText((Join-Path $hooks 'unmanaged.txt'),'PRESERVE ME')
 Assert-NoNappUninstallHookReadiness -HookStateRoot $hooks
 Write-Host '[PASS] Uninstaller preflight allows absent hooks and ignores unrelated files.'
 foreach($scenario in @('PowerShell','Clink','Both','PersistentClink','ManagedLua','UntrackedProfile')) {
  if($scenario -in @('PowerShell','Both')) { [IO.File]::WriteAllText($profile,'{}') }
  if($scenario -in @('Clink','Both')) {
   [void][IO.Directory]::CreateDirectory((Split-Path $clink -Parent))
   [IO.File]::WriteAllText($clink,'{}')
  }
  if($scenario -eq 'PersistentClink'){[IO.File]::WriteAllText($persistent,'{}')}
  if($scenario -eq 'ManagedLua'){
   [void][IO.Directory]::CreateDirectory((Split-Path $lua -Parent))
   [IO.File]::WriteAllText($lua,'-- Managed NoNapp')
  }
  if($scenario -eq 'UntrackedProfile'){[IO.File]::WriteAllText($untrackedProfile,'# >>> NoNapp Shell Hooks v1 >>>')}
  $blocked=$false
  try { Assert-NoNappUninstallHookReadiness -HookStateRoot $hooks -ProfilePaths $untrackedProfile }
  catch {
   if($_.Exception.Message -notmatch 'Active managed shell hooks found'){throw}
   $blocked=$true
  }
  if(-not $blocked){throw "$scenario active hooks unexpectedly allowed uninstall."}
  if((Get-FileHash -LiteralPath $dummyAgent -Algorithm SHA256).Hash -ne $agentHash -or
     (Get-FileHash -LiteralPath $dummyCli -Algorithm SHA256).Hash -ne $cliHash){
   throw "$scenario preflight changed files."
  }
  if(-not [IO.File]::Exists((Join-Path $hooks 'unmanaged.txt'))) {
   throw "$scenario preflight deleted unrelated user data."
  }
  Write-Host "[PASS] $scenario managed hooks block uninstall before Agent stop."
  Remove-Item -LiteralPath $profile -Force -ErrorAction SilentlyContinue
  Remove-Item -LiteralPath $clink -Force -ErrorAction SilentlyContinue
  foreach($evidence in @($persistent,$lua,$untrackedProfile)){
   if([IO.File]::Exists($evidence)){[IO.File]::Delete($evidence)}
  }
 }
 Assert-NoNappUninstallHookReadiness -HookStateRoot $hooks
 Write-Host 'PASS: isolated uninstall preflight blocks active hooks and preserves files/state.'
} finally {
 Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}
