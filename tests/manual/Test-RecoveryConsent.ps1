#Requires -Version 5.1
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '../../installer/NoNapp.RecoveryConsent.ps1')
$id='0123456789abcdef0123456789abcdef'
$valid=Assert-NoNappRecoveryConsent -CheckpointId $id -AllowAgentInterruption -Confirmation ('RESTORE '+$id)
if(-not $valid.ConsentVerified -or $valid.CheckpointId -cne $id){throw 'Valid confirmation rejected.'}
$cases=@(
 @{Id=$id;Allow=$false;Text=('RESTORE '+$id)},
 @{Id=$id;Allow=$true;Text='restore 0123456789abcdef0123456789abcdef'},
 @{Id=$id;Allow=$true;Text='RESTORE wrong'},
 @{Id='../escape';Allow=$true;Text='RESTORE ../escape'},
 @{Id='ABCDEF0123456789ABCDEF0123456789';Allow=$true;Text='RESTORE ABCDEF0123456789ABCDEF0123456789'}
)
foreach($case in $cases){
 $blocked=$false
 try {
  Assert-NoNappRecoveryConsent -CheckpointId $case.Id -AllowAgentInterruption:$case.Allow -Confirmation $case.Text | Out-Null
 }catch{$blocked=$true}
 if(-not $blocked){throw 'Unsafe confirmation was accepted.'}
}
Write-Host 'PASS: recovery consent exact match, interruption flag, invalid ID and case mismatch'
