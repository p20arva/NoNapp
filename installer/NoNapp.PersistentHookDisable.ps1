#Requires -Version 5.1
. (Join-Path $PSScriptRoot '../integrations/shellhooks/NoNapp.HookFile.ps1')

function Test-NoNappHookFileBytes([string]$Path, [byte[]]$Expected) {
    if (-not [IO.File]::Exists($Path)) { return $null -eq $Expected }
    if ($null -eq $Expected) { return $false }
    return [Convert]::ToBase64String([IO.File]::ReadAllBytes($Path)) -ceq [Convert]::ToBase64String($Expected)
}

function Invoke-NoNappPersistentHookDisable {
    [CmdletBinding()]
    param(
        [AllowEmptyCollection()][object[]]$Files,
        $ClinkState,
        [Parameter(Mandatory)][scriptblock]$ReadAutoRun,
        [Parameter(Mandatory)][scriptblock]$ReadRegistration,
        [Parameter(Mandatory)][scriptblock]$ChangeRegistration,
        [Parameter(Mandatory)][scriptblock]$RemoveAutoRun,
        [Parameter(Mandatory)][scriptblock]$RestoreAutoRun
    )
    $ErrorActionPreference='Stop'
    $before = & $ReadAutoRun
    $ownsAutoRun = $false
    $registered = $false
    if ($ClinkState) {
        $ownsAutoRun = [bool]$ClinkState.OwnAutoRun
        $expectedPresent = $ownsAutoRun -or [bool]$ClinkState.OriginalAutoRunExists
        if ($before.Exists -ne $expectedPresent -or ($before.Exists -and $before.Value -cne [string]$ClinkState.InstalledAutoRun)) {
            throw 'CMD AutoRun changed since hook activation. Disable blocked.'
        }
        if ($ownsAutoRun -and $ClinkState.OriginalAutoRunExists) { throw 'Invalid Clink AutoRun ownership journal.' }
        $registered = & $ReadRegistration
    }
    $touched = New-Object 'System.Collections.Generic.List[object]'
    $registrationAttempted = $false
    $autoRunAttempted = $false
    try {
        if ($registered) {
            $registrationAttempted = $true
            & $ChangeRegistration $false
            if (& $ReadRegistration) { throw 'Clink script path remained registered.' }
        }
        if ($ownsAutoRun) {
            $current = & $ReadAutoRun
            if (-not $current.Exists -or $current.Value -cne $before.Value -or $current.Kind -cne $before.Kind) { throw 'Owned CMD AutoRun changed before removal.' }
            $autoRunAttempted = $true
            & $RemoveAutoRun
        }
        $current = & $ReadAutoRun
        if ($ownsAutoRun -and $current.Exists) { throw 'Owned CMD AutoRun was not removed.' }
        if (-not $ownsAutoRun -and ($current.Exists -ne $before.Exists -or $current.Value -cne $before.Value -or $current.Kind -cne $before.Kind)) {
            throw 'Third-party CMD AutoRun changed during hook disable.'
        }
        foreach ($file in $Files) {
            if (-not (Test-NoNappHookFileBytes $file.Path $file.Before)) { throw "Hook file changed before disable: $($file.Path)" }
            $touched.Add($file)
            Set-NoNappHookFile $file.Path $file.After
        }
    } catch {
        $failure = $_.Exception.Message
        $errors = New-Object 'System.Collections.Generic.List[string]'
        for ($i=$touched.Count-1; $i -ge 0; $i--) {
            $file=$touched[$i]
            try {
                if (-not (Test-NoNappHookFileBytes $file.Path $file.Before)) {
                    if (-not (Test-NoNappHookFileBytes $file.Path $file.After)) { throw 'File changed during disable. Preserving it as found.' }
                    Set-NoNappHookFile $file.Path $file.Before
                    if (-not (Test-NoNappHookFileBytes $file.Path $file.Before)) { throw 'Could not verify original file.' }
                }
            } catch { $errors.Add("Restore $($file.Path): $($_.Exception.Message)") }
        }
        if ($autoRunAttempted) {
            try {
                $current = & $ReadAutoRun
                if (-not $current.Exists) { & $RestoreAutoRun $before }
                $current = & $ReadAutoRun
                if (-not $current.Exists -or $current.Value -cne $before.Value -or $current.Kind -cne $before.Kind) {
                    throw 'Could not restore owned CMD AutoRun without overwriting a different value.'
                }
            } catch { $errors.Add("Restore CMD AutoRun: $($_.Exception.Message)") }
        }
        if ($registrationAttempted) {
            try {
                if (-not (& $ReadRegistration)) { & $ChangeRegistration $true }
                if (-not (& $ReadRegistration)) { throw 'Clink registration did not return.' }
            } catch { $errors.Add("Restore Clink registration: $($_.Exception.Message)") }
        }
        if ($errors.Count) { throw "Hook disable failed: $failure. ROLLBACK INCOMPLETE: $($errors -join '; ')" }
        throw "Hook disable failed: $failure. Rollback completed."
    }
}
