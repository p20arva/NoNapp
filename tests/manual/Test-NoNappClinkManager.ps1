#Requires -Version 5.1
$ErrorActionPreference='Stop'
$root=Join-Path $env:TEMP ('NoNapp-Clink-Tests-'+[guid]::NewGuid().ToString('N'))
$manager=Join-Path $PSScriptRoot '../../integrations/shellhooks/Manage-NoNappClink.ps1'
$scripts=Join-Path $root 'scripts'
$state=Join-Path $root 'state'
$cli=Join-Path $root 'NoNapp.Cli.exe'
$target=Join-Path $scripts 'nonapp-managed.lua'
$other=Join-Path $scripts 'another.lua'
try {
 [void][IO.Directory]::CreateDirectory($scripts)
 [IO.File]::WriteAllText($cli,'dummy')
 [IO.File]::WriteAllText($other,'-- personal Lua')
 $s=(& $manager -Action Status -ScriptsDirectory $scripts -StateRoot $state|Out-String)
 if($s -notmatch 'DISABLED'){throw 'Initial status mismatch'}
 & $manager -Action Enable -ScriptsDirectory $scripts -StateRoot $state -CliPath $cli
 if(-not [IO.File]::Exists($target)){throw 'Managed Lua missing'}
 $managedLua=[IO.File]::ReadAllText($target)
 $expectedPath=[IO.Path]::GetFullPath($cli)
 $embeddedLine=($managedLua -split '\r?\n' | Where-Object {$_ -like 'local embedded_cli*'} | Select-Object -First 1)
 Write-Host "[test] Expected CLI path: $expectedPath"
 Write-Host "[test] Managed initializer: $embeddedLine"
 if(-not $managedLua.Contains($expectedPath)){throw 'Managed Lua lacks explicit CLI path'}
 $bytes=[Convert]::ToBase64String([IO.File]::ReadAllBytes($target))
 $s=(& $manager -Action Status -ScriptsDirectory $scripts -StateRoot $state|Out-String)
 if($s -notmatch 'ENABLED'){throw 'Enabled status mismatch'}
 & $manager -Action Enable -ScriptsDirectory $scripts -StateRoot $state -CliPath $cli
 if($bytes -ne [Convert]::ToBase64String([IO.File]::ReadAllBytes($target))){throw 'Enable not idempotent'}
 & $manager -Action Disable -ScriptsDirectory $scripts -StateRoot $state
 if([IO.File]::Exists($target) -or -not [IO.File]::Exists($other)){throw 'Disable changed unrelated scripts'}
 & $manager -Action Disable -ScriptsDirectory $scripts -StateRoot $state
 [IO.File]::WriteAllText($target,'-- third party script')
 $rejected=$false
 try { & $manager -Action Enable -ScriptsDirectory $scripts -StateRoot $state -CliPath $cli }catch{$rejected=$true}
 if(-not $rejected){throw 'Unmanaged collision was not rejected'}
 [IO.File]::Delete($target)
 & $manager -Action Enable -ScriptsDirectory $scripts -StateRoot $state -CliPath $cli
 [IO.File]::AppendAllText($target,[Environment]::NewLine+'-- user change')
 $rejected=$false
 try { & $manager -Action Disable -ScriptsDirectory $scripts -StateRoot $state }catch{$rejected=$true}
 if(-not $rejected -or -not [IO.File]::Exists($target)){throw 'Edited script was deleted'}
 Write-Host 'PASS: Clink opt-in enable/status/disable, idempotence, collisions and tamper preservation'
}finally {Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue}
