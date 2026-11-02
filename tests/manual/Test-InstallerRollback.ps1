#Requires -Version 5.1
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '../../installer/NoNapp.InstallTransaction.ps1')
$cases=@('BeforeStop','AfterAgentCopy','AfterCliCopy','AfterRunEntry','AfterStart')
foreach($initiallyRunning in @($false,$true)){
 foreach($fault in $cases){
  $root=Join-Path $env:TEMP ('NoNapp-Rollback-'+[guid]::NewGuid().ToString('N'))
  $install=Join-Path $root 'installed'
  $stage=Join-Path $root 'stage'
  $backup=Join-Path $root 'backup'
  [void][IO.Directory]::CreateDirectory($install)
  [void][IO.Directory]::CreateDirectory($stage)
  $oldAgent=Join-Path $install 'NoNapp.Agent.exe'
  $oldCli=Join-Path $install 'NoNapp.Cli.exe'
  $newAgent=Join-Path $stage 'NoNapp.Agent.exe'
  $newCli=Join-Path $stage 'NoNapp.Cli.exe'
  [IO.File]::WriteAllText($oldAgent,'OLD_AGENT')
  [IO.File]::WriteAllText($oldCli,'OLD_CLI')
  [IO.File]::WriteAllText($newAgent,'NEW_AGENT')
  [IO.File]::WriteAllText($newCli,'NEW_CLI')
  $script:running=$initiallyRunning
  $script:runPresent=$true
  $script:runValue='"C:\OLD\NoNapp.Agent.exe"'
  $isRunning={param($path) return $script:running}
  $stop={param($path) $script:running=$false}
  $start={param($path) $script:running=$true}
  $readRun={return @{Exists=$script:runPresent;Value=$script:runValue}}
  $writeRun={param($present,$value) $script:runPresent=$present;$script:runValue=$value}
  try{
   $caught=$false
   try {
    Invoke-NoNappInstallTransaction -InstallDir $install -NewAgent $newAgent -NewCli $newCli -BackupDir $backup -IsRunning $isRunning -StopAgent $stop -StartAgent $start -ReadRunEntry $readRun -WriteRunEntry $writeRun -ConfigureRun $true -NewRunValue '"C:\NEW\NoNapp.Agent.exe"' -InjectFault $fault | Out-Null
   }catch{
    if($_.Exception.Message -notmatch 'Rollback completed'){throw "Rollback failed for $fault running=$initiallyRunning : $($_.Exception.Message)"}
    $caught=$true
   }
   if(-not $caught){throw "Injection was not triggered: $fault"}
   if([IO.File]::ReadAllText($oldAgent) -ne 'OLD_AGENT'){throw "Agent rollback failed: $fault"}
   if([IO.File]::ReadAllText($oldCli) -ne 'OLD_CLI'){throw "CLI rollback failed: $fault"}
   if($script:running -ne $initiallyRunning){throw "Running-state rollback failed: $fault"}
   if(-not $script:runPresent -or $script:runValue -ne '"C:\OLD\NoNapp.Agent.exe"'){throw "AutoStart rollback failed: $fault"}
   Write-Host "PASS: $fault, initially running=$initiallyRunning"
  }finally{Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue}
 }
}
Write-Host 'PASS: rollback across 10 injected failures without changes to Windows installation or registry'
