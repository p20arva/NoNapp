#Requires -Version 5.1
[CmdletBinding()]
param(
    [switch]$AllowAgentInterruption,
    [switch]$TestCheckpointRecovery,
    [switch]$TestIsolatedUninstall,
    [switch]$TestProductionRecoveryApply
)
$ErrorActionPreference = 'Stop'
if ($TestProductionRecoveryApply -and -not $TestCheckpointRecovery) {
    throw '-TestProductionRecoveryApply requires -TestCheckpointRecovery.'
}
# Explicit opt-in: this live exercise must temporarily stop any installed
# NoNapp Agent. Neither installed files nor HKCU startup entries are edited.
if (-not $AllowAgentInterruption) {
    throw 'This test temporarily stops/restarts the installed Agent. Re-run with -AllowAgentInterruption only when no tasks are running.'
}
$repo=(Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
. (Join-Path $repo 'installer/NoNapp.InstallTransaction.ps1')
. (Join-Path $repo 'installer/NoNapp.RecoveryCheckpoint.ps1')
. (Join-Path $repo 'installer/NoNapp.RecoveryIntegration.ps1')
if ($TestProductionRecoveryApply) {
    . (Join-Path $repo 'installer/NoNapp.RecoveryProduction.ps1')
}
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
$versionBackup=Join-Path $temp 'backup-intermediate-version'
$recoveryRoot=Join-Path $temp 'recovery'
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
    if($TestCheckpointRecovery){
        # The installed Agent has already been stopped and its on-disk files
        # remain untouched. Use its real binaries as an alternate VERSION in
        # the disposable installation, then restore the feature binaries.
        if(-not [IO.File]::Exists($installedAgent) -or -not [IO.File]::Exists($installedCli)){
            throw 'Real checkpoint test requires the original installed Agent/CLI pair.'
        }
        $originalRunPresent=$script:runExists
        $originalRunValue=$script:runValue
        $checkpoint=New-NoNappRecoveryCheckpoint -InstallDir $isolated -RecoveryRoot $recoveryRoot -ReadRunEntry $readRun -IsRunning $isRunning
        $checkpointInfo=Test-NoNappRecoveryCheckpoint -Checkpoint $checkpoint -InstallDir $isolated
        if(-not [bool]$checkpointInfo.AgentRunning -or [bool]$checkpointInfo.RunExists -ne [bool]$originalRunPresent){
            throw 'Real checkpoint did not record the original running/startup state.'
        }
        $featureAgentHash=(Get-FileHash -LiteralPath $tempAgent -Algorithm SHA256).Hash
        $featureCliHash=(Get-FileHash -LiteralPath $tempCli -Algorithm SHA256).Hash
        $otherAgentHash=(Get-FileHash -LiteralPath $installedAgent -Algorithm SHA256).Hash
        $otherCliHash=(Get-FileHash -LiteralPath $installedCli -Algorithm SHA256).Hash
        if($featureAgentHash -eq $otherAgentHash -and $featureCliHash -eq $otherCliHash){
            throw 'Checkpoint round-trip needs two different actual binary versions. Installed and published versions have identical hashes.'
        }
        $previousArgs=$baseArgs.Clone()
        $previousArgs.BackupDir=$versionBackup
        $previousArgs.NewAgent=$installedAgent
        $previousArgs.NewCli=$installedCli
        Invoke-NoNappInstallTransaction @previousArgs | Out-Host
        Assert-IsolatedAgent
        if((Get-FileHash -LiteralPath $tempAgent -Algorithm SHA256).Hash -ne $otherAgentHash -or
           (Get-FileHash -LiteralPath $tempCli -Algorithm SHA256).Hash -ne $otherCliHash){
            throw 'Intermediate actual binary version was not deployed in the isolated installation.'
        }
        Write-Host '[PASS] Intermediate version: installed original binaries run from isolated directory.'
        # Exercise exact consent and real-Agent recovery with temporary paths.
        $getAgentProcesses={
            Get-Process -Name 'NoNapp.Agent' -ErrorAction SilentlyContinue |
                ForEach-Object {[pscustomobject]@{Path=$_.Path}}
        }
        $getAgentStatus={
            param($exe)
            $out=(& $exe status | Out-String).Trim()
            if($LASTEXITCODE -ne 0){throw 'Isolated CLI status failed.'}
            return $out
        }
        $recoveryArgs=@{
            CheckpointId=(Split-Path $checkpoint -Leaf).Substring(11)
            RecoveryRoot=$recoveryRoot
            InstallDir=$isolated
            HookStateRoot=(Join-Path $temp 'hooks')
            ReadRunEntry=$readRun
            WriteRunEntry=$writeRun
            GetAgentProcesses=$getAgentProcesses
            GetAgentStatus=$getAgentStatus
            IsRunning=$isRunning
            StopAgent=$stopAgent
            StartAgent=$startAgent
        }
        if($TestProductionRecoveryApply){
            # Apply production admission to the isolated REAL executable pair.
            # The callbacks observe only the disposable install; no real
            # PowerShell/Clink profiles or HKCU Run values are changed.
            $recoveryArgs.GetPotentialBusyProcesses={return @()}
            $recoveryArgs.GetUnexpectedHookEvidence={return @()}
        }
        $recoveryCommand=if($TestProductionRecoveryApply){'Invoke-NoNappProductionRecovery'}else{'Invoke-NoNappRecoveryWithConsent'}
        $beforeRefusalAgentHash=(Get-FileHash -LiteralPath $tempAgent -Algorithm SHA256).Hash
        $beforeRefusalCliHash=(Get-FileHash -LiteralPath $tempCli -Algorithm SHA256).Hash
        $beforeRefusalCheckpointCount=@(Get-ChildItem -LiteralPath $recoveryRoot -Directory -Filter 'checkpoint-*').Count
        $blocked=$false
        try {
            & $recoveryCommand @recoveryArgs -Confirmation ('RESTORE '+$recoveryArgs.CheckpointId) | Out-Null
        } catch {$blocked=$true}
        if(-not $blocked){throw 'Consent gate accepted missing Agent interruption permission.'}
        $blocked=$false
        try {
            & $recoveryCommand @recoveryArgs -AllowAgentInterruption -Confirmation 'INVALID' | Out-Null
        } catch {$blocked=$true}
        if(-not $blocked){throw 'Consent gate accepted wrong checkpoint confirmation.'}
        if((Get-FileHash -LiteralPath $tempAgent -Algorithm SHA256).Hash -ne $beforeRefusalAgentHash -or
           (Get-FileHash -LiteralPath $tempCli -Algorithm SHA256).Hash -ne $beforeRefusalCliHash -or
           @(Get-ChildItem -LiteralPath $recoveryRoot -Directory -Filter 'checkpoint-*').Count -ne $beforeRefusalCheckpointCount){
            throw 'Refused recovery changed isolated binaries or checkpoint inventory.'
        }
        Write-Host '[PASS] Real-binary consent refusal: temporary version and checkpoints unchanged.'
        if($TestProductionRecoveryApply){
            # A RUNNING isolated Agent must be refused without creating a
            # current-version safety checkpoint or changing any binaries.
            $blocked=$false
            $reason=''
            try {
                Invoke-NoNappProductionRecovery @recoveryArgs -AllowAgentInterruption -Confirmation ('RESTORE '+$recoveryArgs.CheckpointId) | Out-Null
            } catch { $blocked=$true; $reason=$_.Exception.Message }
            if(-not $blocked -or $reason -notmatch 'stop the installed Agent'){
                throw "Production recovery failed to reject a RUNNING temporary Agent: $reason"
            }
            if(@(Get-ChildItem -LiteralPath $recoveryRoot -Directory -Filter 'checkpoint-*').Count -ne $beforeRefusalCheckpointCount -or
               (Get-FileHash -LiteralPath $tempAgent -Algorithm SHA256).Hash -ne $beforeRefusalAgentHash -or
               (Get-FileHash -LiteralPath $tempCli -Algorithm SHA256).Hash -ne $beforeRefusalCliHash){
                throw 'Running-Agent admission unexpectedly mutated temporary state.'
            }
            Write-Host '[PASS] Production recovery rejected RUNNING real Agent before checkpoint or mutation.'
            & $stopAgent $tempCli
            if(@(Get-Process -Name 'NoNapp.Agent' -ErrorAction SilentlyContinue).Count -ne 0 -or
               (& $isRunning $tempCli)){
                throw 'Temporary real Agent did not fully STOP before production recovery.'
            }
            Write-Host '[PASS] Temporary real Agent STOPPED before production Apply.'
        }
        $consentResult= & $recoveryCommand @recoveryArgs -AllowAgentInterruption -Confirmation ('RESTORE '+$recoveryArgs.CheckpointId)
        if(-not $consentResult.PreviousVersionSafetyCheckpoint -or
           -not [IO.Directory]::Exists($consentResult.PreviousVersionSafetyCheckpoint)){
            throw 'Consent-gated real-binary recovery did not retain a safety checkpoint.'
        }
        $safety=Test-NoNappRecoveryCheckpoint -Checkpoint $consentResult.PreviousVersionSafetyCheckpoint -InstallDir $isolated
        if($safety.AgentHash -ne $otherAgentHash -or $safety.CliHash -ne $otherCliHash){
            throw 'Recovery safety checkpoint does not match intermediate real-binary version.'
        }
        Write-Host '[PASS] Real-binary consent-gated recovery retained previous-version safety checkpoint.'
        if($TestProductionRecoveryApply -and $safety.AgentRunning){
            throw 'Production recovery safety checkpoint must record temporary Agent STOPPED.'
        }
        Assert-IsolatedAgent
        if((Get-FileHash -LiteralPath $tempAgent -Algorithm SHA256).Hash -ne $featureAgentHash -or
           (Get-FileHash -LiteralPath $tempCli -Algorithm SHA256).Hash -ne $featureCliHash){
            throw 'Post-success recovery did not restore checkpoint binary hashes.'
        }
        if($script:runExists -ne $originalRunPresent -or $script:runValue -ne $originalRunValue){
            throw 'Post-success recovery did not restore simulated login startup.'
        }
        if(-not [IO.Directory]::Exists($checkpoint)){
            throw 'Durable checkpoint disappeared after successful recovery.'
        }
        Write-Host '[PASS] Real checkpoint restored the original feature binaries and running/startup state.'
        if($TestProductionRecoveryApply){
            Write-Host '[PASS] Production admission + Apply: real temporary executables restored, Agent RUNNING, safety checkpoint retained.'
        }
    }
    if($TestIsolatedUninstall){
        # Run the production-shared transaction on REAL published executables
        # from a disposable folder. No real uninstall script is invoked.
        . (Join-Path $repo 'installer/NoNapp.UninstallTransaction.ps1')
        Assert-IsolatedAgent
        if(-not [IO.File]::Exists($tempCli) -or -not [IO.File]::Exists($tempAgent)){
            throw 'Isolated executables missing before uninstall.'
        }
        $getIsolatedProcesses={
            Get-Process -Name 'NoNapp.Agent' -ErrorAction SilentlyContinue |
                ForEach-Object {[pscustomobject]@{Path=$_.Path}}
        }
        $clearSimulatedStartup={
            $script:runExists=$false
            $script:runValue=''
        }
        $removeArgs=@{
            InstallDir=$isolated;HookStateRoot=(Join-Path $temp 'hooks');
            StopAgent=$stopAgent;GetAgentProcesses=$getIsolatedProcesses;
            RemoveRunEntry=$clearSimulatedStartup
        }
        Invoke-NoNappUninstallTransaction @removeArgs
        if([IO.File]::Exists($tempAgent) -or [IO.File]::Exists($tempCli) -or
           [IO.Directory]::Exists($isolated) -or $script:runExists -or
           @(Get-Process -Name 'NoNapp.Agent' -ErrorAction SilentlyContinue).Count -ne 0){
            throw 'Real-binary isolated uninstall did not clean temporary installation.'
        }
        Write-Host '[PASS] Real-binary isolated uninstall removed temporary Agent/CLI and simulated startup.'
    }
    $finished=$true
} finally {
    # A successful transaction is not a successful test until its cleanup,
    # initial Agent state, installed file hashes and real Run entry are proven.
    $cleanupErrors=New-Object 'System.Collections.Generic.List[string]'
    if($tempAgentMayRun){
        try {
            $running=@(Get-Process -Name 'NoNapp.Agent' -ErrorAction SilentlyContinue)
            if($running.Count -eq 1 -and $running[0].Path -and
                [string]::Equals([IO.Path]::GetFullPath($running[0].Path),[IO.Path]::GetFullPath($tempAgent),[StringComparison]::OrdinalIgnoreCase)) {
                if(-not [IO.File]::Exists($tempCli)){throw 'Temporary CLI missing; cannot stop isolated Agent.'}
                & $stopAgent $tempCli
            }
        } catch {
            [void]$cleanupErrors.Add("Stop isolated Agent: $($_.Exception.Message)")
        }
    }
    $remaining=@(Get-Process -Name 'NoNapp.Agent' -ErrorAction SilentlyContinue)
    if($remaining.Count -gt 0){
        foreach($runningAgent in $remaining){
            if(-not $runningAgent.Path) {
                [void]$cleanupErrors.Add("Unable to identify remaining Agent PID $($runningAgent.Id).")
            } elseif([string]::Equals([IO.Path]::GetFullPath($runningAgent.Path),[IO.Path]::GetFullPath($tempAgent),[StringComparison]::OrdinalIgnoreCase)){
                [void]$cleanupErrors.Add("Temporary Agent PID $($runningAgent.Id) is still running.")
            }
        }
    }
    if($previousStopped){
        try {
            if(@(Get-Process -Name 'NoNapp.Agent' -ErrorAction SilentlyContinue).Count -ne 0){
                throw 'An Agent is still running; cannot safely restore installed Agent.'
            }
            & $startAgent $installedCli
            Write-Host '[test] Installed Agent restored: RUNNING'
        } catch {
            [void]$cleanupErrors.Add("Installed Agent restoration: $($_.Exception.Message)")
        }
    }
    # The real Registry and installed executables must match their original
    # snapshots; simulated Run callbacks never write the real Registry.
    try {
        $after=Get-RunValue
        if($after.Exists -ne $realRunBefore.Exists -or $after.Value -ne $realRunBefore.Value){
            throw 'Real HKCU Run NoNapp entry differs from initial snapshot.'
        }
        if($installedCliHash -and $installedCliHash -ne (Get-FileHash -LiteralPath $installedCli -Algorithm SHA256).Hash){
            throw 'Installed CLI hash changed unexpectedly.'
        }
        if($installedAgentHash -and $installedAgentHash -ne (Get-FileHash -LiteralPath $installedAgent -Algorithm SHA256).Hash){
            throw 'Installed Agent hash changed unexpectedly.'
        }
    } catch {
        [void]$cleanupErrors.Add("Installed files/Registry verification: $($_.Exception.Message)")
    }
    try {
        $agentsAfter=@(Get-Process -Name 'NoNapp.Agent' -ErrorAction SilentlyContinue)
        if($installedRunning){
            if($agentsAfter.Count -ne 1){throw "Expected restored installed Agent; found $($agentsAfter.Count)."}
            $actualPath=$agentsAfter[0].Path
            if(-not $actualPath -or -not [string]::Equals([IO.Path]::GetFullPath($actualPath),[IO.Path]::GetFullPath($installedAgent),[StringComparison]::OrdinalIgnoreCase)){
                throw "Restored Agent process path differs from installed Agent: $actualPath"
            }
            if(-not (& $isRunning $installedCli)){throw 'Installed CLI does not report Agent RUNNING.'}
        } elseif($agentsAfter.Count -ne 0){
            throw 'An Agent is running although no Agent was running before this test.'
        }
    } catch {
        [void]$cleanupErrors.Add("Original running state verification: $($_.Exception.Message)")
    }
    if($cleanupErrors.Count -eq 0 -and $finished){
        Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
        if(Test-Path -LiteralPath $temp){
            [void]$cleanupErrors.Add("Temporary files could not be removed: $temp")
        } else {
            $clean=$true
        }
    }
    if($cleanupErrors.Count -gt 0 -or -not $finished){
        Write-Warning "Test incomplete; preserved temporary diagnostics at $temp"
        foreach($errorText in $cleanupErrors){Write-Warning $errorText}
    } else {
        Write-Host '[PASS] Installed Agent and original files/Registry state verified after cleanup.'
    }
}
if($cleanupErrors.Count -gt 0){
    throw "Real-binary test cleanup/restoration FAILED: $($cleanupErrors -join '; '). Diagnostics: $temp"
}
if($finished -and $clean){
    Write-Host 'PASS: real Agent/CLI temporary install, upgrade and rollback without installed file/registry edits'
}
