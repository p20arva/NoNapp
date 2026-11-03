#Requires -Version 5.1
$ErrorActionPreference='Stop'
$scriptPath=Join-Path $PSScriptRoot '../../installer/Manage-NoNappPersistentHooks.ps1'
# Status is read-only and must work without Clink or an installed Agent.
& $scriptPath -Action Status
if(-not $?){throw 'Persistent hook status failed.'}
# Invalid Clink path should be rejected before enabling profiles, scripts or autorun.
$rejected=$false
try { & $scriptPath -Action Enable -ClinkExe (Join-Path $env:TEMP 'nonapp-missing-clink-executable.exe') | Out-Null }
catch {$rejected=$true}
if(-not $rejected){throw 'Missing Clink executable was not rejected.'}
Write-Host 'PASS: persistent hook status is readable and missing Clink is rejected before activation.'
