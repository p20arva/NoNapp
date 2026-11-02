#Requires -Version 5.1
# Consent guard only. This module does not load or execute the recovery engine.
# A production restore entrypoint is intentionally not provided yet.
function Assert-NoNappRecoveryConsent {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$CheckpointId,
        [switch]$AllowAgentInterruption,
        [Parameter(Mandatory)][string]$Confirmation
    )
    if ($CheckpointId -cnotmatch '^[a-f0-9]{32}$') {
        throw 'Checkpoint ID must be exactly 32 lowercase hexadecimal characters.'
    }
    if (-not $AllowAgentInterruption) {
        throw 'Explicit -AllowAgentInterruption is required.'
    }
    $required = 'RESTORE ' + $CheckpointId
    if (-not [string]::Equals($Confirmation, $required, [StringComparison]::Ordinal)) {
        throw 'Confirmation must match RESTORE followed by the exact checkpoint ID.'
    }
    return [pscustomobject]@{
        CheckpointId = $CheckpointId
        ConsentVerified = $true
    }
}
