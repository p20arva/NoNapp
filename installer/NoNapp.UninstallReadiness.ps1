#Requires -Version 5.1
# Read-only, fail-closed uninstall preflight for managed PowerShell/Clink hooks.
# Uses an explicit root so the same decision is testable without touching
# a production NoNapp installation or the user's shell settings.
function Assert-NoNappUninstallHookReadiness {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$HookStateRoot)
    $root=[IO.Path]::GetFullPath($HookStateRoot)
    if (-not [IO.Directory]::Exists($root)) { return }
    $profiles=@(Get-ChildItem -LiteralPath $root -Filter 'profile-*.json' -File -ErrorAction Stop)
    $clinkJournal=Join-Path $root 'Clink/clink-managed.json'
    if ($profiles.Count -gt 0 -or [IO.File]::Exists($clinkJournal)) {
        throw 'Active managed shell hooks found. Disable them explicitly before uninstalling NoNapp.'
    }
}
