#Requires -Version 5.1
[CmdletBinding()]
param(
    [ValidateSet('Auto', 'WindowsPowerShell', 'PowerShell7')]
    [string]$Shell = 'Auto'
)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$agent = Join-Path $root 'src/NoNapp.Agent/bin/Release/net10.0-windows/NoNapp.Agent.exe'
$cli = Join-Path $root 'src/NoNapp.Cli/bin/Release/net10.0-windows/NoNapp.Cli.exe'
$installed = Join-Path $env:LOCALAPPDATA 'Programs/NoNapp/NoNapp.Cli.exe'
foreach ($path in @($agent, $cli)) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        throw "Missing: $path. Build the feature-branch Agent and CLI in Release first."
    }
}
$ps7 = Get-Command pwsh.exe -ErrorAction SilentlyContinue
$ps51 = Get-Command powershell.exe -ErrorAction SilentlyContinue
switch ($Shell) {
    'PowerShell7' {
        if (-not $ps7) { throw 'PowerShell 7 not found on PATH.' }
        $shellExe = $ps7.Source
    }
    'WindowsPowerShell' {
        if (-not $ps51) { throw 'Windows PowerShell not found on PATH.' }
        $shellExe = $ps51.Source
    }
    default {
        if ($ps7) { $shellExe = $ps7.Source }
        elseif ($ps51) { $shellExe = $ps51.Source }
        else { throw 'No supported PowerShell executable was found.' }
    }
}
if (@(Get-Process -Name 'NoNapp.Agent' -ErrorAction SilentlyContinue).Count -gt 1) {
    throw 'More than one NoNapp.Agent process exists. Stop and inspect before running this isolated test.'
}

function Quote-PS([string]$value) { return "'" + $value.Replace("'", "''") + "'" }
function Start-TestShell([string]$script, [string]$workingDir) {
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($script))
    return Start-Process -FilePath $shellExe -ArgumentList @(
        '-NoLogo', '-NoProfile', '-NonInteractive', '-EncodedCommand', $encoded
    ) -WorkingDirectory $workingDir -WindowStyle Hidden -PassThru
}
function Wait-ForMarker([string]$marker, [System.Diagnostics.Process]$process) {
    for ($attempt = 0; $attempt -lt 100; $attempt++) {
        if (Test-Path -LiteralPath $marker) {
            return (Get-Content -LiteralPath $marker -Raw).Trim()
        }
        if ($process.HasExited) {
            throw "Child PowerShell PID $($process.Id) exited without writing its marker."
        }
        Start-Sleep -Milliseconds 100
    }
    throw "Child PowerShell PID $($process.Id) did not acknowledge within 10 seconds."
}

