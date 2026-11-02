#Requires -Version 5.1
[CmdletBinding()]
param(
    [ValidateSet('Status','Enable','Disable')][string]$Action = 'Status',
    [Parameter(Mandatory)][ValidateSet('PowerShell7','WindowsPowerShell')][string]$Shell,
    [string]$ProfilePath,
    [string]$CliPath,
    [string]$StateRoot
)
$ErrorActionPreference = 'Stop'

# Opt-in, current-user ConsoleHost only. No system profiles or registry edits.
if (-not $ProfilePath) {
    $docs = [Environment]::GetFolderPath([Environment+SpecialFolder]::MyDocuments)
    if (-not $docs) { throw 'Could not find user Documents.' }
    $sub = if ($Shell -eq 'PowerShell7') { 'PowerShell' } else { 'WindowsPowerShell' }
    $ProfilePath = Join-Path (Join-Path $docs $sub) 'Microsoft.PowerShell_profile.ps1'
}
$ProfilePath = [IO.Path]::GetFullPath($ProfilePath)
if ([IO.Path]::GetExtension($ProfilePath) -ne '.ps1') { throw 'Profile must end in .ps1' }
if ([IO.Directory]::Exists($ProfilePath)) { throw 'Profile path is a directory.' }
$root = if ($StateRoot) { [IO.Path]::GetFullPath($StateRoot) } else { Join-Path $env:LOCALAPPDATA 'NoNapp\ShellHooks' }
$source = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\powershell\NoNapp.PowerShell.ps1'))
$target = Join-Path $root 'NoNapp.PowerShell.ps1'
$start = '# >>> NoNapp Shell Hooks v1 >>>'
$end = '# <<< NoNapp Shell Hooks v1 <<<'
$sha = [Security.Cryptography.SHA256]::Create()
try {
    $id = ([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($ProfilePath.ToUpperInvariant())))).Replace('-','').ToLowerInvariant()
}
finally { $sha.Dispose() }
$stateFile = Join-Path $root ("profile-$id.json")
# Each successful new Enable gets its own immutable backup. Re-enabling after
# Disable must never overwrite the older snapshot of the personal profile.
$backupFile = Join-Path (Join-Path $root 'backups') ("profile-$id-" + [guid]::NewGuid().ToString('N') + '.bak')

function Read-Profile([string]$path) {
    # Keep a real empty byte array when a profile does not exist. A PowerShell
    # assignment from a branch producing @() instead yields $null.
    [byte[]]$bytes = [byte[]]::new(0)
    if ([IO.File]::Exists($path)) { $bytes = [IO.File]::ReadAllBytes($path) }
    if ($bytes.Length -ge 2 -and $bytes[0] -eq 255 -and $bytes[1] -eq 254) {
        $encoding = New-Object System.Text.UnicodeEncoding($false, $true, $true)
        [byte[]]$bom=@(255,254); $offset=2
    }
    elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 254 -and $bytes[1] -eq 255) {
        $encoding = New-Object System.Text.UnicodeEncoding($true, $true, $true)
        [byte[]]$bom=@(254,255); $offset=2
    }
    else {
        $encoding = New-Object System.Text.UTF8Encoding($false,$true)
        [byte[]]$bom=@(); $offset=0
        if ($bytes.Length -ge 3 -and $bytes[0] -eq 239 -and $bytes[1] -eq 187 -and $bytes[2] -eq 191) {
            [byte[]]$bom=@(239,187,191); $offset=3
        }
    }
    return @{ Encoding=$encoding; Bom=$bom; Text=$encoding.GetString($bytes,$offset,$bytes.Length-$offset) }
}
function To-Bytes($profile,[string]$text) {
    [byte[]]$value = $profile.Encoding.GetBytes($text)
    [byte[]]$bytes = New-Object byte[] ($profile.Bom.Length + $value.Length)
    [Array]::Copy($profile.Bom,0,$bytes,0,$profile.Bom.Length)
    [Array]::Copy($value,0,$bytes,$profile.Bom.Length,$value.Length)
    return ,$bytes
}
function Safe-Write([string]$path,[byte[]]$bytes) {
    $parent=[IO.Path]::GetDirectoryName($path)
    if (-not [IO.Directory]::Exists($parent)) { [void][IO.Directory]::CreateDirectory($parent) }
    $token=[guid]::NewGuid().ToString('N')
    $tmp=Join-Path $parent ('.nonapp-' + $token + '.tmp')
    $replacedBackup=Join-Path $parent ('.nonapp-' + $token + '.replaced.bak')
    $completed=$false
    try {
        [IO.File]::WriteAllBytes($tmp,$bytes)
        if ([IO.File]::Exists($path)) {
            # File.Replace requires a nonempty backup path in some runtimes.
            # Use a sibling file on the same volume so replacement is atomic.
            [IO.File]::Replace($tmp,$path,$replacedBackup)
        }
        else { [IO.File]::Move($tmp,$path) }
        $completed=$true
    }
    finally {
        if ([IO.File]::Exists($tmp)) { [IO.File]::Delete($tmp) }
        # Keep a replacement backup if the operation failed: it may be useful
        # for manual recovery. On success the separate journal backup remains.
        if ($completed -and [IO.File]::Exists($replacedBackup)) {
            [IO.File]::Delete($replacedBackup)
        }
    }
}
function Quote-PS([string]$value) { return "'" + $value.Replace("'","''") + "'" }

