#Requires -Version 5.1
[CmdletBinding()]
param(
 [ValidateSet('List','Preview','Apply')][string]$Action='List',
 [string]$CheckpointId,
 [switch]$AllowAgentInterruption,
 [string]$Confirmation
)
$ErrorActionPreference='Stop'
$install=Join-Path $env:LOCALAPPDATA 'Programs/NoNapp'
$root=Join-Path $env:LOCALAPPDATA 'NoNapp/Recovery'
$hooks=Join-Path $env:LOCALAPPDATA 'NoNapp/ShellHooks'
$runKey='HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
. (Join-Path $PSScriptRoot 'NoNapp.RecoveryCommand.ps1')

if($Action -eq 'List'){
 Write-Host '[recovery] READ-ONLY catalog. No Agent, files or registry changes.'
 $items=@(Get-NoNappRecoveryCatalog -RecoveryRoot $root -InstallDir $install)
 if($items.Count -eq 0){Write-Host '[recovery] No completed checkpoints found.'}
 else{$items|Format-Table CheckpointId,Status,PriorAgentRunning,PriorAutoStart,Problem -AutoSize|Out-Host}
 return
}
if(-not $CheckpointId){throw 'Preview/Apply requires -CheckpointId (32 lowercase hexadecimal characters).'}
if($Action -eq 'Preview'){
 Write-Host '[recovery] READ-ONLY preview. No Agent, files or registry changes.'
 $plan=Invoke-NoNappRecoveryPlan -RecoveryRoot $root -InstallDir $install -CheckpointId $CheckpointId
 $plan|Format-List|Out-Host
 Write-Host '[recovery] Preview only. Use Apply with explicit consent only after safety preflight.'
 return
}

# Production Apply: never accept alternate installation/recovery paths.
# It is intentionally stricter than the internal disposable-test engine.
. (Join-Path $PSScriptRoot 'NoNapp.RecoveryProduction.ps1')
$cli=Join-Path $install 'NoNapp.Cli.exe'
$readRun={
 $exists=$false;$value=''
 if(Test-Path -LiteralPath $runKey){
  $r=Get-ItemProperty -LiteralPath $runKey
  $exists=$r.PSObject.Properties.Name -contains 'NoNapp'
  if($exists){$value=[string]$r.NoNapp}
 }
 return @{Exists=$exists;Value=$value}
}
$writeRun={
 param([bool]$present,[string]$value)
 if($present){
  New-Item -Path $runKey -Force|Out-Null
  New-ItemProperty -Path $runKey -Name 'NoNapp' -PropertyType String -Value $value -Force|Out-Null
 }elseif(Test-Path -LiteralPath $runKey){
  Remove-ItemProperty -LiteralPath $runKey -Name 'NoNapp' -ErrorAction Stop
 }
}
$processes={
 Get-Process -Name 'NoNapp.Agent' -ErrorAction SilentlyContinue |
  ForEach-Object { [pscustomobject]@{Path=$_.Path} }
}
$status={
 param([string]$exe)
 $out=(& $exe status | Out-String).Trim()
 if($LASTEXITCODE -ne 0){throw 'Installed CLI status failed.'}
 return $out
}
$isRunning={
 param([string]$exe)
 $out=& $status $exe
 if($out -eq 'Agent: RUNNING'){return $true}
 if($out -eq 'Agent: STOPPED'){return $false}
 throw 'Unknown Agent status.'
}
$stop={
 param([string]$exe)
 & $exe stop | Out-Host
 if($LASTEXITCODE -ne 0){throw 'Installed Agent stop failed.'}
}
$start={
 param([string]$exe)
 $child=Start-Process -FilePath $exe -ArgumentList 'start' -WorkingDirectory (Split-Path -Parent $exe) -PassThru
 if(-not $child){throw 'Failed to invoke installed CLI start.'}
 try {
  if(-not $child.WaitForExit(15000) -or $child.ExitCode -ne 0){throw 'Installed CLI start failed or timed out.'}
 }finally{$child.Dispose()}
 for($i=0;$i -lt 40;$i++){
  if(& $isRunning $exe){return}
  Start-Sleep -Milliseconds 150
 }
 throw 'Restored Agent did not report RUNNING.'
}
$unexpectedHooks={
 # Fail closed on leftover managed markers even without a valid journal.
 if($global:NoNappShellHooksActive){'Current PowerShell has an active NoNapp hook'}
 $docs=[Environment]::GetFolderPath([Environment+SpecialFolder]::MyDocuments)
 foreach($name in @('PowerShell','WindowsPowerShell')){
  $profile=Join-Path (Join-Path $docs $name) 'Microsoft.PowerShell_profile.ps1'
  if([IO.File]::Exists($profile)){
   if(([IO.File]::ReadAllText($profile)).Contains('# >>> NoNapp Shell Hooks v1 >>>')){
    "Profile marker: $profile"
   }
  }
 }
 if([IO.File]::Exists((Join-Path $hooks 'PersistentClink.json'))){'Persistent Clink integration journal'}
 if([IO.File]::Exists((Join-Path $hooks 'ClinkScripts/nonapp-managed.lua'))){'Persistent Clink managed Lua'}
}
$busy={
 # No inference from command text: require all other supported interpreters
 # to be closed. Fail closed if WMI enumeration is unavailable.
 $names=@('cmd.exe','powershell.exe','pwsh.exe','python.exe','pythonw.exe','py.exe')
 $items=Get-CimInstance Win32_Process -ErrorAction Stop |
  Where-Object { $_.Name -in $names -and [int]$_.ProcessId -ne $PID }
 foreach($item in $items){ "$($item.Name) PID=$($item.ProcessId)" }
}
$apply=@{
 CheckpointId=$CheckpointId;AllowAgentInterruption=$AllowAgentInterruption;Confirmation=$Confirmation
 RecoveryRoot=$root;InstallDir=$install;HookStateRoot=$hooks
 ReadRunEntry=$readRun;WriteRunEntry=$writeRun;GetAgentProcesses=$processes
 GetAgentStatus=$status;IsRunning=$isRunning;StopAgent=$stop;StartAgent=$start
 GetPotentialBusyProcesses=$busy;GetUnexpectedHookEvidence=$unexpectedHooks
}
Write-Host '[recovery] APPLY requested. Refuse unless installed Agent is STOPPED, managed hooks disabled, and other supported interpreters are closed.'
Invoke-NoNappProductionRecovery @apply | Out-Host
