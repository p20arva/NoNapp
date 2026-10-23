# NoNapp experimental interactive hook for PowerShell 5.1 / 7.
# Opt-in per-session ONLY: . "$HOME\Desktop\NoNapp\integrations\powershell\NoNapp.PowerShell.ps1"
# Uses the documented PSConsoleHostReadLine extension and the prompt function.
# Does not modify the command text, profile, history, key bindings, or PSReadLine options.
if ($global:NoNappShellHooksActive) { return }
if ($Host.Name -ne 'ConsoleHost') { return }
$nonappCli = Join-Path $env:LOCALAPPDATA 'Programs\NoNapp\NoNapp.Cli.exe'
if (-not (Test-Path -LiteralPath $nonappCli)) { return }
if (-not (Get-Module PSReadLine)) { Import-Module PSReadLine -ErrorAction SilentlyContinue }
if (-not (Get-Command PSReadLine\PSConsoleHostReadLine -ErrorAction SilentlyContinue)) { return }

$existingPrompt = Get-Command prompt -CommandType Function -ErrorAction SilentlyContinue
$global:NoNappPreviousPrompt = if ($existingPrompt) { $existingPrompt.ScriptBlock } else { { 'PS> ' } }
$global:NoNappCliPath = $nonappCli
$global:NoNappShellHooksActive = $true

function global:PSConsoleHostReadLine {
    # Module-qualified call prevents recursively invoking this wrapper.
    $line = PSReadLine\PSConsoleHostReadLine
    if (-not [string]::IsNullOrWhiteSpace($line)) {
        try { & $global:NoNappCliPath shell-begin $PID 2>$null | Out-Null } catch {}
    }
    return $line
}
function global:prompt {
    try { & $global:NoNappCliPath shell-end $PID 2>$null | Out-Null } catch {}
    & $global:NoNappPreviousPrompt
}
