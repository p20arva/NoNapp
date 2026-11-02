#Requires -Version 5.1
[CmdletBinding()]
param([switch]$SkipAutoStart, [switch]$ValidateOnly)
$ErrorActionPreference = 'Stop'

# Build both self-contained binaries BEFORE touching a running installation.
# If deployment fails, restore the previous binaries, login entry and agent state.
# Shell hooks are deliberately NOT enabled as a side-effect of installation.
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$installDir = Join-Path $env:LOCALAPPDATA 'Programs\NoNapp'
$cli = Join-Path $installDir 'NoNapp.Cli.exe'
$agent = Join-Path $installDir 'NoNapp.Agent.exe'
$runRegPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$stage = Join-Path $env:TEMP ('NoNapp-install-stage-' + [guid]::NewGuid().ToString('N'))
$publishAgent = Join-Path $stage 'agent'
$publishCli = Join-Path $stage 'cli'
$backup = Join-Path $stage 'backup'
$newAgent = Join-Path $publishAgent 'NoNapp.Agent.exe'
$newCli = Join-Path $publishCli 'NoNapp.Cli.exe'
$wasRunning = $false
$didMutate = $false
$hadAgent = [IO.File]::Exists($agent)
$hadCli = [IO.File]::Exists($cli)
$hadInstallDirectory = [IO.Directory]::Exists($installDir)
$oldRun = $null
$hadRun = $false

function Test-Running {
    return @(Get-Process -Name 'NoNapp.Agent' -ErrorAction SilentlyContinue).Count -gt 0
}
function Invoke-Cli([string]$exe, [string]$command) {
    & $exe $command | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "NoNapp CLI $command failed: exit $LASTEXITCODE" }
}
function Restore-RunEntry {
    if ($hadRun) {
        New-Item -Path $runRegPath -Force | Out-Null
        New-ItemProperty -Path $runRegPath -Name 'NoNapp' -PropertyType String -Value $oldRun -Force | Out-Null
    } elseif (Test-Path -LiteralPath $runRegPath) {
        Remove-ItemProperty -Path $runRegPath -Name 'NoNapp' -ErrorAction SilentlyContinue
    }
}
function Restore-File([string]$name, [bool]$existed) {
    $dest = Join-Path $installDir $name
    if ($existed) {
        $src = Join-Path $backup $name
        if (-not [IO.File]::Exists($src)) { throw "Rollback backup missing: $src" }
        Copy-Item -LiteralPath $src -Destination $dest -Force
    } elseif ([IO.File]::Exists($dest)) {
        Remove-Item -LiteralPath $dest -Force
    }
}

