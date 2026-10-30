#Requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })]
    [string]$ClinkExe,
    [ValidateRange(1, 2)][int]$Sessions = 1
)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$agent = Join-Path $root 'src/NoNapp.Agent/bin/Release/net10.0-windows/NoNapp.Agent.exe'
$cli = Join-Path $root 'src/NoNapp.Cli/bin/Release/net10.0-windows/NoNapp.Cli.exe'
$adapterDir = Join-Path $root 'integrations/clink'
$installed = Join-Path $env:LOCALAPPDATA 'Programs/NoNapp/NoNapp.Cli.exe'
foreach ($path in @($agent, $cli, (Join-Path $adapterDir 'nonapp.lua'))) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Missing: $path. Build the branch Release projects first." }
}
$clink = (Resolve-Path -LiteralPath $ClinkExe).Path
if ((Split-Path $clink -Leaf) -notmatch '^clink_(x64|x86)\.exe$') {
    throw 'Supply the portable clink_x64.exe or clink_x86.exe, not the setup installer.'
}
# Test-only environment lives in this launching session. It is restored even
# if the test fails. Neither HKCU\Command Processor\AutoRun nor PATH is changed.
$tempRoot = Join-Path $env:TEMP ("NoNapp-CMD-" + [guid]::NewGuid().ToString('N'))
# Each CMD receives an independent profile to avoid concurrent Clink state writes.
# There is exactly one shared feature agent for all requested sessions.
$testWindows = New-Object 'System.Collections.Generic.List[System.Diagnostics.Process]'
$previousAgent = $false
$featureAgentStarted = $false
$oldCli = [Environment]::GetEnvironmentVariable('NONAPP_CLI_PATH', 'Process')
$oldTrace = [Environment]::GetEnvironmentVariable('NONAPP_CLINK_TRACE', 'Process')
$oldNoAutorun = [Environment]::GetEnvironmentVariable('CLINK_NOAUTORUN', 'Process')
$oldClinkPath = [Environment]::GetEnvironmentVariable('CLINK_PATH', 'Process')
try {
    New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null
    if (Test-Path -LiteralPath $installed) {
        $oldStatus = (& $installed status | Out-String).Trim()
        if ($LASTEXITCODE -ne 0) { throw 'Installed NoNapp CLI status failed.' }
        if ($oldStatus -eq 'Agent: RUNNING') {
            $previousAgent = $true
            & $installed stop | Out-Host
            if ($LASTEXITCODE -ne 0) { throw 'Installed agent did not stop; aborting isolated CMD test.' }
        }
    }
    $process = Start-Process -FilePath $agent -WorkingDirectory (Split-Path $agent) -PassThru
    if (-not $process) { throw 'Could not launch feature agent.' }
    $featureAgentStarted = $true
    $ready = $false
    for ($n = 0; $n -lt 40; $n++) {
        $state = (& $cli status | Out-String).Trim()
        if ($state -eq 'Agent: RUNNING') { $ready = $true; break }
        if ($process.HasExited) { break }
        Start-Sleep -Milliseconds 150
    }
    if (-not $ready) { throw 'Feature agent not ready.' }

    [Environment]::SetEnvironmentVariable('NONAPP_CLI_PATH', $cli, 'Process')
    [Environment]::SetEnvironmentVariable('NONAPP_CLINK_TRACE', '1', 'Process')
    [Environment]::SetEnvironmentVariable('CLINK_NOAUTORUN', '1', 'Process')
    [Environment]::SetEnvironmentVariable('CLINK_PATH', $adapterDir, 'Process')
    # Escape potentially unsafe cmd.exe expansion characters in all paths.
    foreach ($p in @($clink, $adapterDir, $tempRoot)) {
        if ($p.Contains('"') -or $p.Contains('%') -or $p.Contains('!')) {
            throw 'Test paths containing double quotes, percent or exclamation marks are unsupported.'
        }
    }
    Write-Host "[test] Opening $Sessions isolated CMD session(s) with portable Clink."
    Write-Host '[test] Each window must show [NoNapp test] Clink hook active.'
    for ($session = 1; $session -le $Sessions; $session++) {
        $sessionProfile = Join-Path $tempRoot ("clink-profile-$session")
        $launcher = Join-Path $tempRoot ("launch-$session.cmd")
        New-Item -ItemType Directory -Path $sessionProfile -Force | Out-Null
        @(
            '@echo off'
            ('"' + $clink + '" inject --scripts "' + $adapterDir + '" --profile "' + $sessionProfile + '"')
            'if errorlevel 1 echo [NoNapp test] Clink injection failed.'
            ("echo [NoNapp test] Session $session of $Sessions")
            'echo [NoNapp test] Type exit after testing to close this temporary CMD.'
        ) | Set-Content -LiteralPath $launcher -Encoding ASCII
        $cmd = Start-Process -FilePath "$env:WINDIR\System32\cmd.exe" -ArgumentList ('/D /K ""' + $launcher + '""') -WorkingDirectory $root -PassThru
        if (-not $cmd) { throw "Could not open temporary CMD session $session." }
        $testWindows.Add($cmd)
        Write-Host "[test] CMD session $session opened (PID $($cmd.Id))."
    }
    if ($Sessions -eq 2) {
        Write-Host '[test] Start timeout /t 120 /nobreak in CMD 1, then promptly timeout /t 45 /nobreak in CMD 2.'
        Write-Host '[test] During both: SYSTEM held. After CMD 2 finishes: SYSTEM still held by CMD 1.'
        Write-Host '[test] After CMD 1 finishes and both CMDs are idle: SYSTEM None.'
    }
    else {
        Write-Host '[test] Run timeout /t 45 /nobreak; check SYSTEM during and after.'
    }
    Write-Host '[test] Close ALL temporary CMD windows with exit to restore the installed agent.'
    try {
        foreach ($cmd in $testWindows) {
            $cmd.WaitForExit()
            Write-Host "[test] Temporary CMD PID $($cmd.Id) closed."
        }
    }
    finally {
        foreach ($cmd in $testWindows) { $cmd.Dispose() }
    }
}
finally {
    if ($featureAgentStarted) {
        try { & $cli stop | Out-Host } catch { Write-Warning 'Feature agent could not be stopped.' }
    }
    if ($previousAgent) {
        Write-Host '[test] Restoring installed agent.'
        $restore = Start-Process -FilePath $installed -ArgumentList 'start' -WorkingDirectory (Split-Path $installed) -PassThru
        if ($restore) { $restore.Dispose() }
        $confirmed = $false
        for ($i=0;$i -lt 40;$i++) {
            if ((& $installed status | Out-String).Trim() -eq 'Agent: RUNNING') { $confirmed = $true; break }
            Start-Sleep -Milliseconds 150
        }
        if ($confirmed) { Write-Host '[test] Installed agent restored: RUNNING' }
        else { Write-Warning 'Installed agent did not report RUNNING. Check with doctor.' }
    }
    [Environment]::SetEnvironmentVariable('NONAPP_CLI_PATH', $oldCli, 'Process')
    [Environment]::SetEnvironmentVariable('NONAPP_CLINK_TRACE', $oldTrace, 'Process')
    [Environment]::SetEnvironmentVariable('CLINK_NOAUTORUN', $oldNoAutorun, 'Process')
    [Environment]::SetEnvironmentVariable('CLINK_PATH', $oldClinkPath, 'Process')
    Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    Write-Host '[test] Cleanup finished; parent PowerShell should have its prompt.'
}
