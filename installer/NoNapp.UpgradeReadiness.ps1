#Requires -Version 5.1
# Pure, read-only preflight. All external state is supplied by caller callbacks
# so this exact decision logic can be tested without registry/process mutations.
# Compare actual executable files, not textual 8.3 / long Windows path spellings.
# GetFullPath alone does not guarantee expansion of short directory names.
function Resolve-NoNappCanonicalPath([string]$value) {
    $full=[IO.Path]::GetFullPath($value)
    if(-not [IO.File]::Exists($full)){throw 'Executable path does not exist.'}
    if(-not ('NoNappPathCanonicalization' -as [type])){
        Add-Type -TypeDefinition @'
using System;
using System.Text;
using System.Runtime.InteropServices;
public static class NoNappPathCanonicalization {
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    public static extern uint GetLongPathName(string shortPath, StringBuilder longPath, uint capacity);
}
'@
    }
    $buffer=New-Object System.Text.StringBuilder 32768
    $count=[NoNappPathCanonicalization]::GetLongPathName($full,$buffer,[uint32]$buffer.Capacity)
    if($count -eq 0 -or $count -ge $buffer.Capacity){
        throw 'Windows could not expand executable path; refusing ambiguous startup entry.'
    }
    return [IO.Path]::GetFullPath($buffer.ToString())
}

function Test-NoNappUpgradeReadiness {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$InstallDir,
        [Parameter(Mandatory)][string]$HookStateRoot,
        [Parameter(Mandatory)][scriptblock]$ReadRunEntry,
        [Parameter(Mandatory)][scriptblock]$GetAgentProcesses,
        [Parameter(Mandatory)][scriptblock]$GetAgentStatus
    )
    $ErrorActionPreference='Stop'
    $installedDir=[IO.Path]::GetFullPath($InstallDir)
    $agent=Join-Path $installedDir 'NoNapp.Agent.exe'
    $cli=Join-Path $installedDir 'NoNapp.Cli.exe'
    $reasons=New-Object 'System.Collections.Generic.List[string]'
    $result=[ordered]@{
        Ready=$false
        Status='UNKNOWN'
        AgentHash=$null
        CliHash=$null
        Startup='UNKNOWN'
        Reasons=$null
    }
    if(-not [IO.File]::Exists($agent)){[void]$reasons.Add('Installed Agent executable is missing.')}
    else{$result.AgentHash=(Get-FileHash -LiteralPath $agent -Algorithm SHA256).Hash}
    if(-not [IO.File]::Exists($cli)){[void]$reasons.Add('Installed CLI executable is missing.')}
    else{$result.CliHash=(Get-FileHash -LiteralPath $cli -Algorithm SHA256).Hash}
    $hookRoot=[IO.Path]::GetFullPath($HookStateRoot)
    if([IO.Directory]::Exists($hookRoot)){
        if(@(Get-ChildItem -LiteralPath $hookRoot -Filter 'profile-*.json' -File -ErrorAction Stop).Count -gt 0){
            [void]$reasons.Add('Managed PowerShell profile journal exists; disable hooks before upgrade.')
        }
        if([IO.File]::Exists((Join-Path $hookRoot 'Clink/clink-managed.json'))){
            [void]$reasons.Add('Managed Clink journal exists; disable hook before upgrade.')
        }
    }
    $processes=@(& $GetAgentProcesses)
    if($processes.Count -gt 1){[void]$reasons.Add("Multiple NoNapp Agent processes detected: $($processes.Count).")}
    foreach($process in $processes){
        $actual=[string]$process.Path
        if([string]::IsNullOrWhiteSpace($actual)){
            [void]$reasons.Add('Unable to verify running Agent executable path.')
        } elseif(-not [string]::Equals([IO.Path]::GetFullPath($actual),$agent,[StringComparison]::OrdinalIgnoreCase)){
            [void]$reasons.Add('Running Agent is not from the installed NoNapp folder.')
        }
    }
    if([IO.File]::Exists($cli)){
        try{
            $reported=[string](& $GetAgentStatus $cli)
            if($reported -eq 'Agent: RUNNING'){$result.Status='RUNNING'}
            elseif($reported -eq 'Agent: STOPPED'){$result.Status='STOPPED'}
            else{[void]$reasons.Add('Installed CLI reported an unexpected Agent status.')}
        }catch{[void]$reasons.Add("Installed CLI status probe failed: $($_.Exception.Message)")}
    }
    if($result.Status -eq 'RUNNING' -and $processes.Count -ne 1){
        [void]$reasons.Add('CLI reports RUNNING but expected exactly one visible Agent process.')
    }
    if($result.Status -eq 'STOPPED' -and $processes.Count -ne 0){
        [void]$reasons.Add('CLI reports STOPPED while an Agent process is still present.')
    }
    try{
        $run=& $ReadRunEntry
        if($null -eq $run -or $null -eq $run.Exists){throw 'Could not read Run entry state.'}
        if([bool]$run.Exists){
            $value=[string]$run.Value
            $candidate=$value
            if($value.Length -ge 2 -and $value[0] -eq '"' -and $value[$value.Length-1] -eq '"'){
                $candidate=$value.Substring(1,$value.Length-2)
            }
            $valid=$false
            try {
                if($candidate.Contains('"')) {throw 'Embedded quotes or arguments are not allowed.'}
                $actualExecutable=Resolve-NoNappCanonicalPath $candidate
                $expectedExecutable=Resolve-NoNappCanonicalPath $agent
                $valid=[string]::Equals($actualExecutable,$expectedExecutable,[StringComparison]::OrdinalIgnoreCase)
            } catch {
                # An inaccessible/ambiguous startup executable must remain blocked.
                $valid=$false
            }
            if($valid){$result.Startup='CONFIGURED'}
            else{
                $result.Startup='CUSTOM'
                [void]$reasons.Add('HKCU Run NoNapp value is customized, invalid, or targets a different executable.')
            }
        }else{$result.Startup='NOT CONFIGURED'}
    }catch{[void]$reasons.Add("Cannot inspect HKCU Run NoNapp entry: $($_.Exception.Message)")}
    $result.Reasons=@($reasons.ToArray())
    $result.Ready=$reasons.Count -eq 0
    return [pscustomobject]$result
}
