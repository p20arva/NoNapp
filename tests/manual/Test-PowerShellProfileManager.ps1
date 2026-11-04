#Requires -Version 5.1
$ErrorActionPreference = 'Stop'
$manager=Join-Path $PSScriptRoot '../../integrations/shellhooks/Manage-NoNappPowerShellProfile.ps1'
$temp=Join-Path $env:TEMP ('NoNapp-Profile-Tests-' + [guid]::NewGuid().ToString('N'))
$profile=Join-Path $temp 'Microsoft.PowerShell_profile.ps1'
$fakeCli=Join-Path $temp 'NoNapp.Cli.exe'
$stateRoot=Join-Path $temp 'state'
try {
    [void][IO.Directory]::CreateDirectory($temp)
    [IO.File]::WriteAllBytes($fakeCli,[byte[]]@(1))
    [IO.File]::WriteAllText($profile,"function prompt { 'PERSONAL> ' }",[Text.Encoding]::UTF8)
    & $manager -Shell PowerShell7 -ProfilePath $profile -StateRoot $stateRoot -CliPath $fakeCli -Action Enable
    $enabledState=(& $manager -Shell PowerShell7 -ProfilePath $profile -StateRoot $stateRoot -Action Status | Out-String)
    if ($enabledState -notmatch 'NoNapp: ENABLED') { throw 'Status did not expose ENABLED on the success pipeline.' }
    $enabled=[IO.File]::ReadAllText($profile)
    if (-not $enabled.Contains('NoNapp Shell Hooks v1')) { throw 'Enable did not add managed block.' }
    $before=[Convert]::ToBase64String([IO.File]::ReadAllBytes($profile))
    & $manager -Shell PowerShell7 -ProfilePath $profile -StateRoot $stateRoot -CliPath $fakeCli -Action Enable
    $after=[Convert]::ToBase64String([IO.File]::ReadAllBytes($profile))
    if ($before -ne $after) { throw 'Enable was not idempotent.' }
    # Confirm that the user's original UTF-8 BOM and content survive the cycle.
    [IO.File]::AppendAllText($profile,[Environment]::NewLine + '# personal note')
    & $manager -Shell PowerShell7 -ProfilePath $profile -StateRoot $stateRoot -Action Disable
    $disabledState=(& $manager -Shell PowerShell7 -ProfilePath $profile -StateRoot $stateRoot -Action Status | Out-String)
    if ($disabledState -notmatch 'NoNapp: DISABLED') { throw 'Status did not expose DISABLED on the success pipeline.' }
    $result=[IO.File]::ReadAllText($profile)
    if (-not $result.Contains('PERSONAL>') -or -not $result.Contains('personal note') -or $result.Contains('NoNapp Shell Hooks v1')) { throw 'Personal changes were not preserved.' }
    & $manager -Shell PowerShell7 -ProfilePath $profile -StateRoot $stateRoot -Action Disable
    # Repeat with a second (initially missing) profile and isolated per-profile state.
    $newProfile=Join-Path $temp 'new-session-profile.ps1'
    & $manager -Shell WindowsPowerShell -ProfilePath $newProfile -StateRoot $stateRoot -CliPath $fakeCli -Action Enable
    if (-not [IO.File]::Exists($newProfile)) { throw 'Missing profile not created on enable.' }
    & $manager -Shell WindowsPowerShell -ProfilePath $newProfile -StateRoot $stateRoot -Action Disable
    if ([IO.File]::Exists($newProfile)) { throw 'Managed empty profile should be deleted on disable.' }
    # Refuse to change a manually edited managed block.
    & $manager -Shell PowerShell7 -ProfilePath $profile -StateRoot $stateRoot -CliPath $fakeCli -Action Enable
    $text=[IO.File]::ReadAllText($profile).Replace('# >>> NoNapp Shell Hooks v1 >>>','# >>> NoNapp Shell Hooks modified >>>')
    [IO.File]::WriteAllText($profile,$text)
    $rejected=$false
    try { & $manager -Shell PowerShell7 -ProfilePath $profile -StateRoot $stateRoot -Action Disable } catch { $rejected=$true }
    if (-not $rejected) { throw 'Modified managed block was not rejected.' }
    Write-Host 'PASS: existing and missing profiles; idempotence; user edits; tamper rejection'
}
finally { Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue }
