#Requires -Version 7.0
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$SetupPath,
    [Parameter(Mandatory)][string]$Version,
    [Parameter(Mandatory)][string]$LogDirectory
)
$ErrorActionPreference = 'Stop'
$setup = (Resolve-Path -LiteralPath $SetupPath).Path
$logs = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($LogDirectory)
$install = Join-Path $env:LOCALAPPDATA 'Programs/NoNapp'
$data = Join-Path $env:LOCALAPPDATA 'NoNapp'
$hooks = Join-Path $data 'ShellHooks'
$cli = Join-Path $install 'NoNapp.Cli.exe'
$agent = Join-Path $install 'NoNapp.Agent.exe'
$runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$uninstallKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{FC311DEE-137B-497E-98A3-1C8509002DA3}_is1'
$marker = 'NoNapp-Installer-Test-' + [guid]::NewGuid().ToString('N')
$checksumFile = Join-Path (Split-Path $setup -Parent) 'SHA256SUMS.txt'
$sha = (Get-FileHash -LiteralPath $setup).Hash.ToLowerInvariant()
if ((Get-Content -LiteralPath $checksumFile -Raw).Trim() -cne "$sha  $(Split-Path $setup -Leaf)") {
    throw 'The downloaded installer differs from the build checksum.'
}
if ((Test-Path -LiteralPath $install) -or (Test-Path -LiteralPath $data) -or
    (Test-Path -LiteralPath $uninstallKey) -or (Get-Process -Name 'NoNapp.Agent' -ErrorAction SilentlyContinue) -or
    (Get-ItemProperty -LiteralPath $runKey -Name NoNapp -ErrorAction SilentlyContinue)) {
    throw 'The package acceptance test must start in a clean Windows user account.'
}
[void][IO.Directory]::CreateDirectory($logs)

function Invoke-SetupProcess([string]$Path, [string]$Name, [string]$Tasks, [bool]$ExpectSuccess = $true) {
    $log = Join-Path $logs "$Name.log"
    $args = '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /LOG="' + $log + '" ' + $Tasks
    $process = Start-Process -FilePath $Path -ArgumentList $args -WindowStyle Hidden -PassThru
    try {
        if (-not $process.WaitForExit(90000)) { $process.Kill(); throw "$Name timed out. Log: $log" }
        if (($process.ExitCode -eq 0) -ne $ExpectSuccess) {
            if (Test-Path -LiteralPath $log) { Get-Content -LiteralPath $log -Tail 35 | Out-Host }
            throw "$Name exited with $($process.ExitCode). Log: $log"
        }
    } finally { $process.Dispose() }
    Write-Host "[PASS] $Name"
}

function Assert-PreservedStartupMarker {
    if ((Get-ItemPropertyValue -LiteralPath $runKey -Name $marker) -ne 42) { throw 'Another Run value was altered.' }
}

function Assert-Installed([bool]$ExpectStartup) {
    $entry = Get-ItemProperty -LiteralPath $uninstallKey
    if ($entry.DisplayVersion -ne $Version -or $entry.DisplayName -notlike 'NoNapp*') { throw 'Installed Apps registration is incorrect.' }
    $commands = @(& $cli doctor)
    if ($LASTEXITCODE -ne 0 -or 'Agent: RUNNING' -notin $commands -or 'Agent executable: FOUND' -notin $commands -or 'Error log: none' -notin $commands) {
        throw "The packaged CLI could not confirm a healthy Agent: $($commands -join ', ')"
    }
    $active = @(Get-Process -Name 'NoNapp.Agent')
    if ($active.Count -ne 1 -or $active[0].Path -ine $agent) { throw 'Expected one Agent from the per-user install folder.' }
    $value = (Get-Item -LiteralPath $runKey).GetValue('NoNapp', $null, 'DoNotExpandEnvironmentNames')
    if ($ExpectStartup) {
        if ($value -cne ('"' + $agent + '"') -or 'Login auto-start: CONFIGURED' -notin $commands) { throw 'The login startup option was not set.' }
    } elseif ($null -ne $value -or 'Login auto-start: NOT CONFIGURED' -notin $commands) { throw 'The login startup opt-out was not respected.' }
    if (Test-Path -LiteralPath $hooks) { throw 'Setup activated shell hooks.' }
    Assert-PreservedStartupMarker
}

