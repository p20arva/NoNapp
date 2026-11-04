#Requires -Version 5.1
$ErrorActionPreference='Stop'
$originalLocal=$env:LOCALAPPDATA
$root=Join-Path $env:TEMP ('NoNapp-ProductionCommand-'+[guid]::NewGuid().ToString('N'))
$env:LOCALAPPDATA=$root
$install=Join-Path $root 'Programs/NoNapp'
$recovery=Join-Path $root 'NoNapp/Recovery'
$agent=Join-Path $install 'NoNapp.Agent.exe'
$cli=Join-Path $install 'NoNapp.Cli.exe'
$entry=Join-Path $PSScriptRoot '../../installer/Recovery-NoNapp.ps1'
. (Join-Path $PSScriptRoot '../../installer/NoNapp.RecoveryCheckpoint.ps1')
try {
 [void][IO.Directory]::CreateDirectory($install)
 [IO.File]::WriteAllText($agent,'ORIGINAL_AGENT')
 [IO.File]::WriteAllText($cli,'ORIGINAL_CLI')
 $readRun={return @{Exists=$false;Value=''}}
 $isRunning={param($exe)return $false}
 $checkpoint=New-NoNappRecoveryCheckpoint -InstallDir $install -RecoveryRoot $recovery -ReadRunEntry $readRun -IsRunning $isRunning
 $id=(Split-Path $checkpoint -Leaf).Substring(11)
 $originalAgentHash=(Get-FileHash -LiteralPath $agent -Algorithm SHA256).Hash
 $originalCliHash=(Get-FileHash -LiteralPath $cli -Algorithm SHA256).Hash
 $originalCount=@(Get-ChildItem -LiteralPath $recovery -Directory -Filter 'checkpoint-*').Count
 $catalog=(& $entry -Action List | Out-String)
 if($catalog -notmatch 'READ-ONLY' -or $catalog -notmatch $id){throw 'Public List failed.'}
 $preview=(& $entry -Action Preview -CheckpointId $id | Out-String)
 if($preview -notmatch 'READ-ONLY' -or $preview -notmatch $id -or $preview -notmatch 'False'){
  throw 'Public Preview did not report read-only checkpoint state.'
 }
 $refused=$false
 try {& $entry -Action Apply -CheckpointId $id -Confirmation ('RESTORE '+$id) | Out-Null}
 catch {$refused=$true}
 if(-not $refused){throw 'Public Apply accepted missing interruption permission.'}
 $refused=$false
 try {& $entry -Action Apply -CheckpointId $id -AllowAgentInterruption -Confirmation 'WRONG' | Out-Null}
 catch {$refused=$true}
 if(-not $refused){throw 'Public Apply accepted invalid confirmation.'}
 $refused=$false
 try {& $entry -Action Preview -CheckpointId '../invalid' | Out-Null}
 catch {$refused=$true}
 if(-not $refused){throw 'Public Preview accepted path traversal.'}
 if((Get-FileHash -LiteralPath $agent -Algorithm SHA256).Hash -ne $originalAgentHash -or
    (Get-FileHash -LiteralPath $cli -Algorithm SHA256).Hash -ne $originalCliHash -or
    @(Get-ChildItem -LiteralPath $recovery -Directory -Filter 'checkpoint-*').Count -ne $originalCount){
    throw 'Read-only public actions or refused Apply changed files/checkpoints.'
 }
 Write-Host 'PASS: public List/Preview read-only, exact Apply consent refusal, path traversal rejected on disposable current-user paths.'
}
finally {
 $env:LOCALAPPDATA=$originalLocal
 Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}
