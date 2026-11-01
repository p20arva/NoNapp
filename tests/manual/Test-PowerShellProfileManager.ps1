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
    $enabled=[IO.File]::ReadAllText($profile)
    if (-not $enabled.Contains('NoNapp Shell Hooks v1')) { throw 'Enable did not add managed block.' }
    $before=[Convert]::ToBase64String([IO.File]::ReadAllBytes($profile))
    & $manager -Shell PowerShell7 -ProfilePath $profile -StateRoot $stateRoot -CliPath $fakeCli -Action Enable
    $after=[Convert]::ToBase64String([IO.File]::ReadAllBytes($profile))
    if ($before -ne $after) { throw 'Enable was not idempotent.' }
    [IO.File]::AppendAllText($profile,[Environment]::NewLine + '# personal note')
    & $manager -Shell PowerShell7 -ProfilePath $profile -StateRoot $stateRoot -Action Disable
    $result=[IO.File]::ReadAllText($profile)
    if (-not $result.Contains('PERSONAL>') -or -not $result.Contains('personal note') -or $result.Contains('NoNapp Shell Hooks v1')) { throw 'Personal changes were not preserved.' }
    & $manager -Shell PowerShell7 -ProfilePath $profile -StateRoot $stateRoot -Action Disable
    Write-Host 'PASS: reversible profile integration preserves personal changes'
}
finally { Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue }
