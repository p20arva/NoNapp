#Requires -Version 5.1
[CmdletBinding()]
param(
 [ValidateSet('Status','Enable','Disable')][string]$Action='Status',
 [string]$ClinkExe
)
$ErrorActionPreference='Stop'
$root=(Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$psManager=Join-Path $root 'integrations/shellhooks/Manage-NoNappPowerShellProfile.ps1'
$clinkManager=Join-Path $root 'integrations/shellhooks/Manage-NoNappClink.ps1'
$cli=Join-Path $env:LOCALAPPDATA 'Programs/NoNapp/NoNapp.Cli.exe'
$stateRoot=Join-Path $env:LOCALAPPDATA 'NoNapp/ShellHooks'
$scriptsDir=Join-Path $stateRoot 'ClinkScripts'
$clinkState=Join-Path $stateRoot 'PersistentClink.json'
$cmdKey='HKCU:\Software\Microsoft\Command Processor'
. (Join-Path $PSScriptRoot 'NoNapp.ClinkAutoRun.ps1')
. (Join-Path $PSScriptRoot 'NoNapp.PersistentHookDisable.ps1')
function Get-CmdAutoRun {
 $value=$null;$kind=$null
 if(Test-Path -LiteralPath $cmdKey){
  $key=Get-Item -LiteralPath $cmdKey
  $value=$key.GetValue('AutoRun',$null,'DoNotExpandEnvironmentNames')
  if($null -ne $value){$kind=[string]$key.GetValueKind('AutoRun')}
 }
 return @{Exists=($null -ne $value);Value=[string]$value;Kind=$kind}
}
function Invoke-Clink([string]$exe,[string[]]$arguments){
 & $exe @arguments | Out-Host
 if($LASTEXITCODE -ne 0){throw "Clink command failed: $($arguments -join ' ') (exit $LASTEXITCODE)"}
}
function Read-State {
 if([IO.File]::Exists($clinkState)){return (Get-Content -LiteralPath $clinkState -Raw | ConvertFrom-Json)}
 return $null
}
function Get-ClinkPath {
 if($ClinkExe){return [IO.Path]::GetFullPath($ClinkExe)}
 $previous=Read-State
 if($previous){return [string]$previous.ClinkExe}
 return $null
}
function Show-Status {
 foreach($shell in @('PowerShell7','WindowsPowerShell')){
  & $psManager -Action Status -Shell $shell | Out-Host
 }
 if([IO.Directory]::Exists($scriptsDir)){
  & $clinkManager -Action Status -ScriptsDirectory $scriptsDir | Out-Host
 }else {Write-Host 'NoNapp Clink: DISABLED (no scripts folder)'}
 $before=Get-CmdAutoRun
 Write-Host ("CMD AutoRun: " + $(if($before.Exists){'PRESENT'}else{'ABSENT'}))
 $state=Read-State
 Write-Host ("NoNapp persistent Clink activation: " + $(if($state){'MANAGED'}else{'NOT MANAGED'}))
 if($state -and ($before.Exists -ne [bool]$state.OriginalAutoRunExists -or
     ($before.Exists -and $before.Value -cne [string]$state.InstalledAutoRun))) {
  Write-Warning 'CMD AutoRun changed since activation; NoNapp will not overwrite it.'
 }
}
if($Action -eq 'Status'){Show-Status;return}
$clink=Get-ClinkPath
if($Action -eq 'Enable'){
 if(-not [IO.File]::Exists($cli)){throw "Installed CLI is missing: $cli"}
 if(-not $clink -or -not [IO.File]::Exists($clink)){throw 'Enable requires -ClinkExe pointing to the installed Clink executable.'}
 $state=Read-State
 if($state){
  if(-not [string]::Equals($clink,[string]$state.ClinkExe,[StringComparison]::OrdinalIgnoreCase)){
   throw 'A different Clink executable is already managed; use Disable first.'
  }
  Write-Host 'NoNapp persistent Clink already managed. Checking shell hooks.'
  foreach($shell in @('PowerShell7','WindowsPowerShell')){
   & $psManager -Action Enable -Shell $shell -CliPath $cli
  }
  Show-Status
  return
 }
 $before=Get-CmdAutoRun
 # A standalone Clink-owned CMD AutoRun from the SAME installed Clink is safe to reuse.
 # Never replace, append to, or uninstall a pre-existing AutoRun entry.
 if($before.Exists){
  if(-not (Test-NoNappClinkAutoRun -AutoRun $before.Value -ClinkExe $clink)){
   throw 'Existing CMD AutoRun is not a recognized standalone Clink launcher from this installation. No changes made.'
  }
  Write-Host '[preflight] Existing Clink CMD AutoRun recognized; preserving its exact value.'
 }
 if([Environment]::GetEnvironmentVariable('CLINK_NOAUTORUN','User') -or
    [Environment]::GetEnvironmentVariable('CLINK_NOAUTORUN','Machine')){
  throw 'CLINK_NOAUTORUN is configured. Automatic CMD hook loading would be suppressed.'
 }
 $psEnabled=New-Object 'System.Collections.Generic.List[string]'
 $luaEnabled=$false;$registered=$false;$autorunInstalled=$false
 $rollbackErrors=New-Object 'System.Collections.Generic.List[string]'
 try {
  foreach($shell in @('PowerShell7','WindowsPowerShell')){
   $status=(& $psManager -Action Status -Shell $shell | Out-String)
   if($status -notmatch 'NoNapp: ENABLED'){
    & $psManager -Action Enable -Shell $shell -CliPath $cli
    $psEnabled.Add($shell)
   }
  }
  [void][IO.Directory]::CreateDirectory($scriptsDir)
  & $clinkManager -Action Enable -ScriptsDirectory $scriptsDir -CliPath $cli
  $luaEnabled=$true
  Invoke-Clink $clink @('installscripts',$scriptsDir)
  $registered=$true
  if(-not $before.Exists){
   Invoke-Clink $clink @('autorun','install')
   $autorunInstalled=$true
   $after=Get-CmdAutoRun
   if(-not $after.Exists -or $after.Value -notmatch '(?i)\bclink\b'){
    throw 'Clink command succeeded but CMD AutoRun was not set as expected.'
   }
  }else{
   $after=Get-CmdAutoRun
   if(-not $after.Exists -or $after.Value -cne $before.Value){
    throw 'Existing Clink CMD AutoRun changed during registration. NoNapp will not overwrite it.'
   }
  }
  [void][IO.Directory]::CreateDirectory($stateRoot)
  $entry=[ordered]@{
   Version=1;ClinkExe=$clink;ScriptsDirectory=$scriptsDir;
   OwnAutoRun=$autorunInstalled;InstalledAutoRun=[string]$after.Value;
   OriginalAutoRunExists=[bool]$before.Exists;OriginalAutoRun=[string]$before.Value
  }
  $temp=Join-Path $stateRoot ('.persistent-clink-'+[guid]::NewGuid().ToString('N')+'.tmp')
  try{
   [IO.File]::WriteAllText($temp,($entry | ConvertTo-Json -Depth 4),(New-Object System.Text.UTF8Encoding($false)))
   if([IO.File]::Exists($clinkState)){throw 'Activation journal appeared unexpectedly.'}
   [IO.File]::Move($temp,$clinkState)
  }finally{if([IO.File]::Exists($temp)){[IO.File]::Delete($temp)}}
  Write-Host '[PASS] Persistent PowerShell and CMD/Clink hooks enabled for NEW sessions.'
  Show-Status
  return
 }catch{
  $failure=$_.Exception.Message
  # Best-effort reversal; never remove a changed or foreign AutoRun value.
  if($autorunInstalled){
   try{
    $now=Get-CmdAutoRun
    if($now.Exists -and $now.Value -match '(?i)\bclink\b'){
     Invoke-Clink $clink @('autorun','uninstall')
    }else{throw 'AutoRun changed; manual review required.'}
   }catch{[void]$rollbackErrors.Add("Clink AutoRun rollback: $($_.Exception.Message)")}
  }
  if($registered){
   try{Invoke-Clink $clink @('uninstallscripts',$scriptsDir)}
   catch{[void]$rollbackErrors.Add("Script registration rollback: $($_.Exception.Message)")}
  }
  if($luaEnabled){
   try{& $clinkManager -Action Disable -ScriptsDirectory $scriptsDir}
   catch{[void]$rollbackErrors.Add("Managed Lua rollback: $($_.Exception.Message)")}
  }
  foreach($shell in $psEnabled){
   try{& $psManager -Action Disable -Shell $shell}
   catch{[void]$rollbackErrors.Add("$shell rollback: $($_.Exception.Message)")}
  }
  if($rollbackErrors.Count){throw "Activation failed: $failure. PARTIAL ROLLBACK: $($rollbackErrors -join '; ') "}
  throw "Activation failed: $failure. Changes rolled back."
 }
}
$state=Read-State
if($state){
 $clink=[string]$state.ClinkExe
 if(-not [IO.File]::Exists($clink)){throw 'Managed Clink executable missing. Disable aborted.'}
 if([string]$state.ScriptsDirectory -ine $scriptsDir){throw 'Persistent Clink journal targets a different scripts directory.'}
}
$files=@(
 & $clinkManager -Action PreviewDisable -ScriptsDirectory $scriptsDir
 foreach($shell in @('PowerShell7','WindowsPowerShell')){
  & $psManager -Action PreviewDisable -Shell $shell
 }
 if($state){ [pscustomobject]@{Path=$clinkState;Before=[IO.File]::ReadAllBytes($clinkState);After=$null} }
)
$readRegistered={
 $paths=@(& $clink uninstallscripts --list)
 if($LASTEXITCODE -ne 0){throw 'Could not read the registered Clink scripts paths.'}
 return $scriptsDir -in $paths
}
$changeRegistered={
 param([bool]$present)
 if($present){Invoke-Clink $clink @('installscripts',$scriptsDir)}
 else{Invoke-Clink $clink @('uninstallscripts',$scriptsDir)}
}
$restoreAutoRun={
 param($entry)
 if((Get-CmdAutoRun).Exists){throw 'CMD AutoRun appeared during rollback.'}
 if(-not (Test-Path -LiteralPath $cmdKey)){New-Item -Path $cmdKey | Out-Null}
 New-ItemProperty -LiteralPath $cmdKey -Name 'AutoRun' -PropertyType $entry.Kind -Value $entry.Value -ErrorAction Stop | Out-Null
}
Invoke-NoNappPersistentHookDisable -Files $files -ClinkState $state -ReadAutoRun { Get-CmdAutoRun } `
 -ReadRegistration $readRegistered -ChangeRegistration $changeRegistered `
 -RemoveAutoRun { Invoke-Clink $clink @('autorun','uninstall') } -RestoreAutoRun $restoreAutoRun
Write-Host '[PASS] Managed PowerShell and Clink hooks disabled. Open fresh shells to verify.'
Show-Status
