#Requires -Version 5.1
[CmdletBinding()]
param([switch]$KeepLogs)
$ErrorActionPreference = 'Stop'
$installDir = Join-Path $env:LOCALAPPDATA 'Programs\NoNapp'
$cli = Join-Path $installDir 'NoNapp.Cli.exe'
$runRegPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
# Remove only the NoNapp value, preserving all other user startup entries.
Remove-ItemProperty -Path $runRegPath -Name 'NoNapp' -ErrorAction SilentlyContinue
if (Test-Path -LiteralPath $cli) {
    & $cli stop | Out-Host
    if ($LASTEXITCODE -ne 0) { throw 'NoNapp is still running; files were left intact.' }
}
if (Test-Path -LiteralPath $installDir) { Remove-Item -LiteralPath $installDir -Recurse -Force }
if (-not $KeepLogs) {
    $logDir = Join-Path $env:LOCALAPPDATA 'NoNapp'
    if (Test-Path -LiteralPath $logDir) { Remove-Item -LiteralPath $logDir -Recurse -Force }
}
Write-Host 'NoNapp removed for this user.'
