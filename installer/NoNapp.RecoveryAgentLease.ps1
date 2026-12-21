#Requires -Version 5.1
# Hold the Agent's EXISTING per-session singleton mutex during file replacement.
# Even already-deployed Agent versions use this exact mutex name. A start
# attempt sees an existing instance and exits without starting its watcher.
# This is cooperative protection against NoNapp Agent startup, NOT a Windows
# system-wide process-creation lock.
function Enter-NoNappRecoveryAgentLease {
    [CmdletBinding()]
    param([string]$MutexName='Local\NoNapp.Agent.SingleInstance.v1')
    if(-not $script:NoNappRecoveryActiveAgentLeases){
        $script:NoNappRecoveryActiveAgentLeases=@{}
    }
    if($script:NoNappRecoveryActiveAgentLeases.ContainsKey($MutexName)){
        throw 'Production recovery BLOCKED: nested Agent singleton lease is not permitted.'
    }
    $created=$false
    $handle=[System.Threading.Mutex]::new($true,$MutexName,[ref]$created)
    $owned=$created
    try {
        if(-not $owned){
            try { $owned=$handle.WaitOne(0) }
            catch [System.Threading.AbandonedMutexException] { $owned=$true }
        }
        if(-not $owned){
            throw 'Production recovery BLOCKED: Agent singleton mutex is busy; a running or starting Agent may exist.'
        }
        $script:NoNappRecoveryActiveAgentLeases[$MutexName]=$true
        return [pscustomobject]@{Mutex=$handle;Owned=$true;Name=$MutexName}
    } catch {
        if($owned){$handle.ReleaseMutex()}
        $handle.Dispose()
        if($script:NoNappRecoveryActiveAgentLeases){
            [void]$script:NoNappRecoveryActiveAgentLeases.Remove($MutexName)
        }
        throw
    }
}

function Exit-NoNappRecoveryAgentLease {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Lease)
    if(-not $Lease.Owned){return}
    # Mutex ownership is thread-affine. Production recovery is synchronous.
    $Lease.Mutex.ReleaseMutex()
    $Lease.Owned=$false
    $Lease.Mutex.Dispose()
    if($script:NoNappRecoveryActiveAgentLeases){
        [void]$script:NoNappRecoveryActiveAgentLeases.Remove([string]$Lease.Name)
    }
}
