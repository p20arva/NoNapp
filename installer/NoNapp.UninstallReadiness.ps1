#Requires -Version 5.1
# Read-only, fail-closed uninstall preflight for managed PowerShell/Clink hooks.
# Uses an explicit root so the same decision is testable without touching
# a production NoNapp installation or the user's shell settings.
function Assert-NoNappUninstallHookReadiness {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$HookStateRoot, [string[]]$ProfilePaths = @())
    foreach ($profilePath in $ProfilePaths) {
        if ([IO.File]::Exists($profilePath) -and [IO.File]::ReadAllText($profilePath) -match '# (?:>>>|<<<) NoNapp Shell Hooks v1 (?:>>>|<<<)') {
            throw 'Active managed shell hooks found. Disable them explicitly before uninstalling NoNapp.'
        }
    }
    $root=[IO.Path]::GetFullPath($HookStateRoot)
    if (-not [IO.Directory]::Exists($root)) { return }
    $profiles=@(Get-ChildItem -LiteralPath $root -Filter 'profile-*.json' -File -ErrorAction Stop)
    $clinkEvidence = @('Clink/clink-managed.json', 'PersistentClink.json', 'ClinkScripts/nonapp-managed.lua') |
        Where-Object { [IO.File]::Exists((Join-Path $root $_)) }
    if ($profiles.Count -gt 0 -or $clinkEvidence) {
        throw 'Active managed shell hooks found. Disable them explicitly before uninstalling NoNapp.'
    }
}
