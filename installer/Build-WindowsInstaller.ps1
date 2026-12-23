#Requires -Version 7.0
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidatePattern('\A[0-9]+\.[0-9]+\.[0-9]+\z')][string]$Version,
    [Parameter(Mandatory)][string]$InnoCompiler,
    [string]$OutputDirectory = 'artifacts/windows-installer'
)
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent
$compiler = (Resolve-Path -LiteralPath $InnoCompiler).Path
$output = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDirectory)
$stage = Join-Path $output ('.build-' + [guid]::NewGuid().ToString('N'))
$support = Join-Path $stage 'support'
$binaries = Join-Path $stage 'binaries'
$notices = Join-Path $support 'Third-party notices'
$setupName = "NoNapp-$Version-windows-x64-setup.exe"

function Copy-PackageNotices([string]$PackagePath, [string]$Name) {
    $package = $assets.packageFolders.Keys | ForEach-Object { Join-Path $_ $PackagePath } |
        Where-Object { Test-Path -LiteralPath $_ -PathType Container } | Select-Object -First 1
    if (-not $package) { throw "Could not locate package notices: $PackagePath" }
    Copy-Item -LiteralPath (Join-Path $package 'THIRD-PARTY-NOTICES.TXT') -Destination (Join-Path $notices "$Name.txt")
    return $package
}

try {
    [void][IO.Directory]::CreateDirectory($notices)
    foreach ($component in 'Agent','Cli') {
        $publish = Join-Path $stage "publish-$component"
        $project = Join-Path $repo "src/NoNapp.$component/NoNapp.$component.csproj"
        & dotnet publish $project -c Release -r win-x64 --self-contained true "-p:Version=$Version" `
            -p:PublishSingleFile=true -p:DebugType=none -o $publish
        if ($LASTEXITCODE -ne 0) { throw "Failed to publish NoNapp.$component." }
        [void][IO.Directory]::CreateDirectory($binaries)
        Copy-Item -LiteralPath (Join-Path $publish "NoNapp.$component.exe") -Destination $binaries
    }

    $installerScripts = Join-Path $support 'installer'
    [void][IO.Directory]::CreateDirectory($installerScripts)
    $scripts = @('Install-NoNapp.ps1','Uninstall-NoNapp.ps1','Recovery-NoNapp.ps1',
                 'Manage-NoNappPersistentHooks.ps1','Test-NoNappUpgradeReadiness.ps1')
    $scripts += (Get-ChildItem -LiteralPath $PSScriptRoot -Filter 'NoNapp.*.ps1' -File).Name
    foreach ($name in $scripts) {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot $name) -Destination $installerScripts
    }
    Copy-Item -LiteralPath (Join-Path $repo 'integrations') -Destination $support -Recurse
    Copy-Item -LiteralPath (Join-Path $repo 'LICENSE') -Destination (Join-Path $support 'LICENSE.txt')

    $assets = Get-Content -LiteralPath (Join-Path $repo 'src/NoNapp.Agent/obj/project.assets.json') -Raw | ConvertFrom-Json -AsHashtable
    $runtime = $assets.project.frameworks.Values.downloadDependencies | Where-Object name -eq 'Microsoft.NETCore.App.Runtime.win-x64'
    if ($runtime.version -notmatch '^\[([\d.]+), \1\]$') { throw 'Could not identify the bundled .NET runtime version.' }
    $dotnet = Copy-PackageNotices "microsoft.netcore.app.runtime.win-x64/$($Matches[1])" '.NET runtime'
    Copy-Item -LiteralPath (Join-Path $dotnet 'LICENSE.TXT') -Destination (Join-Path $notices '.NET license.txt')
    foreach ($name in 'System.Management','System.CodeDom') {
        $key = $assets.libraries.Keys | Where-Object { $_ -like "$name/*" } | Select-Object -First 1
        if (-not $key) { throw "Could not identify bundled package $name." }
        [void](Copy-PackageNotices $assets.libraries[$key].path $name)
    }
    Copy-Item -LiteralPath (Join-Path (Split-Path $compiler -Parent) 'license.txt') -Destination (Join-Path $notices 'Inno Setup license.txt')

    Compress-Archive -LiteralPath $installerScripts,$binaries -DestinationPath (Join-Path $stage 'NoNapp-payload.zip') -CompressionLevel NoCompression
    & $compiler "/DReleaseVersion=$Version" "/DPackageRoot=$stage" "/O$output" (Join-Path $PSScriptRoot 'windows/NoNapp.iss')
    if ($LASTEXITCODE -ne 0) { throw 'Inno Setup compilation failed.' }
    $hash = (Get-FileHash -LiteralPath (Join-Path $output $setupName) -Algorithm SHA256).Hash.ToLowerInvariant()
    "$hash  $setupName" | Set-Content -LiteralPath (Join-Path $output 'SHA256SUMS.txt') -Encoding ascii
    Write-Host "Built $setupName with SHA-256 $hash"
} finally {
    if ([IO.Directory]::Exists($stage) -and (Split-Path $stage -Parent) -eq (Get-Item -LiteralPath $output).FullName -and
        (Split-Path $stage -Leaf) -match '^\.build-[a-f0-9]{32}$') {
        Remove-Item -LiteralPath $stage -Recurse -Force
    }
}
