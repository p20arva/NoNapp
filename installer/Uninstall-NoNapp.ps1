#Requires -Version 5.1
[CmdletBinding()]
param([switch]$KeepLogs)

$ErrorActionPreference = 'Stop'
$installDir = Join-Path $env:LOCALAPPDATA 'Programs\NoNapp'
$cli = Join-Path $installDir 'NoNapp.Cli.exe'
$runRegPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'

# Stop first. If stop fails, preserve both installed files and login auto-start.
if (Test-Path -LiteralPath $cli) {
    & $cli stop | Out-Host
    if ($LASTEXITCODE -ne 0) {
        throw 'NoNapp failed to stop; installation and login auto-start were left untouched.'
    }
}
# Do not delete the executable while an agent might still be running.
$agents = @(Get-Process -Name 'NoNapp.Agent' -ErrorAction SilentlyContinue)
if ($agents.Count -ne 0) {
    throw 'A NoNapp.Agent process is still present. Installation and login auto-start were left untouched.'
}

# Remove only the NoNapp startup entry and installed files.
# This leaves unrelated HKCU Run values and Windows power settings unchanged.
if (Test-Path -LiteralPath $runRegPath) {
    Remove-ItemProperty -Path $runRegPath -Name 'NoNapp' -ErrorAction SilentlyContinue
}
if (Test-Path -LiteralPath $installDir) {
    Remove-Item -LiteralPath $installDir -Recurse -Force
}
if (-not $KeepLogs) {
    $logDir = Join-Path $env:LOCALAPPDATA 'NoNapp'
    if (Test-Path -LiteralPath $logDir) {
        Remove-Item -LiteralPath $logDir -Recurse -Force
    }
}
Write-Host 'NoNapp removed for this user.'
