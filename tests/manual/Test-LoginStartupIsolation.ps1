#Requires -Version 5.1
# Disposable key outside Windows Run. Test the production registry writer.
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '../../installer/NoNapp.LoginStartup.ps1')
$subKey='Software\NoNapp-StartupTest-'+[guid]::NewGuid().ToString('N')
$hive=[Microsoft.Win32.Registry]::CurrentUser
$key=$null
try {
    Set-NoNappLoginStartup -SubKey $subKey -Present $false
    $absent=$hive.OpenSubKey($subKey)
    if($null -ne $absent){$absent.Dispose();throw 'Removing an absent entry created a key.'}
    $key=$hive.CreateSubKey($subKey)
    $key.SetValue('OtherApplication','%TEMP%\Other.exe',[Microsoft.Win32.RegistryValueKind]::ExpandString)
    $key.CreateSubKey('OtherChild').Dispose()
    foreach($present in @($true,$false,$true,$false)){
        Set-NoNappLoginStartup -SubKey $subKey -Present $present -Value '"C:\Test\NoNapp.Agent.exe"'
        $actual=$key.GetValue('NoNapp')
        if($present -and ($actual -cne '"C:\Test\NoNapp.Agent.exe"' -or $key.GetValueKind('NoNapp') -ne 'String')){throw 'Wrong NoNapp value or value type.'}
        if(-not $present -and $null -ne $actual){throw 'NoNapp Run value remains after removal.'}
        if($key.GetValue('OtherApplication',$null,'DoNotExpandEnvironmentNames') -cne '%TEMP%\Other.exe' -or
           $key.GetValueKind('OtherApplication') -ne 'ExpandString' -or 'OtherChild' -notin $key.GetSubKeyNames()){
            throw 'An unrelated startup value, value type, or child key changed.'
        }
    }
    Write-Host '[PASS] Repeated startup writes and removals preserve other registry values, types and subkeys.'
} finally {
    if($key){$key.Dispose()}
    $hive.DeleteSubKeyTree($subKey,$false)
}
