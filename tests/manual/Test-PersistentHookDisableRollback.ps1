#Requires -Version 5.1
# Real profile/Lua files under TEMP. Clink, AutoRun and all registration writes are simulated.
$ErrorActionPreference='Stop'
$repo=Join-Path $PSScriptRoot '../..'
. (Join-Path $repo 'installer/NoNapp.PersistentHookDisable.ps1')
$profileManager=Join-Path $repo 'integrations/shellhooks/Manage-NoNappPowerShellProfile.ps1'
$clinkManager=Join-Path $repo 'integrations/shellhooks/Manage-NoNappClink.ps1'
$scenarios=@('UnregisterBefore','UnregisterAfter','AutoRunBefore','AutoRunAfter','LateFileLock',
             'ChangedOwnedAutoRun','ChangedThirdPartyAutoRun','OwnedSuccess','ThirdPartySuccess')
foreach($scenario in $scenarios){
    $temp=[IO.Path]::GetFullPath($env:TEMP)
    $root=Join-Path $temp ('NoNapp-HookDisable-'+[guid]::NewGuid().ToString('N'))
    $stateRoot=Join-Path $root 'hooks'
    $scripts=Join-Path $stateRoot 'ClinkScripts'
    $clinkJournalRoot=Join-Path $stateRoot 'Clink'
    $persistent=Join-Path $stateRoot 'PersistentClink.json'
    $cli=Join-Path $root 'NoNapp.Cli.exe'
    $owned=$scenario -notmatch 'ThirdParty'
    $originalAutoRun='"C:\Tools\clink\clink.bat" inject --autorun'
    $script:registration=@('other-scripts',$scripts)
    $script:autoRun=@{Exists=$true;Value=$originalAutoRun;Kind='String'}
    $script:writes=0
    $script:fault=$scenario
    $lock=$null
    try {
        [void][IO.Directory]::CreateDirectory($scripts)
        [IO.File]::WriteAllText($cli,'FAKE_CLI')
        $profileFiles=@{}
        foreach($shell in 'PowerShell7','WindowsPowerShell'){
            $profileFiles[$shell]=Join-Path $root "$shell.ps1"
            [IO.File]::WriteAllText($profileFiles[$shell],"# personal profile"+[Environment]::NewLine)
            & $profileManager -Action Enable -Shell $shell -ProfilePath $profileFiles[$shell] -StateRoot $stateRoot -CliPath $cli
            [IO.File]::AppendAllText($profileFiles[$shell],"# personal edits after enabling"+[Environment]::NewLine)
        }
        & $clinkManager -Action Enable -ScriptsDirectory $scripts -StateRoot $clinkJournalRoot -CliPath $cli
        [IO.File]::WriteAllText((Join-Path $scripts 'personal.lua'),'-- PRESERVE')
        [IO.File]::WriteAllText($persistent,'PERSISTENT JOURNAL')
        $files=@(
            & $clinkManager -Action PreviewDisable -ScriptsDirectory $scripts -StateRoot $clinkJournalRoot
            foreach($shell in 'PowerShell7','WindowsPowerShell'){
                & $profileManager -Action PreviewDisable -Shell $shell -ProfilePath $profileFiles[$shell] -StateRoot $stateRoot
            }
            [pscustomobject]@{Path=$persistent;Before=[IO.File]::ReadAllBytes($persistent);After=$null}
        )
        if($files.Count -ne 7){throw 'Expected two profiles, Lua and their journals in the disable plan.'}
        $params=@{
            Files=$files
            ClinkState=@{OwnAutoRun=$owned;OriginalAutoRunExists=(-not $owned);InstalledAutoRun=$originalAutoRun}
            ReadAutoRun={ $script:autoRun.Clone() }
            ReadRegistration={ $scripts -in $script:registration }
            ChangeRegistration={
                param([bool]$present)
                $script:writes++
                if($present){$script:registration+=@($scripts);return}
                if($script:fault -eq 'UnregisterBefore'){throw 'Injected failure before unregister'}
                $script:registration=@($script:registration | Where-Object { $_ -ne $scripts })
                if($script:fault -eq 'UnregisterAfter'){throw 'Injected failure after unregister'}
            }
            RemoveAutoRun={
                $script:writes++
                if($script:fault -eq 'AutoRunBefore'){throw 'Injected failure before AutoRun removal'}
                $script:autoRun=@{Exists=$false;Value='';Kind=$null}
                if($script:fault -eq 'AutoRunAfter'){throw 'Injected failure after AutoRun removal'}
            }
            RestoreAutoRun={param($snapshot) $script:writes++;$script:autoRun=$snapshot.Clone()}
        }
        if($scenario -match '^Changed'){$script:autoRun.Value='FOREIGN STARTUP COMMAND'}
        if($scenario -eq 'LateFileLock'){
            $lock=[IO.File]::Open($persistent,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
        }
        $errorMessage=$null
        try { Invoke-NoNappPersistentHookDisable @params }
        catch { $errorMessage=$_.Exception.Message }
        if($scenario -like '*Success'){
            if($errorMessage){throw $errorMessage}
            foreach($file in $files){
                if(-not (Test-NoNappHookFileBytes $file.Path $file.After)){throw "Disable did not produce expected bytes: $($file.Path)"}
            }
            $beforeRepeat=$script:writes
            $params.Files=@()
            $params.ClinkState=$null
            Invoke-NoNappPersistentHookDisable @params
            if($script:writes -ne $beforeRepeat -or $script:registration.Count -ne 1 -or $script:autoRun.Exists -eq $owned -or
               (-not $owned -and $script:autoRun.Value -cne $originalAutoRun)){
                throw 'Successful or repeated disable changed a third-party registration or AutoRun.'
            }
        } else {
            foreach($file in $files){
                if(-not (Test-NoNappHookFileBytes $file.Path $file.Before)){throw "Original file was not restored: $($file.Path)"}
            }
            if($script:registration.Count -ne 2 -or $scripts -notin $script:registration -or -not $script:autoRun.Exists -or $script:autoRun.Kind -cne 'String'){
                throw 'Original registration or AutoRun state was not restored.'
            }
            if($scenario -match '^Changed'){
                if($errorMessage -notmatch 'AutoRun changed' -or $script:writes -ne 0 -or $script:autoRun.Value -cne 'FOREIGN STARTUP COMMAND'){
                    throw 'Changed AutoRun was not refused before mutation.'
                }
            } elseif($errorMessage -notmatch 'Rollback completed' -or $script:autoRun.Value -cne $originalAutoRun){
                throw "$scenario did not restore the original state: $errorMessage"
            }
        }
        if('other-scripts' -notin $script:registration -or [IO.File]::ReadAllText((Join-Path $scripts 'personal.lua')) -cne '-- PRESERVE'){
            throw 'An unrelated Clink script or registration changed.'
        }
        Write-Host "[PASS] $scenario preserved or restored the expected profiles, Lua, journals and registration."
    } finally {
        if($lock){$lock.Dispose()}
        if([IO.Directory]::Exists($root) -and (Split-Path $root -Parent) -eq $temp.TrimEnd('\')){
            Remove-Item -LiteralPath $root -Recurse -Force
        }
    }
}