$profile = Read-Profile $ProfilePath
$marker = $profile.Text.Contains($start) -or $profile.Text.Contains($end)
$hasState = [IO.File]::Exists($stateFile)
$state = if ($hasState) { Get-Content -LiteralPath $stateFile -Raw | ConvertFrom-Json } else { $null }
if ($Action -eq 'Status') {
    # Write-Output is deliberately used here rather than Write-Host:
    # callers must be able to capture the state through the success pipeline.
    Write-Output "[$Shell] $ProfilePath"
    if ($hasState -and $marker) { Write-Output 'NoNapp: ENABLED (managed block present)' }
    elseif ($hasState -or $marker) { Write-Warning 'NoNapp journal/marker mismatch: review required.' }
    else { Write-Output 'NoNapp: DISABLED' }
    return
}
if ($Action -eq 'Enable') {
    if ($hasState) {
        if (-not $marker -or $state.ProfilePath -ne $ProfilePath -or $state.Shell -ne $Shell) {
            throw 'Managed journal does not match the current profile. Refusing to overwrite.'
        }
        if (-not $profile.Text.Contains([string]$state.Snippet)) {
            throw 'Tracked block changed; refusing to overwrite.'
        }
        Write-Host "[$Shell] Already enabled; no changes."
        return
    }
    if ($marker) { throw 'Untracked NoNapp markers already exist; refusing to overwrite.' }
    if (-not $CliPath) { throw 'Enable requires -CliPath (feature-compatible NoNapp CLI).' }
    $CliPath = [IO.Path]::GetFullPath($CliPath)
    if (-not [IO.File]::Exists($CliPath)) { throw "CLI missing: $CliPath" }
    if (-not [IO.File]::Exists($source)) { throw "PowerShell hook missing: $source" }
    if ([IO.File]::Exists($target)) {
        if ((Get-FileHash $target -Algorithm SHA256).Hash -ne (Get-FileHash $source -Algorithm SHA256).Hash) {
            throw 'Previously deployed hook differs. Refusing to overwrite; review version upgrade first.'
        }
    }
    else {
        [void][IO.Directory]::CreateDirectory($root)
        [IO.File]::Copy($source,$target)
    }
    $nl = if ($profile.Text.Contains("`r`n")) { "`r`n" } else { "`n" }
    $prefix = if ($profile.Text.Length -eq 0 -or $profile.Text.EndsWith("`n")) { '' } else { $nl }
    $snippet = $prefix + $start + $nl +
        '. ' + (Quote-PS $target) + ' -CliPath ' + (Quote-PS $CliPath) + $nl + $end + $nl
    if ([IO.File]::Exists($backupFile)) { throw "Backup already exists: $backupFile. Refusing to overwrite." }
    if ([IO.File]::Exists($ProfilePath)) {
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($backupFile))
        [IO.File]::Copy($ProfilePath,$backupFile)
    }
    $journal = [ordered]@{ ProfilePath=$ProfilePath; Shell=$Shell; OriginalExisted=[IO.File]::Exists($ProfilePath); Snippet=$snippet; BackupPath=$backupFile } | ConvertTo-Json
    Safe-Write $stateFile ([Text.Encoding]::UTF8.GetBytes($journal))
    Safe-Write $ProfilePath (To-Bytes $profile ($profile.Text + $snippet))
    Write-Host "[$Shell] ENABLED for new ConsoleHost sessions. Backup: $backupFile"
    return
}
if (-not $hasState) {
    if ($marker) { throw 'Untracked NoNapp marker; refusing to remove user content.' }
    Write-Host "[$Shell] Already disabled."
    return
}
if ($state.ProfilePath -ne $ProfilePath -or $state.Shell -ne $Shell) { throw 'Journal target differs. Refusing to edit.' }
if (-not [IO.File]::Exists($ProfilePath)) { throw 'Managed profile is missing. Journal retained.' }
$snippet = [string]$state.Snippet
$index = $profile.Text.IndexOf($snippet,[StringComparison]::Ordinal)
if ($index -lt 0 -or $profile.Text.LastIndexOf($snippet,[StringComparison]::Ordinal) -ne $index) {
    throw 'Managed block was modified/duplicated. Personal content and backup preserved; manual review needed.'
}
$restored = $profile.Text.Remove($index,$snippet.Length)
if (-not $state.OriginalExisted -and $restored.Length -eq 0) { [IO.File]::Delete($ProfilePath) }
else { Safe-Write $ProfilePath (To-Bytes $profile $restored) }
[IO.File]::Delete($stateFile)
Write-Host "[$Shell] DISABLED; only the managed block was removed. Restart the shell."
