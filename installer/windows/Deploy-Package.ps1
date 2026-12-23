#Requires -Version 5.1
param([Parameter(Mandatory)][ValidateSet('Enabled','Disabled')][string]$LoginStartup)
$ErrorActionPreference = 'Stop'
$payload = Join-Path $PSScriptRoot ('payload-' + [guid]::NewGuid().ToString('N'))
Add-Type -AssemblyName System.IO.Compression.FileSystem
[IO.Compression.ZipFile]::ExtractToDirectory((Join-Path $PSScriptRoot 'NoNapp-payload.zip'), $payload)
& (Join-Path $payload 'installer/Install-NoNapp.ps1') `
    -PrebuiltDirectory (Join-Path $payload 'binaries') -LoginStartup $LoginStartup
