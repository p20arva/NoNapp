#Requires -Version 5.1
[CmdletBinding()]
param([switch]$SkipAutoStart)

$ErrorActionPreference = 'Stop'
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$installDir = Join-Path $env:LOCALAPPDATA 'Programs\NoNapp'
$runRegPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$publishAgent = Join-Path $env:TEMP ('nonapp-agent-' + [guid]::NewGuid().ToString('N'))
$publishCli = Join-Path $env:TEMP ('nonapp-cli-' + [guid]::NewGuid().ToString('N'))
$cli = Join-Path $installDir 'NoNapp.Cli.exe'
try {
    if (Test-Path $cli) {
        & $cli stop | Out-Host
        if ($LASTEXITCODE -ne 0) { throw 'Existing NoNapp agent did not stop. Aborting installation.' }
    }
    New-Item -ItemType Directory -Path $installDir -Force | Out-Null
    dotnet publish (Join-Path $repoRoot 'src\NoNapp.Agent\NoNapp.Agent.csproj') -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -o $publishAgent
    if ($LASTEXITCODE -ne 0) { throw 'Agent publish failed.' }
    dotnet publish (Join-Path $repoRoot 'src\NoNapp.Cli\NoNapp.Cli.csproj') -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -o $publishCli
    if ($LASTEXITCODE -ne 0) { throw 'CLI publish failed.' }

    Copy-Item -LiteralPath (Join-Path $publishAgent 'NoNapp.Agent.exe') -Destination (Join-Path $installDir 'NoNapp.Agent.exe') -Force
    Copy-Item -LiteralPath (Join-Path $publishCli 'NoNapp.Cli.exe') -Destination $cli -Force

    if (-not $SkipAutoStart) {
        New-Item -Path $runRegPath -Force | Out-Null
        New-ItemProperty -Path $runRegPath -Name 'NoNapp' -PropertyType String -Value ('"' + (Join-Path $installDir 'NoNapp.Agent.exe') + '"') -Force | Out-Null
        Write-Host 'Login startup enabled for this Windows user.'
    }
    & $cli start
    if ($LASTEXITCODE -ne 0) { throw 'Agent failed to start. Run NoNapp.Cli.exe doctor.' }
    Write-Host "NoNapp installed: $installDir"
    Write-Host "Status command: & '$cli' status"
} finally {
    Remove-Item -LiteralPath $publishAgent,$publishCli -Recurse -Force -ErrorAction SilentlyContinue
}
