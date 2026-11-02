#Requires -Version 5.1
[CmdletBinding()]
param(
    [switch]$AllowAgentInterruption
)
$ErrorActionPreference = 'Stop'
# Explicit opt-in: this live exercise must temporarily stop any installed
# NoNapp Agent. Neither installed files nor HKCU startup entries are edited.
if (-not $AllowAgentInterruption) {
    throw 'This test temporarily stops/restarts the installed Agent. Re-run with -AllowAgentInterruption only when no tasks are running.'
}
$repo=(Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
. (Join-Path $repo 'installer/NoNapp.InstallTransaction.ps1')
$installedDir=Join-Path $env:LOCALAPPDATA 'Programs/NoNapp'
$installedCli=Join-Path $installedDir 'NoNapp.Cli.exe'
$installedAgent=Join-Path $installedDir 'NoNapp.Agent.exe'
$temp=Join-Path $env:TEMP ('NoNapp-RealBinaries-'+[guid]::NewGuid().ToString('N'))
$publishAgent=Join-Path $temp 'publish-agent'
$publishCli=Join-Path $temp 'publish-cli'
$isolated=Join-Path $temp 'isolated-install'
$firstBackup=Join-Path $temp 'backup-first'
$upgradeBackup=Join-Path $temp 'backup-upgrade'
$faultBackup=Join-Path $temp 'backup-fault'
$sourceAgent=Join-Path $publishAgent 'NoNapp.Agent.exe'
$sourceCli=Join-Path $publishCli 'NoNapp.Cli.exe'
$tempAgent=Join-Path $isolated 'NoNapp.Agent.exe'
$tempCli=Join-Path $isolated 'NoNapp.Cli.exe'
$runKey='HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$installedRunning=$false
$installedWasPresent=Test-Path -LiteralPath $installedCli -PathType Leaf
$tempAgentMayRun=$false
$previousStopped=$false
$finished=$false
$clean=$false
$installedCliHash=if([IO.File]::Exists($installedCli)){(Get-FileHash -LiteralPath $installedCli -Algorithm SHA256).Hash}else{$null}
$installedAgentHash=if([IO.File]::Exists($installedAgent)){(Get-FileHash -LiteralPath $installedAgent -Algorithm SHA256).Hash}else{$null}
function Get-RunValue {
    if (-not (Test-Path -LiteralPath $runKey)) {return @{Exists=$false;Value=''}}
    $entry=Get-ItemProperty -LiteralPath $runKey
    $present=$entry.PSObject.Properties.Name -contains 'NoNapp'
    return @{Exists=$present;Value= $(if($present){[string]$entry.NoNapp}else{''})}
}
$realRunBefore=Get-RunValue
$script:runExists=$false
$script:runValue=''
$readRun={return @{Exists=$script:runExists;Value=$script:runValue}}
$writeRun={param([bool]$present,[string]$value) $script:runExists=$present; $script:runValue=$value}
$isRunning={
    param([string]$exe)
    if (-not [IO.File]::Exists($exe)) {return $false}
    $out=(& $exe status | Out-String).Trim()
    if ($LASTEXITCODE -ne 0) {throw "Status failed for $exe"}
    return $out -eq 'Agent: RUNNING'
}
$stopAgent={
    param([string]$exe)
    & $exe stop | Out-Host
    if ($LASTEXITCODE -ne 0) {throw "Stop failed for $exe"}
}
$startAgent={
    param([string]$exe)
    $child=Start-Process -FilePath $exe -ArgumentList 'start' -WorkingDirectory (Split-Path $exe -Parent) -PassThru
    if (-not $child) {throw 'Unable to start CLI.'}
    try {
        if (-not $child.WaitForExit(15000) -or $child.ExitCode -ne 0) {throw 'CLI start failed or timed out.'}
        $ok=$false
        for($n=0;$n -lt 40;$n++){
            if (& $isRunning $exe) {$ok=$true;break}
            Start-Sleep -Milliseconds 150
        }
        if (-not $ok){throw 'New Agent did not report RUNNING.'}
    } finally {$child.Dispose()}
}
function Assert-IsolatedAgent {
    $processes=@(Get-Process -Name 'NoNapp.Agent' -ErrorAction SilentlyContinue)
    if($processes.Count -ne 1){throw "Expected exactly one Agent; found $($processes.Count)."}
    $actual=$processes[0].Path
    if(-not $actual){throw 'Unable to verify actual Agent process path.'}
    if(-not [string]::Equals([IO.Path]::GetFullPath($actual),[IO.Path]::GetFullPath($tempAgent),[StringComparison]::OrdinalIgnoreCase)){
        throw "Agent path mismatch (not isolated): $actual"
    }
}
function Assert-PublishedFiles {
    foreach($pair in @(@($sourceAgent,$tempAgent),@($sourceCli,$tempCli))){
        $expected=(Get-FileHash -LiteralPath $pair[0] -Algorithm SHA256).Hash
        $actual=(Get-FileHash -LiteralPath $pair[1] -Algorithm SHA256).Hash
        if($expected -ne $actual){throw "Isolated executable hash mismatch: $($pair[1])"}
    }
}
$baseArgs=@{
    InstallDir=$isolated
    NewAgent=$sourceAgent
    NewCli=$sourceCli
    IsRunning=$isRunning
    StopAgent=$stopAgent
    StartAgent=$startAgent
    ReadRunEntry=$readRun
    WriteRunEntry=$writeRun
    ConfigureRun=$true
    NewRunValue=('"'+$tempAgent+'"')
}
try {
    $existing=@(Get-Process -Name 'NoNapp.Agent' -ErrorAction SilentlyContinue)
    if($existing.Count -gt 1){throw 'Multiple Agents are running; refuse isolated test.'}
    if($existing.Count -eq 1){
        if(-not $installedWasPresent -or -not [IO.File]::Exists($installedAgent)){
            throw 'A running Agent is not backed by a known installed CLI/Agent pair.'
        }
        $path=$existing[0].Path
        if(-not $path -or -not [string]::Equals([IO.Path]::GetFullPath($path),[IO.Path]::GetFullPath($installedAgent),[StringComparison]::OrdinalIgnoreCase)){
            throw 'Running Agent did not come from the installed NoNapp directory. Refusing interruption.'
        }
        if(-not (& $isRunning $installedCli)){throw 'Running installed Agent did not respond to status.'}
        $installedRunning=$true
    }
    Write-Host '[test] Publishing real self-contained Agent and CLI before any interruption.'
    [void][IO.Directory]::CreateDirectory($publishAgent)
    [void][IO.Directory]::CreateDirectory($publishCli)
    & dotnet publish (Join-Path $repo 'src/NoNapp.Agent/NoNapp.Agent.csproj') -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -o $publishAgent
    if($LASTEXITCODE -ne 0 -or -not [IO.File]::Exists($sourceAgent)){throw 'Agent publish failed; no interruption performed.'}
    & dotnet publish (Join-Path $repo 'src/NoNapp.Cli/NoNapp.Cli.csproj') -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -o $publishCli
    if($LASTEXITCODE -ne 0 -or -not [IO.File]::Exists($sourceCli)){throw 'CLI publish failed; no interruption performed.'}
    if($installedRunning){
        Write-Host '[test] Temporarily stopping the known installed Agent.'
        & $stopAgent $installedCli
        $previousStopped=$true
        if(@(Get-Process -Name 'NoNapp.Agent' -ErrorAction SilentlyContinue).Count -ne 0){
            throw 'Installed Agent remains present after stop.'
        }
    }
    $tempAgentMayRun=$true
    $args1=$baseArgs.Clone()
    $args1.BackupDir=$firstBackup
    Invoke-NoNappInstallTransaction @args1 | Out-Host
    Assert-IsolatedAgent
    Assert-PublishedFiles
    if(-not $script:runExists -or $script:runValue -ne ('"'+$tempAgent+'"')){throw 'Simulated Run entry absent after fresh install.'}
    Write-Host '[PASS] Fresh temporary install: real Agent/CLI started from isolated directory.'
    $args2=$baseArgs.Clone()
    $args2.BackupDir=$upgradeBackup
    Invoke-NoNappInstallTransaction @args2 | Out-Host
    Assert-IsolatedAgent
    Assert-PublishedFiles
    Write-Host '[PASS] Temporary upgrade: running Agent stopped and restarted from isolated directory.'
    $hashBefore=(Get-FileHash -LiteralPath $tempAgent -Algorithm SHA256).Hash
    $cliHashBefore=(Get-FileHash -LiteralPath $tempCli -Algorithm SHA256).Hash
    $args3=$baseArgs.Clone()
    $args3.BackupDir=$faultBackup
    $args3.InjectFault='AfterCliCopy'
    $rejected=$false
    try {Invoke-NoNappInstallTransaction @args3 | Out-Host}
    catch {
        if($_.Exception.Message -notmatch 'Rollback completed'){throw}
        $rejected=$true
    }
    if(-not $rejected){throw 'Live injected fault was not observed.'}
    Assert-IsolatedAgent
    if($hashBefore -ne (Get-FileHash -LiteralPath $tempAgent -Algorithm SHA256).Hash -or
       $cliHashBefore -ne (Get-FileHash -LiteralPath $tempCli -Algorithm SHA256).Hash){
        throw 'Isolated binary hashes not restored after injected failure.'
    }
    Write-Host '[PASS] Live injected failure: temporary executable backups restored, Agent restarted.'
    $finished=$true
} finally {
    if($tempAgentMayRun){
        try {
            $running=@(Get-Process -Name 'NoNapp.Agent' -ErrorAction SilentlyContinue)
            if($running.Count -eq 1 -and $running[0].Path -and
                [string]::Equals([IO.Path]::GetFullPath($running[0].Path),[IO.Path]::GetFullPath($tempAgent),[StringComparison]::OrdinalIgnoreCase)) {
                if([IO.File]::Exists($tempCli)){& $stopAgent $tempCli}
            }
        } catch {Write-Warning "Could not stop isolated Agent: $($_.Exception.Message)"}
    }
    if($previousStopped){
        try {
            if(@(Get-Process -Name 'NoNapp.Agent' -ErrorAction SilentlyContinue).Count -ne 0){
                throw 'An Agent is still running; cannot safely restore installed Agent.'
            }
            & $startAgent $installedCli
            Write-Host '[test] Installed Agent restored: RUNNING'
        } catch {Write-Warning "Installed Agent restoration needs attention: $($_.Exception.Message)"}
    }
    try {
        $after=Get-RunValue
        if($after.Exists -ne $realRunBefore.Exists -or $after.Value -ne $realRunBefore.Value){
            Write-Warning 'REAL HKCU Run NoNapp entry differs from initial snapshot; inspect manually.'
        }
        if($installedCliHash -and $installedCliHash -ne (Get-FileHash -LiteralPath $installedCli -Algorithm SHA256).Hash){
            Write-Warning 'Installed CLI hash changed unexpectedly.'
        }
        if($installedAgentHash -and $installedAgentHash -ne (Get-FileHash -LiteralPath $installedAgent -Algorithm SHA256).Hash){
            Write-Warning 'Installed Agent hash changed unexpectedly.'
        }
    } catch {Write-Warning "Post-test verification failed: $($_.Exception.Message)"}
    if($finished -and @(Get-Process -Name 'NoNapp.Agent' -ErrorAction SilentlyContinue|Where-Object {
        $_.Path -and [string]::Equals([IO.Path]::GetFullPath($_.Path),[IO.Path]::GetFullPath($tempAgent),[StringComparison]::OrdinalIgnoreCase)
    }).Count -eq 0){
        Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
        $clean=$true
    } else {Write-Warning "Test incomplete or temporary Agent still present; preserve diagnostic files: $temp"}
    Write-Host '[test] Temporary test cleanup and agent restoration attempted.'
}
if($finished -and $clean){
    Write-Host 'PASS: real Agent/CLI temporary install, upgrade and rollback without installed file/registry edits'
}
