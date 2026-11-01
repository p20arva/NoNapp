#Requires -Version 5.1
[CmdletBinding()]
param(
    [ValidateSet('Auto', 'WindowsPowerShell', 'PowerShell7')]
    [string]$Shell = 'Auto',
    [switch]$CustomPrompt
)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$agent = Join-Path $root 'src/NoNapp.Agent/bin/Release/net10.0-windows/NoNapp.Agent.exe'
$cli = Join-Path $root 'src/NoNapp.Cli/bin/Release/net10.0-windows/NoNapp.Cli.exe'
$hook = Join-Path $root 'integrations/powershell/NoNapp.PowerShell.ps1'
$installed = Join-Path $env:LOCALAPPDATA 'Programs/NoNapp/NoNapp.Cli.exe'
foreach ($path in @($agent,$cli,$hook)) { if (-not (Test-Path -LiteralPath $path)) { throw "Missing: $path. Build Release projects first." } }
# Resolve the requested host BEFORE stopping a previously installed agent.
# Explicit host selection allows independently testing Windows PowerShell 5.1
# and PowerShell 7 without installing hooks into either profile.
$ps7 = Get-Command 'pwsh.exe' -ErrorAction SilentlyContinue
$ps51 = Get-Command 'powershell.exe' -ErrorAction SilentlyContinue
switch ($Shell) {
    'PowerShell7' {
        if (-not $ps7) { throw 'PowerShell 7 (pwsh.exe) is not installed or not on PATH.' }
        $shellExe = $ps7.Source
    }
    'WindowsPowerShell' {
        if (-not $ps51) { throw 'Windows PowerShell (powershell.exe) is unavailable.' }
        $shellExe = $ps51.Source
    }
    default {
        if ($ps7) { $shellExe = $ps7.Source }
        elseif ($ps51) { $shellExe = $ps51.Source }
        else { throw 'Neither PowerShell 7 nor Windows PowerShell was found.' }
    }
}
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
    $load = '. ' + "'" + $hook.Replace("'","''") + "'" + ' -CliPath ' + "'" + $cli.Replace("'","''") + "'"
    if ($CustomPrompt) {
        # Define a custom prompt before loading the hook; the adapter must
        # delegate to it instead of replacing its appearance.
        $load = 'function global:prompt { "NoNappCustom> " }; ' + $load
    }
    # A nested native PowerShell (-NoExit through &) can leave the parent
    # console without its prompt after the test exits. Use a separate
    # process/terminal window and wait for only that process, not its tree.
    # EncodedCommand avoids paths with spaces and quote-escaping problems.
    $encodedLoad = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($load))
    Write-Host "[test] Opening a separate disposable PowerShell window (-NoProfile): $shellExe"
    Write-Host '[test] The original window will wait here until the test window closes.'
    Write-Host '[test] In the new window, run Start-Sleep -Seconds 40 and inspect powercfg /requests from an elevated shell.'
    if ($CustomPrompt) { Write-Host '[test] Custom prompt should display NoNappCustom> after loading the hook.' }
    Write-Host '[test] Nested check: run $host.EnterNestedPrompt(); check SYSTEM held; type exit to leave nested prompt; check SYSTEM None.'
    Write-Host '[test] Type exit in the NEW test window to trigger agent restoration.'
    $testShell = Start-Process -FilePath $shellExe -ArgumentList @(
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
