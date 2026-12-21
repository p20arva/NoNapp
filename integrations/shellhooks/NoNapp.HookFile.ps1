#Requires -Version 5.1
function Set-NoNappHookFile([string]$Path, [byte[]]$Bytes) {
    if ($null -eq $Bytes) {
        [IO.File]::Delete($Path)
        return
    }
    $parent=[IO.Path]::GetDirectoryName($Path)
    [void][IO.Directory]::CreateDirectory($parent)
    $token=[guid]::NewGuid().ToString('N')
    $temp=Join-Path $parent ('.nonapp-' + $token + '.tmp')
    $backup=Join-Path $parent ('.nonapp-' + $token + '.replaced.bak')
    $completed=$false
    try {
        [IO.File]::WriteAllBytes($temp,$Bytes)
        if ([IO.File]::Exists($Path)) { [IO.File]::Replace($temp,$Path,$backup) }
        else { [IO.File]::Move($temp,$Path) }
        $completed=$true
    } finally {
        if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) }
        if ($completed -and [IO.File]::Exists($backup)) { [IO.File]::Delete($backup) }
    }
}