try {
    $shellState = Join-Path $env:LOCALAPPDATA 'NoNapp\ShellHooks'
    if ((Test-Path -LiteralPath $shellState) -and (
        @(Get-ChildItem -LiteralPath $shellState -Filter 'profile-*.json' -File -ErrorAction Stop).Count -gt 0 -or
        [IO.File]::Exists((Join-Path $shellState 'Clink\clink-managed.json'))
    )) {
        throw 'Managed shell hooks are enabled. Disable them explicitly before updating Agent/CLI.'
    }
    if (Test-Path -LiteralPath $runRegPath) {
        $existingRun = Get-ItemProperty -LiteralPath $runRegPath
        if ($existingRun.PSObject.Properties.Name -contains 'NoNapp') {
            $hadRun = $true
            $oldRun = [string]$existingRun.NoNapp
        }
    }
    if ($hadCli) {
        $status = (& $cli status | Out-String).Trim()
        if ($LASTEXITCODE -ne 0) { throw 'Installed NoNapp CLI status failed; no changes made.' }
        $wasRunning = ($status -eq 'Agent: RUNNING')
    } elseif (Test-Running) {
        throw 'An agent is running without an installed CLI; refusing installation.'
    }
    New-Item -ItemType Directory -Path $publishAgent, $publishCli, $backup -Force | Out-Null
    dotnet publish (Join-Path $repoRoot 'src\NoNapp.Agent\NoNapp.Agent.csproj') -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -o $publishAgent
    if ($LASTEXITCODE -ne 0 -or -not [IO.File]::Exists($newAgent)) { throw 'Agent publish failed. Previous installation unchanged.' }
    dotnet publish (Join-Path $repoRoot 'src\NoNapp.Cli\NoNapp.Cli.csproj') -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -o $publishCli
    if ($LASTEXITCODE -ne 0 -or -not [IO.File]::Exists($newCli)) { throw 'CLI publish failed. Previous installation unchanged.' }
    if ($ValidateOnly) {
        Write-Host 'PASS: both self-contained executables published to temporary staging.'
        Write-Host 'Installed binaries, agent state, login startup and shell hooks were not modified.'
        return
    }
    # Recheck the actual installed process, files, startup and hook state
    # immediately before any real upgrade. Do not rely on an earlier manual PASS.
    if ($hadAgent -or $hadCli) {
        . (Join-Path $PSScriptRoot 'NoNapp.UpgradeReadiness.ps1')
        $preflightRun = {
            if (-not (Test-Path -LiteralPath $runRegPath)) { return @{Exists=$false;Value=''} }
            $entry=Get-ItemProperty -LiteralPath $runRegPath
            $present=$entry.PSObject.Properties.Name -contains 'NoNapp'
            return @{Exists=$present;Value=$(if($present){[string]$entry.NoNapp}else{''})}
        }
        $preflightProcesses = {
            Get-Process -Name 'NoNapp.Agent' -ErrorAction SilentlyContinue | ForEach-Object {
                [pscustomobject]@{Path=$_.Path}
            }
        }
        $preflightStatus = {
            param($exe)
            $value=(& $exe status | Out-String).Trim()
            if($LASTEXITCODE -ne 0){throw 'Installed CLI status failed.'}
            return $value
        }
        $ready=Test-NoNappUpgradeReadiness -InstallDir $installDir -HookStateRoot $shellState -ReadRunEntry $preflightRun -GetAgentProcesses $preflightProcesses -GetAgentStatus $preflightStatus
        if(-not $ready.Ready){
            throw ('Upgrade blocked: ' + ($ready.Reasons -join '; '))
        }
        Write-Host '[install] Installed NoNapp readiness rechecked: PASS'
    }
    # Shared transaction is exercised by an isolated fault-injection test harness.
    . (Join-Path $PSScriptRoot 'NoNapp.InstallTransaction.ps1')
    $readRun = {
        $exists = $false
        $value = ''
        if (Test-Path -LiteralPath $runRegPath) {
            $reg = Get-ItemProperty -LiteralPath $runRegPath
            $exists = $reg.PSObject.Properties.Name -contains 'NoNapp'
            if ($exists) { $value = [string]$reg.NoNapp }
        }
        return @{Exists=$exists; Value=$value}
    }
    $writeRun = {
        param([bool]$present,[string]$value)
        if ($present) {
            New-Item -Path $runRegPath -Force | Out-Null
            New-ItemProperty -Path $runRegPath -Name 'NoNapp' -PropertyType String -Value $value -Force | Out-Null
        } elseif (Test-Path -LiteralPath $runRegPath) {
            Remove-ItemProperty -Path $runRegPath -Name 'NoNapp' -ErrorAction SilentlyContinue
        }
    }
    $isRunning = {
        param([string]$cliPath)
        if (-not [IO.File]::Exists($cliPath)) { return $false }
        $status=(& $cliPath status | Out-String).Trim()
        if ($LASTEXITCODE -ne 0) { throw 'Cannot query NoNapp Agent status.' }
        return $status -eq 'Agent: RUNNING'
    }
    $stop = {
        param([string]$cliPath)
        & $cliPath stop | Out-Host
        if ($LASTEXITCODE -ne 0) { throw 'NoNapp Agent stop failed.' }
    }
    $startAgent = {
        param([string]$cliPath)
        # CLI can launch a child inheriting handles; invoke start as a detached
        # process, then poll independently through IsRunning.
        $started=Start-Process -FilePath $cliPath -ArgumentList 'start' -WorkingDirectory (Split-Path -Parent $cliPath) -PassThru
        if ($null -eq $started) { throw 'CLI start failed to launch.' }
        try {
            $ready=$false
            for($attempt=0;$attempt -lt 40;$attempt++) {
                if (& $isRunning $cliPath) {$ready=$true;break}
                if ($started.HasExited -and $started.ExitCode -ne 0) { break }
                Start-Sleep -Milliseconds 150
            }
            if (-not $ready) { throw 'Agent startup not confirmed.' }
        } finally { $started.Dispose() }
    }
    $args = @{
        InstallDir=$installDir
        NewAgent=$newAgent
        NewCli=$newCli
        BackupDir=$backup
        IsRunning=$isRunning
        StopAgent=$stop
        StartAgent=$startAgent
        ReadRunEntry=$readRun
        WriteRunEntry=$writeRun
        ConfigureRun=((-not $SkipAutoStart) -and ((-not $hadAgent -and -not $hadCli) -or $hadRun))
        NewRunValue=('"' + $agent + '"')
    }
    # Create a durable recovery point before modifying the installed binaries.
    # Never delete it after a successful upgrade.
    if ($hadAgent -and $hadCli) {
        . (Join-Path $PSScriptRoot 'NoNapp.RecoveryCheckpoint.ps1')
        $recoveryRoot=Join-Path $env:LOCALAPPDATA 'NoNapp\Recovery'
        $checkpoint=New-NoNappRecoveryCheckpoint -InstallDir $installDir -RecoveryRoot $recoveryRoot -ReadRunEntry $readRun -IsRunning $isRunning
        Write-Host "[install] Previous version checkpoint: $checkpoint"
    }
    Invoke-NoNappInstallTransaction @args | Out-Host
    Write-Host "NoNapp installed: $installDir"
    Write-Host 'PowerShell and Clink hooks were NOT enabled.'
 } catch {
    if ($_.Exception.Message -match 'ROLLBACK INCOMPLETE') {
        $preserveStage=$true
        Write-Warning "Rollback incomplete; backup files retained: $stage"
    }
    throw
} finally {
    if (-not $preserveStage) {
        Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
    }
}
