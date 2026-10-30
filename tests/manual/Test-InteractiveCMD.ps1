#Requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })]
    [string]$ClinkExe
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
$profile = Join-Path $tempRoot 'clink-profile'
$launcher = Join-Path $tempRoot 'launch.cmd'
$previousAgent = $false
$featureAgentStarted = $false
$oldCli = [Environment]::GetEnvironmentVariable('NONAPP_CLI_PATH', 'Process')
$oldTrace = [Environment]::GetEnvironmentVariable('NONAPP_CLINK_TRACE', 'Process')
$oldNoAutorun = [Environment]::GetEnvironmentVariable('CLINK_NOAUTORUN', 'Process')
$oldClinkPath = [Environment]::GetEnvironmentVariable('CLINK_PATH', 'Process')
try {
    New-Item -ItemType Directory -Path $profile -Force | Out-Null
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
    # Escape percent signs so cmd.exe does not expand path components.
    foreach ($p in @($clink,$adapterDir,$profile,$launcher)) {
        if ($p.Contains('"') -or $p.Contains('%') -or $p.Contains('!')) {
            throw 'Test paths containing double quotes, percent or exclamation marks are unsupported.'
        }
    }
    @(
        '@echo off'
        ('"' + $clink + '" inject --scripts "' + $adapterDir + '" --profile "' + $profile + '"')
        'if errorlevel 1 echo [NoNapp test] Clink injection failed.'
        'echo [NoNapp test] Run: timeout /t 45 /nobreak'
        'echo [NoNapp test] Then type exit to close this temporary CMD.'
    ) | Set-Content -LiteralPath $launcher -Encoding ASCII

    Write-Host '[test] Opening a temporary CMD /D session with portable Clink; no autorun or PATH changes.'
    Write-Host '[test] On first prompt look for [NoNapp test] Clink hook active.'
    Write-Host '[test] Use elevated PowerShell powercfg /requests during and after timeout /t 45 /nobreak.'
    $cmd = Start-Process -FilePath "$env:WINDIR\System32\cmd.exe" -ArgumentList ('/D /K ""' + $launcher + '""') -WorkingDirectory $root -PassThru
    if (-not $cmd) { throw 'Could not open temporary CMD.' }
    try {
        $cmd.WaitForExit()
        Write-Host '[test] Temporary CMD closed.'
    } finally { $cmd.Dispose() }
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
