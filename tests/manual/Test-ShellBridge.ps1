#Requires -Version 5.1
[CmdletBinding()]
param(
    [ValidateRange(10, 300)][int]$HoldSeconds = 45,
    [ValidateRange(5, 120)][int]$IdleSeconds = 20
)

# Test the experimental local shell bridge WITHOUT running the installer
# or modifying PowerShell profiles / Clink. Use a standard PowerShell.
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$agent = Join-Path $root 'src/NoNapp.Agent/bin/Release/net10.0-windows/NoNapp.Agent.exe'
$cli = Join-Path $root 'src/NoNapp.Cli/bin/Release/net10.0-windows/NoNapp.Cli.exe'
$installedCli = Join-Path $env:LOCALAPPDATA 'Programs/NoNapp/NoNapp.Cli.exe'
if (-not (Test-Path -LiteralPath $agent) -or -not (Test-Path -LiteralPath $cli)) {
    throw 'Missing Release executables. Build NoNapp.Agent and NoNapp.Cli first.'
}
if ((Get-Process -Name 'NoNapp.Agent' -ErrorAction SilentlyContinue).Count -gt 1) {
    throw 'More than one NoNapp.Agent process detected; aborting isolated test.'
}

$previousAgentRunning = $false
$featureStarted = $false
$beginSent = $false
try {
    if (Test-Path -LiteralPath $installedCli) {
        $status = (& $installedCli status | Out-String).Trim()
        if ($LASTEXITCODE -ne 0) { throw 'Installed CLI status failed.' }
        if ($status -match '^Agent: RUNNING$') {
            $previousAgentRunning = $true
            Write-Host '[isolation] Temporarily stopping installed NoNapp agent.'
            & $installedCli stop
            if ($LASTEXITCODE -ne 0) { throw 'Installed NoNapp agent could not be stopped.' }
        }
    }
    # Avoid replacing the installed agent: run the feature-branch build from
    # the repository. Named single-instance mutex still prevents duplicates.
    $local = Start-Process -FilePath $agent -WorkingDirectory (Split-Path $agent) -PassThru
    if ($null -eq $local) { throw 'Failed to launch the local test agent.' }
    $featureStarted = $true

    $ready = $false
    for ($i = 0; $i -lt 40; $i++) {
        $state = (& $cli status | Out-String).Trim()
        if ($state -eq 'Agent: RUNNING') { $ready = $true; break }
        if ($local.HasExited) { break }
        Start-Sleep -Milliseconds 150
    }
    if (-not $ready) { throw 'Feature agent did not report ready (check local agent error log).' }

    & $cli shell-begin $PID
    if ($LASTEXITCODE -ne 0) { throw 'Shell BEGIN was rejected by the feature agent.' }
    $beginSent = $true
    Write-Host "[A] BEGIN accepted for current PowerShell PID $PID."
    Write-Host "[A] For $HoldSeconds seconds, an ADMIN PowerShell should report SYSTEM: NoNapp.Agent.exe."
    Start-Sleep -Seconds $HoldSeconds

    & $cli shell-end $PID
    if ($LASTEXITCODE -ne 0) { throw 'Shell END was rejected by the feature agent.' }
    $beginSent = $false
    Write-Host "[B] END accepted; for $IdleSeconds seconds, ADMIN powercfg /requests should report no NoNapp SYSTEM request."
    Start-Sleep -Seconds $IdleSeconds
    Write-Host 'Isolated bridge demonstration finished; no profile or installation changes were made.'
}
finally {
    if ($beginSent) {
        try { & $cli shell-end $PID | Out-Null } catch {}
    }
    if ($featureStarted) {
        try { & $cli stop | Out-Host } catch {}
    }
    if ($previousAgentRunning) {
        Write-Host '[isolation] Restoring previously running installed agent.'
        & $installedCli start | Out-Host
        if ($LASTEXITCODE -ne 0) { Write-Warning 'Installed agent failed to restart; use installed CLI doctor/start.' }
    }
}