$tempRoot = Join-Path $env:TEMP ('NoNapp-ShellSecurity-' + [guid]::NewGuid().ToString('N'))
$positiveMarker = Join-Path $tempRoot 'positive-begin.txt'
$previousAgent = $false
$featureStarted = $false
$unrelated = $null
$positive = $null
try {
    New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null

    if (Test-Path -LiteralPath $installed -PathType Leaf) {
        $installedStatus = (& $installed status | Out-String).Trim()
        if ($LASTEXITCODE -ne 0) { throw 'Installed NoNapp status failed. No changes made.' }
        if ($installedStatus -eq 'Agent: RUNNING') {
            $previousAgent = $true
            & $installed stop | Out-Host
            if ($LASTEXITCODE -ne 0) { throw 'Could not stop installed agent.' }
        }
    }

    $feature = Start-Process -FilePath $agent -WorkingDirectory (Split-Path -Parent $agent) -PassThru
    if (-not $feature) { throw 'Failed to start repository-built agent.' }
    $featureStarted = $true
    $ready = $false
    for ($i = 0; $i -lt 40; $i++) {
        $state = (& $cli status | Out-String).Trim()
        if ($state -eq 'Agent: RUNNING') { $ready = $true; break }
        if ($feature.HasExited) { break }
        Start-Sleep -Milliseconds 150
    }
    $feature.Dispose()
    if (-not $ready) { throw 'Repository-built feature agent did not report RUNNING.' }
    Write-Host "[test] Feature agent ready; test host: $shellExe"

    # The target is a real, live and unhooked shell, but NOT an ancestor of the
    # caller's NoNapp CLI. The agent must reject BEGIN and END for this PID.
    $unrelated = Start-TestShell -script 'Start-Sleep -Seconds 600' -workingDir $root
    if (-not $unrelated -or $unrelated.HasExited) {
        throw 'Could not start unrelated PowerShell target.'
    }
    Write-Host "[test] Negative target: independent PowerShell PID $($unrelated.Id)"
    & $cli shell-begin $unrelated.Id 1>$null 2>$null
    $beginCode = $LASTEXITCODE
    & $cli shell-end $unrelated.Id 1>$null 2>$null
    $endCode = $LASTEXITCODE
    if ($beginCode -ne 1 -or $endCode -ne 1) {
        throw "SECURITY FAIL: unrelated PID was not denied (BEGIN=$beginCode, END=$endCode)."
    }
    Write-Host '[PASS] Unrelated live PID rejected for BEGIN and END (exit code 1).'
    Write-Host '[check A] In a separate elevated PowerShell, run: powercfg /requests'
    Write-Host '[check A] No NoNapp.Agent.exe request should be present for this unhooked idle test.'
    [void](Read-Host '[check A] Press Enter after inspecting the idle result')

    # A real CLI launched by its own PowerShell shell must be permitted.
    # The child does not send END: kill it to exercise the 2s process sweeper.
    $quotedCli = Quote-PS $cli
    $quotedMarker = Quote-PS $positiveMarker
    $positiveTemplate = @'
$cli = __CLI__
$marker = __MARKER__
& $cli shell-begin $PID 1>$null 2>$null
$exitCode = $LASTEXITCODE
[IO.File]::WriteAllText($marker, [string]$exitCode)
if ($exitCode -eq 0) { Start-Sleep -Seconds 600 }
'@
    $positiveScript = $positiveTemplate.Replace('__CLI__', $quotedCli).Replace('__MARKER__', $quotedMarker)
    $positive = Start-TestShell -script $positiveScript -workingDir $root
    if (-not $positive) { throw 'Could not start legitimate child PowerShell.' }
    $acceptedCode = Wait-ForMarker -marker $positiveMarker -process $positive
    if ($acceptedCode -ne '0' -or $positive.HasExited) {
        throw "Legitimate child BEGIN not accepted (code=$acceptedCode)."
    }
    Write-Host "[PASS] Legitimate child PID $($positive.Id) accepted its own BEGIN."
    Write-Host '[check B] In elevated PowerShell, run: powercfg /requests'
    Write-Host '[check B] Expect SYSTEM: NoNapp.Agent.exe (the repository build).'
    [void](Read-Host '[check B] Press Enter to forcibly terminate the active child without END')
    if (-not $positive.HasExited) {
        $positive.Kill()
        if (-not $positive.WaitForExit(10000)) { throw 'Could not terminate test child.' }
    }
    Write-Host '[test] Child terminated without shell-end. Waiting for the 2-second agent sweep.'
    Start-Sleep -Seconds 5
    Write-Host '[check C] In elevated PowerShell, run: powercfg /requests'
    Write-Host '[check C] Expect SYSTEM: None (no NoNapp request).'
    [void](Read-Host '[check C] Press Enter after inspecting the post-crash result')
    Write-Host '[PASS] Shell exited abruptly; inspect the elevated snapshots for the release assertion.'
}
finally {
    foreach ($child in @($positive, $unrelated)) {
        if ($null -eq $child) { continue }
        try {
            if (-not $child.HasExited) {
                $child.Kill()
                [void]$child.WaitForExit(10000)
            }
        }
        catch { Write-Warning "Could not terminate temporary shell PID $($child.Id)." }
        finally { $child.Dispose() }
    }
    if ($featureStarted) {
        try { & $cli stop | Out-Host }
        catch { Write-Warning 'Could not stop repository-built agent.' }
    }
    if ($previousAgent) {
        Write-Host '[test] Restoring previously running installed agent.'
        try {
            $restore = Start-Process -FilePath $installed -ArgumentList 'start' -WorkingDirectory (Split-Path -Parent $installed) -PassThru
            if ($restore) { $restore.Dispose() }
            $restored = $false
            for ($i = 0; $i -lt 40; $i++) {
                if ((& $installed status | Out-String).Trim() -eq 'Agent: RUNNING') {
                    $restored = $true
                    break
                }
                Start-Sleep -Milliseconds 150
            }
            if ($restored) { Write-Host '[test] Installed agent restored: RUNNING' }
            else { Write-Warning 'Installed agent was not verified RUNNING; inspect with doctor.' }
        }
        catch { Write-Warning "Failed to restore installed agent: $($_.Exception.Message)" }
    }
    Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    Write-Host '[test] Isolated security test finished; parent PowerShell prompt should return.'
}
