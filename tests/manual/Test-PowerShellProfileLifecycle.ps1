#Requires -Version 5.1
[CmdletBinding()]
param(
    [ValidateSet('PowerShell7', 'WindowsPowerShell')]
    [string]$Shell = 'PowerShell7'
)
$ErrorActionPreference = 'Stop'

# Test-only: no user profile, registry, startup entry, PATH or power-plan edits.
$root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$manager = Join-Path $root 'integrations/shellhooks/Manage-NoNappPowerShellProfile.ps1'
$cli = Join-Path $root 'src/NoNapp.Cli/bin/Release/net10.0-windows/NoNapp.Cli.exe'
$agent = Join-Path $root 'src/NoNapp.Agent/bin/Release/net10.0-windows/NoNapp.Agent.exe'
$installed = Join-Path $env:LOCALAPPDATA 'Programs/NoNapp/NoNapp.Cli.exe'
foreach ($path in @($manager, $cli, $agent)) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Missing $path; build Release first." }
}
$shellName = if ($Shell -eq 'PowerShell7') { 'pwsh.exe' } else { 'powershell.exe' }
$shellCommand = Get-Command $shellName -ErrorAction Stop
$shellExe = $shellCommand.Source
if (@(Get-Process -Name 'NoNapp.Agent' -ErrorAction SilentlyContinue).Count -gt 1) {
    throw 'More than one NoNapp Agent detected; cannot safely isolate test.'
}
function Quote-PS([string]$value) { return "'" + $value.Replace("'", "''") + "'" }
function Encode-PS([string]$value) {
    return [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($value))
}
function Read-Marker([string]$path, [System.Diagnostics.Process]$child) {
    for ($i = 0; $i -lt 100; $i++) {
        if (Test-Path -LiteralPath $path) {
            return (Get-Content -LiteralPath $path -Raw).Trim()
        }
        if ($child.HasExited) { throw "Temporary shell PID $($child.Id) exited before startup validation." }
        Start-Sleep -Milliseconds 100
    }
    throw "Temporary shell PID $($child.Id) did not report hook state within ten seconds."
}

