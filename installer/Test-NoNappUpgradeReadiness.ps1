#Requires -Version 5.1
[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'NoNapp.UpgradeReadiness.ps1')
$install=Join-Path $env:LOCALAPPDATA 'Programs/NoNapp'
$state=Join-Path $env:LOCALAPPDATA 'NoNapp/ShellHooks'
$key='HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$readRun={
    if(-not (Test-Path -LiteralPath $key)){return @{Exists=$false;Value=''}}
    $item=Get-ItemProperty -LiteralPath $key
    $exists=$item.PSObject.Properties.Name -contains 'NoNapp'
    return @{Exists=$exists;Value=$(if($exists){[string]$item.NoNapp}else{''})}
}
$getProcesses={
    Get-Process -Name 'NoNapp.Agent' -ErrorAction SilentlyContinue | ForEach-Object {
        $resolved=$null
        try{$resolved=$_.Path}catch{}
        [pscustomobject]@{Pid=$_.Id;Path=$resolved}
    }
}
$getStatus={
    param($exe)
    $status=(& $exe status | Out-String).Trim()
    if($LASTEXITCODE -ne 0){throw "CLI status returned exit code $LASTEXITCODE"}
    return $status
}
Write-Host '[preflight] Read-only upgrade readiness check: no build, stop, registry edits or file writes.'
$result=Test-NoNappUpgradeReadiness -InstallDir $install -HookStateRoot $state -ReadRunEntry $readRun -GetAgentProcesses $getProcesses -GetAgentStatus $getStatus
Write-Host "[preflight] Agent status: $($result.Status)"
Write-Host "[preflight] Login startup: $($result.Startup)"
if($result.AgentHash){Write-Host "[preflight] Installed Agent SHA256: $($result.AgentHash)"}
if($result.CliHash){Write-Host "[preflight] Installed CLI SHA256: $($result.CliHash)"}
if(-not $result.Ready){
    foreach($reason in $result.Reasons){Write-Warning $reason}
    throw 'BLOCKED: upgrade readiness checks failed. Installed NoNapp was not changed.'
}
Write-Host 'PASS: installed Agent/CLI readiness checks; no state changed.'
Write-Host '[preflight] PASS is not approval to upgrade while jobs are active. Actual upgrade remains a separate opt-in action.'
