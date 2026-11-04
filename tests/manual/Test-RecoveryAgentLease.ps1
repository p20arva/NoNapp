#Requires -Version 5.1
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '../../installer/NoNapp.RecoveryAgentLease.ps1')

# Separate-process probe is essential: a named Mutex is recursive on its
# owning thread, so checking WaitOne from this runspace proves nothing.
function Assert-ExternalMutex([string]$mutexName,[bool]$expectedAcquired){
 $job=Start-Job -ArgumentList $mutexName -ScriptBlock {
  param([string]$name)
  $handle=[System.Threading.Mutex]::new($false,$name)
  $entered=$false
  try {
   try {$entered=$handle.WaitOne(0)}
   catch [System.Threading.AbandonedMutexException] {$entered=$true}
   return $entered
  }finally {
   if($entered){$handle.ReleaseMutex()}
   $handle.Dispose()
  }
 }
 try {
  if(-not (Wait-Job -Job $job -Timeout 20)){throw 'External mutex probe timed out.'}
  if($job.State -ne 'Completed'){throw "External mutex probe failed: $($job.State)"}
  $actual=[bool](Receive-Job -Job $job -ErrorAction Stop)
  if($actual -ne $expectedAcquired){
   throw "Unexpected separate-process mutex access: expected=$expectedAcquired actual=$actual"
  }
 }finally {
  Stop-Job -Job $job -ErrorAction SilentlyContinue
  Remove-Job -Job $job -Force -ErrorAction SilentlyContinue
 }
}
$name='Local\NoNapp.RecoveryLeaseTest.'+[guid]::NewGuid().ToString('N')
Assert-ExternalMutex $name $true
$lease=Enter-NoNappRecoveryAgentLease -MutexName $name
try {
 Assert-ExternalMutex $name $false
 Write-Host '[PASS] Existing-session singleton mutex blocks independent Agent-like process while held.'
}finally {Exit-NoNappRecoveryAgentLease -Lease $lease}
Assert-ExternalMutex $name $true
# A second acquisition on the same owning thread must be treated as a
# dangerous programming error: do not allow nested leases to release early.
$lease=Enter-NoNappRecoveryAgentLease -MutexName $name
try {
 $rejected=$false
 try {Enter-NoNappRecoveryAgentLease -MutexName $name | Out-Null}
 catch {$rejected=$true}
 if(-not $rejected){throw 'Nested recovery singleton mutex lease unexpectedly succeeded.'}
 Assert-ExternalMutex $name $false
 Write-Host '[PASS] Nested lease rejected without exposing the mutex to another process.'
}finally {Exit-NoNappRecoveryAgentLease -Lease $lease}
Assert-ExternalMutex $name $true
Write-Host 'PASS: recovery Agent mutex lease acquires, blocks external starts, rejects reentry and releases cleanly.'
