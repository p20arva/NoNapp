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
    Write-Host 'Opening disposable PowerShell -NoProfile with the experimental hook.'
    Write-Host 'Inside: run Start-Sleep -Seconds 40; check elevated powercfg /requests during execution and at the next idle prompt.'
    Write-Host 'Type exit to close test shell and automatically restore the prior agent.'
    & $shell -NoLogo -NoProfile -NoExit -Command $load
}
finally {
    if ($localStarted) {
        try { & $cli stop | Out-Host } catch { Write-Warning 'Could not stop feature agent.' }
    }
    if ($restoring) {
        Write-Host 'Restoring previously active installed agent...'
        & $installed start | Out-Host
        if ($LASTEXITCODE -ne 0) { Write-Warning 'Please inspect installed agent with doctor.' }
    }
}
