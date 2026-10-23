#Requires -Version 5.1
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$agent = Join-Path $root 'src/NoNapp.Agent/bin/Release/net10.0-windows/NoNapp.Agent.exe'
$cli = Join-Path $root 'src/NoNapp.Cli/bin/Release/net10.0-windows/NoNapp.Cli.exe'
$hook = Join-Path $root 'integrations/powershell/NoNapp.PowerShell.ps1'
$installed = Join-Path $env:LOCALAPPDATA 'Programs/NoNapp/NoNapp.Cli.exe'
foreach ($path in @($agent,$cli,$hook)) { if (-not (Test-Path -LiteralPath $path)) { throw "Missing: $path. Build Release projects first." } }
$restoring = $false
$localStarted = $false
try {
    if (Test-Path -LiteralPath $installed) {
        $status = (& $installed status | Out-String).Trim()
        if ($LASTEXITCODE -ne 0) { throw "Installed agent status failed" }
        if ($status -eq 'Agent: RUNNING') {
            $restoring = $true
            & $installed stop | Out-Host
            if ($LASTEXITCODE -ne 0) { throw 'Could not stop installed agent' }
        }
    }
    $testAgent = Start-Process -FilePath $agent -WorkingDirectory (Split-Path $agent) -PassThru
    $localStarted = $true
    $ready = $false
    for ($i=0; $i -lt 40; $i++) {
        $state = (& $cli status | Out-String).Trim()
        if ($state -eq 'Agent: RUNNING') { $ready = $true; break }
        if ($testAgent.HasExited) { break }
        Start-Sleep -Milliseconds 150
    }
    if (-not $ready) { throw 'Feature agent not ready' }
    $ps7 = Get-Command pwsh.exe -ErrorAction SilentlyContinue
    $shell = if ($ps7) { $ps7.Source } else { (Get-Command powershell.exe -ErrorAction Stop).Source }
    $load = '. ' + "'" + $hook.Replace("'","''") + "'" + ' -CliPath ' + "'" + $cli.Replace("'","''") + "'"
    # A nested native PowerShell (-NoExit through &) can leave the parent
    # console without its prompt after the test exits. Use a separate
    # process/terminal window and wait for only that process, not its tree.
    # EncodedCommand avoids paths with spaces and quote-escaping problems.
    $encodedLoad = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($load))
    Write-Host '[test] Opening a separate disposable PowerShell window (-NoProfile).'
    Write-Host '[test] The original window will wait here until the test window closes.'
    Write-Host '[test] In the new window, run Start-Sleep -Seconds 40 and inspect powercfg /requests from an elevated shell.'
    Write-Host '[test] Type exit in the NEW test window to trigger agent restoration.'
    $testShell = Start-Process -FilePath $shell -ArgumentList @(
        '-NoLogo', '-NoProfile', '-NoExit', '-EncodedCommand', $encodedLoad
    ) -WorkingDirectory $root -PassThru
    if ($null -eq $testShell) { throw 'Could not launch disposable PowerShell window.' }
    try {
        $testShell.WaitForExit()
        Write-Host '[test] Disposable shell closed.'
    }
    finally {
        $testShell.Dispose()
    }
}
finally {
    if ($localStarted) {
        try { & $cli stop | Out-Host } catch { Write-Warning 'Could not stop feature agent.' }
    }
    if ($restoring) {
        Write-Host 'Restoring previously active installed agent...'
        # Do NOT pipe a CLI "start" invocation to Out-Host. The CLI launches
        # a persistent child process; on Windows PowerShell the child can
        # inherit a native pipeline's output handles and prevent pipeline EOF.
        # Launch the short-lived CLI independently, do not use -Wait, and
        # check readiness using the status command.
        try {
            $restoreCli = Start-Process -FilePath $installed -ArgumentList 'start' -WorkingDirectory (Split-Path -Parent $installed) -PassThru
            if ($null -eq $restoreCli) { throw 'Installed NoNapp CLI could not launch.' }
            try {
                $restored = $false
                for ($attempt = 0; $attempt -lt 40; $attempt++) {
                    $status = (& $installed status | Out-String).Trim()
                    if ($status -eq 'Agent: RUNNING') {
                        $restored = $true
                        break
                    }
                    if ($restoreCli.HasExited -and $restoreCli.ExitCode -ne 0) { break }
                    Start-Sleep -Milliseconds 150
                }
                if ($restored) {
                    Write-Host 'Agent restored: RUNNING'
                }
                else {
                    Write-Warning 'Installed agent did not report RUNNING. Inspect it with NoNapp.Cli.exe doctor.'
                }
            }
            finally {
                $restoreCli.Dispose()
            }
        }
        catch {
            Write-Warning "Agent restoration failed: $($_.Exception.Message)"
        }
    }
    Write-Host '[test] Launcher cleanup finished. The original PowerShell prompt should return.'
}
