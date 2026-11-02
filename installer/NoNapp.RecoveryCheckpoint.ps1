#Requires -Version 5.1
# Immutable post-upgrade recovery checkpoint, current user only.
function New-NoNappRecoveryCheckpoint {
 [CmdletBinding()]
 param([Parameter(Mandatory)][string]$InstallDir,[Parameter(Mandatory)][string]$RecoveryRoot,
       [Parameter(Mandatory)][scriptblock]$ReadRunEntry,[Parameter(Mandatory)][scriptblock]$IsRunning)
 $ErrorActionPreference='Stop'
 $agent=Join-Path $InstallDir 'NoNapp.Agent.exe'
 $cli=Join-Path $InstallDir 'NoNapp.Cli.exe'
 foreach($p in @($agent,$cli)){if(-not [IO.File]::Exists($p)){throw "Cannot checkpoint missing executable: $p"}}
 $run=& $ReadRunEntry
 if($null -eq $run -or $null -eq $run.Exists){throw 'Cannot checkpoint unreadable startup state.'}
 $running=[bool](& $IsRunning $cli)
 $id=[guid]::NewGuid().ToString('N')
 [void][IO.Directory]::CreateDirectory($RecoveryRoot)
 $pending=Join-Path $RecoveryRoot ('.pending-'+$id)
 $complete=Join-Path $RecoveryRoot ('checkpoint-'+$id)
 [void][IO.Directory]::CreateDirectory($pending)
 try {
  foreach($name in @('NoNapp.Agent.exe','NoNapp.Cli.exe')){
   [IO.File]::Copy((Join-Path $InstallDir $name),(Join-Path $pending $name),$false)
  }
  $meta=[ordered]@{
   Version=1;InstallDir=[IO.Path]::GetFullPath($InstallDir);AgentRunning=$running;
   RunExists=[bool]$run.Exists;RunValue=[string]$run.Value;
   AgentHash=(Get-FileHash -LiteralPath (Join-Path $pending 'NoNapp.Agent.exe') -Algorithm SHA256).Hash;
   CliHash=(Get-FileHash -LiteralPath (Join-Path $pending 'NoNapp.Cli.exe') -Algorithm SHA256).Hash
  }
  [IO.File]::WriteAllText((Join-Path $pending 'checkpoint.json'),($meta|ConvertTo-Json -Depth 4),(New-Object System.Text.UTF8Encoding($false)))
  [IO.Directory]::Move($pending,$complete)
  return $complete
 }finally{
  if([IO.Directory]::Exists($pending)){Remove-Item -LiteralPath $pending -Recurse -Force}
 }
}
function Test-NoNappRecoveryCheckpoint {
 [CmdletBinding()]
 param([Parameter(Mandatory)][string]$Checkpoint,[Parameter(Mandatory)][string]$InstallDir)
 $ErrorActionPreference='Stop'
 $path=[IO.Path]::GetFullPath($Checkpoint)
 if(-not [IO.Directory]::Exists($path) -or -not ([IO.Path]::GetFileName($path) -match '^checkpoint-[a-f0-9]{32}$')){throw 'Invalid recovery checkpoint directory.'}
 $metaPath=Join-Path $path 'checkpoint.json'
 if(-not [IO.File]::Exists($metaPath)){throw 'Recovery metadata missing.'}
 $meta=Get-Content -LiteralPath $metaPath -Raw|ConvertFrom-Json
 if($meta.Version -ne 1 -or -not [string]::Equals([IO.Path]::GetFullPath([string]$meta.InstallDir),[IO.Path]::GetFullPath($InstallDir),[StringComparison]::OrdinalIgnoreCase)){throw 'Recovery checkpoint targets a different installation.'}
 foreach($pair in @(@('NoNapp.Agent.exe','AgentHash'),@('NoNapp.Cli.exe','CliHash'))){
  $file=Join-Path $path $pair[0]
  if(-not [IO.File]::Exists($file)){throw "Recovery executable missing: $file"}
  if(-not [string]::Equals((Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash,[string]$meta.($pair[1]),[StringComparison]::OrdinalIgnoreCase)){throw "Recovery executable hash mismatch: $file"}
 }
 if($null -eq $meta.AgentRunning -or $null -eq $meta.RunExists){throw 'Incomplete recovery metadata.'}
 return $meta
}
function Restore-NoNappRecoveryCheckpoint {
 [CmdletBinding()]
 param([Parameter(Mandatory)][string]$Checkpoint,[Parameter(Mandatory)][string]$InstallDir,
       [Parameter(Mandatory)][string]$RecoveryRoot,
       [Parameter(Mandatory)][scriptblock]$IsRunning,[Parameter(Mandatory)][scriptblock]$StopAgent,
       [Parameter(Mandatory)][scriptblock]$StartAgent,[Parameter(Mandatory)][scriptblock]$ReadRunEntry,
       [Parameter(Mandatory)][scriptblock]$WriteRunEntry)
 $meta=Test-NoNappRecoveryCheckpoint -Checkpoint $Checkpoint -InstallDir $InstallDir
 . (Join-Path $PSScriptRoot 'NoNapp.InstallTransaction.ps1')
 $temp=Join-Path $RecoveryRoot ('.restore-'+[guid]::NewGuid().ToString('N'))
 $restored=$false
 try{
  $args=@{
   InstallDir=$InstallDir;NewAgent=(Join-Path $Checkpoint 'NoNapp.Agent.exe');
   NewCli=(Join-Path $Checkpoint 'NoNapp.Cli.exe');BackupDir=$temp;
   IsRunning=$IsRunning;StopAgent=$StopAgent;StartAgent=$StartAgent;
   ReadRunEntry=$ReadRunEntry;WriteRunEntry=$WriteRunEntry;
   ConfigureRun=$true;NewRunValue=[string]$meta.RunValue;
   StartAfterInstall=[bool]$meta.AgentRunning
  }
  # When the old Run key was absent, remove it after replacement via wrapped callback.
  $restoreEntry=$WriteRunEntry
  $exists=[bool]$meta.RunExists
  $args.WriteRunEntry={
   param([bool]$present,[string]$value)
   & $restoreEntry $exists $value
  }.GetNewClosure()
  Invoke-NoNappInstallTransaction @args | Out-Host
  $restored=$true
  Write-Host 'PASS: previous executables, startup entry and Agent running state restored.'
 }finally{
  # If the transaction says rollback incomplete retain its backup directory.
  # The caller must preserve this directory on error.
  if($restored -and [IO.Directory]::Exists($temp)){Remove-Item -LiteralPath $temp -Recurse -Force}
 }
}