$oldPath = $env:PATH
try {
    $env:PATH = "$env:WINDIR\System32;$env:WINDIR;$env:WINDIR\System32\WindowsPowerShell\v1.0"
    if (Get-Command dotnet -ErrorAction SilentlyContinue) { throw 'The test shell must not resolve the .NET SDK.' }
    if (-not (Test-Path -LiteralPath $runKey)) { New-Item -Path $runKey | Out-Null }
    New-ItemProperty -LiteralPath $runKey -Name $marker -PropertyType DWord -Value 42 | Out-Null

    Invoke-SetupProcess $setup 'fresh-install' '/TASKS="autostart"'
    Assert-Installed $true
    foreach ($support in 'installer/Recovery-NoNapp.ps1','installer/Manage-NoNappPersistentHooks.ps1',
                         'integrations/clink/nonapp.lua','LICENSE.txt','Third-party notices/.NET license.txt') {
        if (-not (Test-Path -LiteralPath (Join-Path $install "support/$support"))) { throw "Packaged support file missing: $support" }
    }
    & (Join-Path $install 'support/installer/Recovery-NoNapp.ps1') -Action List
    & $cli shell-begin $PID
    if ($LASTEXITCODE -ne 0) { throw 'The installed Agent did not accept a normal shell hold.' }
    & $cli shell-end $PID
    if ($LASTEXITCODE -ne 0) { throw 'The installed Agent did not release a normal shell hold.' }

    Invoke-SetupProcess $setup 'reinstall-without-login-startup' '/TASKS=""'
    Assert-Installed $false
    $checkpoints = @(Get-ChildItem -LiteralPath (Join-Path $data 'Recovery') -Directory -Filter 'checkpoint-*')
    if ($checkpoints.Count -ne 1 -or -not (Test-Path -LiteralPath (Join-Path $checkpoints[0].FullName 'checkpoint.json'))) {
        throw 'Reinstallation did not retain a recovery checkpoint.'
    }
    $uninstall = (Get-ChildItem -LiteralPath $install -Filter 'unins*.exe' -File | Select-Object -First 1).FullName
    if (-not $uninstall) { throw 'The uninstaller is missing.' }
    [void][IO.Directory]::CreateDirectory($hooks)
    $journal = Join-Path $hooks 'profile-package-test.json'
    [IO.File]::WriteAllText($journal, '{}')
    $before = (Get-Process -Name NoNapp.Agent).Id
    Invoke-SetupProcess $setup 'upgrade-refuses-active-hooks' '/TASKS="autostart"' $false
    Invoke-SetupProcess $uninstall 'uninstall-refuses-active-hooks' '' $false
    if ((Get-Process -Name NoNapp.Agent).Id -ne $before) { throw 'A refused operation changed the live test Agent.' }
    [IO.File]::Delete($journal)
    [IO.Directory]::Delete($hooks)
    Assert-Installed $false

    $personal = Join-Path $install 'user-file.txt'
    [IO.File]::WriteAllText($personal, 'preserve during uninstall')
    Invoke-SetupProcess $uninstall 'uninstall' ''
    if ((Test-Path -LiteralPath $cli) -or (Test-Path -LiteralPath $agent) -or (Test-Path -LiteralPath $uninstallKey) -or
        (Get-Process -Name 'NoNapp.Agent' -ErrorAction SilentlyContinue) -or
        (Get-ItemProperty -LiteralPath $runKey -Name NoNapp -ErrorAction SilentlyContinue) -or
        (Test-Path -LiteralPath (Join-Path $install 'support/installer/Install-NoNapp.ps1')) -or
        [IO.File]::ReadAllText($personal) -cne 'preserve during uninstall' -or
        -not (Test-Path -LiteralPath $checkpoints[0].FullName)) {
        throw 'Uninstall did not remove the managed files and registration while preserving user data.'
    }
    Assert-PreservedStartupMarker
    "PASS: $sha $(Split-Path $setup -Leaf)" | Set-Content -LiteralPath (Join-Path $logs 'verified-installer.txt')
} finally {
    $env:PATH = $oldPath
    Remove-ItemProperty -LiteralPath $runKey -Name $marker -ErrorAction SilentlyContinue
}
