#Requires -Version 5.1
[CmdletBinding()]
param([switch]$KeepLogs)
$ErrorActionPreference='Stop'
$installDir=Join-Path $env:LOCALAPPDATA 'Programs\NoNapp'
$cli=Join-Path $installDir 'NoNapp.Cli.exe'
$agent=Join-Path $installDir 'NoNapp.Agent.exe'
$runKey='HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$hookRoot=Join-Path $env:LOCALAPPDATA 'NoNapp\ShellHooks'
# Stop before removal, and never erase live managed hook journals or personal logs.
if ([IO.Directory]::Exists($hookRoot)) {
    $profiles=@(Get-ChildItem -LiteralPath $hookRoot -Filter 'profile-*.json' -File)
    $clinkJournal=Join-Path $hookRoot 'Clink\clink-managed.json'
    if ($profiles.Count -gt 0 -or [IO.File]::Exists($clinkJournal)) {
        throw 'Active managed shell hooks found. Disable them explicitly before uninstalling NoNapp.'
    }
}
if (Test-Path -LiteralPath $cli -PathType Leaf) {
    & $cli stop | Out-Host
    if ($LASTEXITCODE -ne 0) {throw 'Agent could not stop; files and startup entry unchanged.'}
}
if (@(Get-Process -Name 'NoNapp.Agent' -ErrorAction SilentlyContinue).Count -gt 0) {
    throw 'NoNapp.Agent still running; files and startup entry unchanged.'
}
# Leave unknown installed-directory files untouched rather than deleting recursively.
foreach ($file in @($cli,$agent)) {
    if ([IO.File]::Exists($file)) {Remove-Item -LiteralPath $file -Force}
}
if (Test-Path -LiteralPath $installDir -PathType Container) {
    if (@(Get-ChildItem -LiteralPath $installDir -Force).Count -eq 0) {
        Remove-Item -LiteralPath $installDir -Force
    } else {Write-Warning 'Unknown files remain in installation directory and were preserved.'}
}
if (Test-Path -LiteralPath $runKey) {
    Remove-ItemProperty -Path $runKey -Name 'NoNapp' -ErrorAction SilentlyContinue
}
# Logs, shell-hook backups and state retained for recovery. -KeepLogs remains
# accepted for backward compatibility; no user data is deleted by default.
Write-Host 'NoNapp installed executables and login startup removed; logs and shell-hook state preserved.'
