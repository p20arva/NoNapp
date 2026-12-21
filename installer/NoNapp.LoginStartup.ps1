#Requires -Version 5.1
function Set-NoNappLoginStartup {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][bool]$Present,
        [string]$Value,
        [string]$SubKey='Software\Microsoft\Windows\CurrentVersion\Run'
    )
    # CreateSubKey opens an existing key without resetting the other values.
    $currentUser=[Microsoft.Win32.Registry]::CurrentUser
    $key=if($Present){$currentUser.CreateSubKey($SubKey)}else{$currentUser.OpenSubKey($SubKey,$true)}
    if($null -eq $key){
        if($Present){throw 'Could not open the NoNapp startup registry key.'}
        return
    }
    try {
        if($Present){$key.SetValue('NoNapp',$Value,[Microsoft.Win32.RegistryValueKind]::String)}
        else{$key.DeleteValue('NoNapp',$false)}
    } finally { $key.Dispose() }
}
