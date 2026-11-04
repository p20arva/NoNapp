#Requires -Version 5.1
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$agent = Join-Path $root 'src/NoNapp.Agent/bin/Release/net10.0-windows/NoNapp.Agent.exe'
$cli = Join-Path $root 'src/NoNapp.Cli/bin/Release/net10.0-windows/NoNapp.Cli.exe'
$installed = Join-Path $env:LOCALAPPDATA 'Programs/NoNapp/NoNapp.Cli.exe'
foreach ($p in @($agent, $cli)) { if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { throw "Missing: $p. Build Release first." } }
if (@(Get-Process NoNapp.Agent -ErrorAction SilentlyContinue).Count -gt 1) { throw 'Multiple agents found; aborting.' }
$previous = $false
$started = $false
$child = $null
$temp = Join-Path $env:TEMP ('NoNapp-Mixed-' + [guid]::NewGuid().ToString('N'))
$marker = Join-Path $temp 'started.txt'
try {
    New-Item -ItemType Directory -Path $temp -Force | Out-Null
    if (Test-Path $installed) {
        $status = (& $installed status | Out-String).Trim()
        if ($LASTEXITCODE -ne 0) { throw 'Installed CLI status failed.' }
        if ($status -eq 'Agent: RUNNING') {
            $previous = $true
            & $installed stop | Out-Host
            if ($LASTEXITCODE -ne 0) { throw 'Could not stop installed agent.' }
        }
    }
    $a = Start-Process -FilePath $agent -WorkingDirectory (Split-Path $agent) -PassThru
    $started = $true
    $ready = $false
    for ($i=0; $i -lt 40; $i++) {
        if ((& $cli status | Out-String).Trim() -eq 'Agent: RUNNING') { $ready = $true; break }
        if ($a.HasExited) { break }
        Start-Sleep -Milliseconds 150
    }
    $a.Dispose()
    if (-not $ready) { throw 'Feature agent did not start.' }

    # Real -File PowerShell is recognized by ProcessWatcher. It records a marker
    # and stays active until terminated by this test. No shell hook is installed.
    $file = Join-Path $temp 'long-task.ps1'
    '$marker = $args[0]; [IO.File]::WriteAllText($marker, "ready"); Start-Sleep -Seconds 600' |
        Set-Content -LiteralPath $file -Encoding UTF8
    $shellExe = (Get-Command powershell.exe -ErrorAction Stop).Source
    $arguments = '-NoProfile -NonInteractive -File "' + $file + '" "' + $marker + '"'
    $child = Start-Process -FilePath $shellExe -ArgumentList $arguments -WindowStyle Hidden -PassThru
    if (-not $child) { throw 'Could not launch watched PowerShell script.' }
    for ($i=0; $i -lt 80 -and -not (Test-Path $marker); $i++) {
        if ($child.HasExited) { throw 'Watched PowerShell script exited unexpectedly.' }
        Start-Sleep -Milliseconds 100
    }
    if (-not (Test-Path $marker)) { throw 'Watched script did not reach its task.' }
    Start-Sleep -Seconds 4
    Write-Host "[test] ProcessWatcher target: -File PowerShell PID $($child.Id)"
    Write-Host '[A] Verify SYSTEM NoNapp.Agent.exe in elevated powercfg /requests (watcher only).'
    [void](Read-Host '[A] Press Enter after checking')
    Write-Host '[B] Start a short (45+ seconds) independent interactive CMD/PowerShell task?'
    Write-Host 'Instead, this script will now create a legit shell BEGIN for the parent PowerShell PID.'
    & $cli shell-begin $PID 1>$null 2>$null
    if ($LASTEXITCODE -ne 0) { throw "Shell BEGIN was rejected for parent PID $PID." }
    Write-Host '[B] Shell Bridge now holds alongside ProcessWatcher. Check elevated powercfg /requests.'
    [void](Read-Host '[B] Press Enter after checking')
    if (-not $child.HasExited) {
        $child.Kill()
        if (-not $child.WaitForExit(10000)) { throw 'Could not stop watched process.' }
    }
    Start-Sleep -Seconds 5
    Write-Host '[C] ProcessWatcher task ended, Shell Bridge is still active. SYSTEM must remain held.'
    [void](Read-Host '[C] Press Enter after checking elevated powercfg /requests')
    & $cli shell-end $PID 1>$null 2>$null
    if ($LASTEXITCODE -ne 0) { throw "Shell END rejected for parent PID $PID." }
    Start-Sleep -Seconds 2
    Write-Host '[D] Both mechanisms completed. SYSTEM should be None.'
    [void](Read-Host '[D] Press Enter after checking elevated powercfg /requests')
    Write-Host '[test] Finished. A=held, B=held, C=held, D=None expected.'
}
finally {
    if ($child) {
        try { if (-not $child.HasExited) { $child.Kill(); [void]$child.WaitForExit(10000) } }
        catch { Write-Warning 'Could not terminate watched test process.' }
        $child.Dispose()
    }
    if ($started) {
        try { & $cli shell-end $PID 1>$null 2>$null } catch {}
        try { & $cli stop | Out-Host } catch { Write-Warning 'Could not stop feature agent.' }
    }
    if ($previous) {
        Write-Host '[test] Restoring installed agent.'
        $restore = Start-Process -FilePath $installed -ArgumentList 'start' -WorkingDirectory (Split-Path $installed) -PassThru
        if ($restore) { $restore.Dispose() }
        $ok = $false
        for ($i=0; $i -lt 40; $i++) {
            if ((& $installed status | Out-String).Trim() -eq 'Agent: RUNNING') { $ok=$true; break }
            Start-Sleep -Milliseconds 150
        }
        if ($ok) { Write-Host '[test] Installed agent restored: RUNNING' }
        else { Write-Warning 'Installed agent restoration not confirmed.' }
    }
    Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
    Write-Host '[test] Cleanup finished.'
}