$temp = Join-Path $env:TEMP ('NoNapp-ProfileLifecycle-' + [guid]::NewGuid().ToString('N'))
$testProfile = Join-Path $temp 'Microsoft.PowerShell_profile.ps1'
$stateRoot = Join-Path $temp 'state'
$activeMarker = Join-Path $temp 'enabled-marker.txt'
$disabledMarker = Join-Path $temp 'disabled-marker.txt'
$previousAgent = $false
$featureStarted = $false
$enabled = $false
$testShell = $null
$probeShell = $null
$completed = $false
try {
    [void][IO.Directory]::CreateDirectory($temp)
    [IO.File]::WriteAllText(
        $testProfile,
        'function global:prompt { "NoNappProfile> " }',
        (New-Object System.Text.UTF8Encoding($false)))
    [byte[]]$original = [IO.File]::ReadAllBytes($testProfile)

    if (Test-Path -LiteralPath $installed -PathType Leaf) {
        $status = (& $installed status | Out-String).Trim()
        if ($LASTEXITCODE -ne 0) { throw 'Installed NoNapp status command failed.' }
        if ($status -eq 'Agent: RUNNING') {
            $previousAgent = $true
            & $installed stop | Out-Host
            if ($LASTEXITCODE -ne 0) { throw 'Could not stop previously running installed agent.' }
        }
    }

    $feature = Start-Process -FilePath $agent -WorkingDirectory (Split-Path -Parent $agent) -PassThru
    if (-not $feature) { throw 'Could not launch feature agent.' }
    $featureStarted = $true
    $ready = $false
    for ($i = 0; $i -lt 40; $i++) {
        $status = (& $cli status | Out-String).Trim()
        if ($status -eq 'Agent: RUNNING') { $ready = $true; break }
        if ($feature.HasExited) { break }
        Start-Sleep -Milliseconds 150
    }
    $feature.Dispose()
    if (-not $ready) { throw 'Feature agent failed to report RUNNING.' }

    & $manager -Shell $Shell -ProfilePath $testProfile -StateRoot $stateRoot -CliPath $cli -Action Enable
    $enabled = $true
    $statusText = (& $manager -Shell $Shell -ProfilePath $testProfile -StateRoot $stateRoot -Action Status | Out-String)
    if ($statusText -notmatch 'ENABLED') { throw 'Managed test profile status was not ENABLED.' }

    # Explicitly source the managed disposable profile in a newly opened
    # ConsoleHost. Never use the actual automatic $PROFILE path.
    $bootTemplate = @'
$ErrorActionPreference = 'Stop'
. __PROFILE__
$active = $global:NoNappShellHooksActive -eq $true
$shown = (& prompt | Out-String).Trim()
if (-not $active -or $shown -ne 'NoNappProfile>') {
    [IO.File]::WriteAllText(__MARKER__, "FAIL: active=$active prompt=$shown")
    throw "Managed profile did not load hook and custom prompt."
}
[IO.File]::WriteAllText(__MARKER__, 'PASS')
Write-Host '[test] Managed temporary profile loaded. NoNappShellHooksActive=True.'
Write-Host '[test] Run Start-Sleep -Seconds 45, checking elevated powercfg /requests during and after.'
Write-Host '[test] Type exit at this test-window prompt when finished.'
'@
    $boot = $bootTemplate.Replace('__PROFILE__', (Quote-PS $testProfile)).
        Replace('__MARKER__', (Quote-PS $activeMarker))
    Write-Host "[test] Opening disposable $Shell ConsoleHost with ENABLED temporary profile."
    $testShell = Start-Process -FilePath $shellExe -ArgumentList @(
        '-NoLogo', '-NoProfile', '-NoExit', '-EncodedCommand', (Encode-PS $boot)
    ) -WorkingDirectory $root -PassThru
    if (-not $testShell) { throw 'Could not open disposable ConsoleHost.' }
    $state = Read-Marker $activeMarker $testShell
    if ($state -ne 'PASS') { throw "Disposable managed profile activation failed: $state" }
    Write-Host '[A] Idle test prompt: elevated SYSTEM should be None.'
    Write-Host '[B] During Start-Sleep -Seconds 45: elevated SYSTEM should show the feature agent.'
    Write-Host '[C] After Start-Sleep completes: elevated SYSTEM should return to None.'
    Write-Host '[test] Close the disposable window using exit to let the launcher disable its profile.'
    $testShell.WaitForExit()
    if ($testShell.ExitCode -ne 0) { throw "Disposable ConsoleHost exit code $($testShell.ExitCode)." }
    Write-Host '[PASS] Enabled temporary profile loaded the hook and preserved the custom prompt.'

    & $manager -Shell $Shell -ProfilePath $testProfile -StateRoot $stateRoot -Action Disable
    $enabled = $false
    [byte[]]$after = [IO.File]::ReadAllBytes($testProfile)
    if ([Convert]::ToBase64String($original) -ne [Convert]::ToBase64String($after)) {
        throw 'Disable did not restore the original temporary profile bytes.'
    }
    $statusText = (& $manager -Shell $Shell -ProfilePath $testProfile -StateRoot $stateRoot -Action Status | Out-String)
    if ($statusText -notmatch 'DISABLED') { throw 'Managed test profile status was not DISABLED.' }

    # Re-load the same temporary profile in a second disposable process.
    # No interactive prompt required for this post-disable verification.
    $offTemplate = @'
$ErrorActionPreference = 'Stop'
. __PROFILE__
$active = $global:NoNappShellHooksActive -eq $true
$shown = (& prompt | Out-String).Trim()
if ($active -or $shown -ne 'NoNappProfile>') {
    [IO.File]::WriteAllText(__MARKER__, "FAIL: active=$active prompt=$shown")
    exit 1
}
[IO.File]::WriteAllText(__MARKER__, 'PASS')
exit 0
'@
    $off = $offTemplate.Replace('__PROFILE__', (Quote-PS $testProfile)).
        Replace('__MARKER__', (Quote-PS $disabledMarker))
    $probeShell = Start-Process -FilePath $shellExe -ArgumentList @(
        '-NoLogo', '-NoProfile', '-NonInteractive', '-EncodedCommand', (Encode-PS $off)
    ) -WorkingDirectory $root -WindowStyle Hidden -PassThru
    if (-not $probeShell) { throw 'Could not open post-disable verification process.' }
    if (-not $probeShell.WaitForExit(15000)) { throw 'Post-disable verification timed out.' }
    if ($probeShell.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $disabledMarker)) {
        throw 'Post-disable process did not confirm the hook was absent.'
    }
    if ((Get-Content -LiteralPath $disabledMarker -Raw).Trim() -ne 'PASS') {
        throw 'Post-disable process detected a loaded hook or modified personal prompt.'
    }
    Write-Host "[PASS] ${Shell}: managed temporary profile Enable, hook load, Disable, and fresh-session unload."
    $completed = $true
}
finally {
    foreach ($child in @($testShell, $probeShell)) {
        if ($null -eq $child) { continue }
        try {
            if (-not $child.HasExited) {
                $child.Kill()
                [void]$child.WaitForExit(10000)
            }
        }
        catch { Write-Warning "Could not stop disposable shell PID $($child.Id)." }
        finally { $child.Dispose() }
    }
    if ($enabled) {
        try { & $manager -Shell $Shell -ProfilePath $testProfile -StateRoot $stateRoot -Action Disable | Out-Host }
        catch { Write-Warning "Could not disable temporary profile; inspect: $testProfile" }
    }
    if ($featureStarted) {
        try { & $cli stop | Out-Host } catch { Write-Warning 'Could not stop feature agent.' }
    }
    if ($previousAgent) {
        Write-Host '[test] Restoring installed agent.'
        try {
            $restore = Start-Process -FilePath $installed -ArgumentList 'start' -WorkingDirectory (Split-Path -Parent $installed) -PassThru
            if ($restore) { $restore.Dispose() }
            $restored = $false
            for ($i = 0; $i -lt 40; $i++) {
                if ((& $installed status | Out-String).Trim() -eq 'Agent: RUNNING') { $restored = $true; break }
                Start-Sleep -Milliseconds 150
            }
            if ($restored) { Write-Host '[test] Installed agent restored: RUNNING' }
            else { Write-Warning 'Installed agent restoration not confirmed; run doctor.' }
        }
        catch { Write-Warning "Installed agent restoration error: $($_.Exception.Message)" }
    }
    if ($completed) { Remove-Item -LiteralPath $temp -Force -Recurse -ErrorAction SilentlyContinue }
    else { Write-Warning "Test did not finish; temporary data preserved for review: $temp" }
    Write-Host '[test] Launcher cleanup finished; original PowerShell prompt should return.'
}
