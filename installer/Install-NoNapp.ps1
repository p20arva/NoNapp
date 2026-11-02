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
    if ($hadAgent) { Copy-Item -LiteralPath $agent -Destination (Join-Path $backup 'NoNapp.Agent.exe') }
    if ($hadCli) { Copy-Item -LiteralPath $cli -Destination (Join-Path $backup 'NoNapp.Cli.exe') }
    if ($wasRunning) { Invoke-Cli $cli 'stop' }
    if (Test-Running) { throw 'An agent is still running; installation untouched.' }
    $didMutate = $true
    New-Item -ItemType Directory -Path $installDir -Force | Out-Null
    Copy-Item -LiteralPath $newAgent -Destination $agent -Force
    Copy-Item -LiteralPath $newCli -Destination $cli -Force
    if (-not $SkipAutoStart) {
        New-Item -Path $runRegPath -Force | Out-Null
        New-ItemProperty -Path $runRegPath -Name 'NoNapp' -PropertyType String -Value ('"' + $agent + '"') -Force | Out-Null
    }
    Invoke-Cli $cli 'start'
    if ((& $cli status | Out-String).Trim() -ne 'Agent: RUNNING') { throw 'New Agent status did not report RUNNING.' }
    Write-Host "PASS: NoNapp installed and running: $installDir"
    Write-Host 'Shell hooks were not enabled. Existing Clink/PowerShell settings were not changed.'
} catch {
    $cause = $_
    if ($didMutate) {
        $rollbackErrors = New-Object System.Collections.Generic.List[string]
        try {
            if ([IO.File]::Exists($cli)) { Invoke-Cli $cli 'stop' }
            if (Test-Running) { throw 'Agent is still running; cannot safely restore executable files.' }
        } catch { [void]$rollbackErrors.Add("Stop: $($_.Exception.Message)") }
        if (-not (Test-Running)) {
            try { Restore-File 'NoNapp.Agent.exe' $hadAgent; Restore-File 'NoNapp.Cli.exe' $hadCli }
            catch { [void]$rollbackErrors.Add("Restore binaries: $($_.Exception.Message)") }
        }
        try { Restore-RunEntry } catch { [void]$rollbackErrors.Add("Restore login startup: $($_.Exception.Message)") }
        if ($wasRunning -and $hadCli -and -not (Test-Running)) {
            try { Invoke-Cli $cli 'start' } catch { [void]$rollbackErrors.Add("Restart previous agent: $($_.Exception.Message)") }
        }
        if (-not $hadInstallDirectory -and [IO.Directory]::Exists($installDir)) {
            if (@(Get-ChildItem -LiteralPath $installDir -Force).Count -eq 0) { Remove-Item -LiteralPath $installDir -Force }
        }
        if ($rollbackErrors.Count -gt 0) {
            throw "Installation failed: $($cause.Exception.Message). Rollback INCOMPLETE: $($rollbackErrors -join '; '). Temporary backups: $stage"
        }
        Write-Warning 'Deployment failed; previous binaries, login entry and prior running state were restored.'
    } elseif ($wasRunning -and -not (Test-Running) -and $hadCli) {
        # A stop can complete before an exception (e.g. process check); restore it.
        try { Invoke-Cli $cli 'start' } catch { Write-Warning "Could not restart previous agent: $($_.Exception.Message)" }
    }
    throw $cause
} finally {
    # Preserve staged original binaries on an incomplete rollback.
    if (-not ($rollbackErrors -and $rollbackErrors.Count -gt 0)) {
        Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
    }
}
