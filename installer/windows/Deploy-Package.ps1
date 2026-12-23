#Requires -Version 5.1
param([Parameter(Mandatory)][ValidateSet('Enabled','Disabled')][string]$LoginStartup)
$ErrorActionPreference = 'Stop'
$payload = Join-Path $PSScriptRoot ('payload-' + [guid]::NewGuid().ToString('N'))
Expand-Archive -LiteralPath (Join-Path $PSScriptRoot 'NoNapp-payload.zip') -DestinationPath $payload
& (Join-Path $payload 'installer/Install-NoNapp.ps1') `
    -PrebuiltDirectory (Join-Path $payload 'binaries') -LoginStartup $LoginStartup
