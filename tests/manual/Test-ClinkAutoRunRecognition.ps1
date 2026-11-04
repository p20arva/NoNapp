#Requires -Version 5.1
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '../../installer/NoNapp.ClinkAutoRun.ps1')
$root=Join-Path $env:TEMP ('NoNapp-AutoRun-'+[guid]::NewGuid().ToString('N'))
try{
 $install=Join-Path $root 'clink'
 $foreign=Join-Path $root 'foreign'
 [void][IO.Directory]::CreateDirectory($install)
 [void][IO.Directory]::CreateDirectory($foreign)
 $launcher=Join-Path $install 'clink.bat'
 $exe=Join-Path $install 'clink_x64.exe'
 $otherExe=Join-Path $foreign 'clink_x64.exe'
 [IO.File]::WriteAllText($launcher,'@echo off')
 [IO.File]::WriteAllText($exe,'test executable')
 [IO.File]::WriteAllText($otherExe,'test executable')
 $quoted='"'+$launcher+'"'
 $good=@(
  ($quoted+' inject --autorun --profile ~\clink'),
  ($quoted+' inject --autorun'),
  ($quoted+' inject --autorun --profile "C:\Custom Profile"')
 )
 foreach($value in $good){
  if(-not (Test-NoNappClinkAutoRun -AutoRun $value -ClinkExe $exe)){
   throw "Rejected valid same-directory Clink autorun: $value"
  }
 }
 $bad=@(
  ($quoted+' inject --autorun & echo unsafe'),
  ('echo foreign & '+$quoted+' inject --autorun'),
  ($quoted+' inject --autorun | more'),
  ($quoted+' inject --autorun >nul'),
  ($quoted+' inject --autorun --profile ~\clink && echo unsafe'),
  ($quoted+' inject --autorun --unknown'),
  ('"C:\elsewhere\clink.bat" inject --autorun'),
  ('clink inject --autorun')
 )
 foreach($value in $bad){
  if(Test-NoNappClinkAutoRun -AutoRun $value -ClinkExe $exe){
   throw "Accepted foreign/ambiguous CMD AutoRun: $value"
  }
 }
 if(Test-NoNappClinkAutoRun -AutoRun $good[0] -ClinkExe $otherExe){
  throw 'Accepted Clink AutoRun from a different installation.'
 }
 [IO.File]::Delete($launcher)
 if(Test-NoNappClinkAutoRun -AutoRun $good[0] -ClinkExe $exe){
  throw 'Accepted nonexistent launcher.'
 }
 Write-Host 'PASS: same-install Clink AutoRun recognized; foreign/chained/modified commands rejected.'
}finally{
 Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}
