# NoNapp Phase 5: opt-in interactive PowerShell adapter.
# Load only in a disposable -NoProfile test shell. Do not add to $PROFILE.
# Requires the FEATURE BRANCH CLI with shell-begin/shell-end support.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$CliPath)

if ($global:NoNappShellHooksActive) { return }
if ($Host.Name -ne 'ConsoleHost') {
    Write-Warning 'NoNapp shell hooks require the ConsoleHost.'
    return
}
if (-not (Test-Path -LiteralPath $CliPath -PathType Leaf)) {
    throw "NoNapp feature CLI not found: $CliPath"
}
if (-not (Get-Module PSReadLine)) { Import-Module PSReadLine -ErrorAction Stop }
if (-not (Get-Command 'PSReadLine\PSConsoleHostReadLine' -ErrorAction SilentlyContinue)) {
    throw 'PSReadLine input hook is unavailable in this host.'
}

# A session-only experiment. Keep custom profiles, keybindings and history unchanged.
# Do not forward command text to the agent, only the owning shell PID.
$previous = Get-Command prompt -CommandType Function -ErrorAction SilentlyContinue
$global:NoNappPreviousPrompt = if ($previous) { $previous.ScriptBlock } else { { 'PS> ' } }
$global:NoNappCliPath = (Resolve-Path -LiteralPath $CliPath).Path
$global:NoNappShellHooksActive = $true

function global:PSConsoleHostReadLine {
    $line = PSReadLine\PSConsoleHostReadLine
    if (-not [string]::IsNullOrWhiteSpace($line)) {
        $savedExitCode = $global:LASTEXITCODE
        try { & $global:NoNappCliPath shell-begin $PID 1>$null 2>$null } catch {}
        $global:LASTEXITCODE = $savedExitCode
    }
    return $line
}

function global:prompt {
    # EnterNestedPrompt/debugger interrupts the outer command; it does NOT
    # finish it. Releasing here would allow sleep while that command is
    # suspended in a nested prompt.
    if ($NestedPromptLevel -eq 0) {
        $savedExitCode = $global:LASTEXITCODE
        try { & $global:NoNappCliPath shell-end $PID 1>$null 2>$null } catch {}
        $global:LASTEXITCODE = $savedExitCode
    }
    & $global:NoNappPreviousPrompt
}
