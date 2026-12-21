#Requires -Version 5.1
[CmdletBinding()]
param(
 [ValidateSet('Status','Enable','Disable','PreviewDisable')][string]$Action='Status',
 [Parameter(Mandatory)][string]$ScriptsDirectory,
 [string]$CliPath,
 [string]$StateRoot
)
$ErrorActionPreference='Stop'
$dir=[IO.Path]::GetFullPath($ScriptsDirectory)
$root=if($StateRoot){[IO.Path]::GetFullPath($StateRoot)}else{Join-Path $env:LOCALAPPDATA 'NoNapp\ShellHooks\Clink'}
$target=Join-Path $dir 'nonapp-managed.lua'
$journal=Join-Path $root 'clink-managed.json'
$state=if([IO.File]::Exists($journal)){Get-Content -LiteralPath $journal -Raw|ConvertFrom-Json}else{$null}
if($Action -eq 'Status'){
 if(-not $state){if([IO.File]::Exists($target)){Write-Warning 'Unmanaged file exists.'}else{Write-Output 'NoNapp Clink: DISABLED'}}
 elseif($state.Target -ne $target){Write-Warning 'Different directory is managed.'}
 elseif(-not [IO.File]::Exists($target)){Write-Warning 'Managed script missing.'}
 elseif((Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash -ne $state.Hash){Write-Warning 'Managed script modified.'}
 else{Write-Output 'NoNapp Clink: ENABLED'}
 return
}
if($Action -eq 'Enable'){
 if($state){
  if($state.Target -ne $target){throw 'Another scripts directory is managed.'}
  if(-not [IO.File]::Exists($target)){throw 'Managed script missing.'}
  if((Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash -ne $state.Hash){throw 'Managed script changed.'}
  Write-Host 'NoNapp Clink: already enabled.';return
 }
 if(-not [IO.Directory]::Exists($dir)){throw 'Specify an existing Clink scripts directory.'}
 if([IO.File]::Exists($target)){throw 'Existing target belongs to someone else; refusing overwrite.'}
 if(-not $CliPath){throw 'Enable requires -CliPath.'}
 $cli=[IO.Path]::GetFullPath($CliPath)
 if(-not [IO.File]::Exists($cli)){throw 'CLI executable not found.'}
 if($cli.Contains(']=]')){throw 'CLI path contains unsupported Lua delimiter.'}
 $source=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../clink/nonapp.lua'))
 $template=[IO.File]::ReadAllText($source)
 $marker='local embedded_cli = nil -- NONAPP_MANAGED_CLI_PATH'
 if(-not $template.Contains($marker)){throw 'Missing Lua managed path template marker.'}
 $replacement='local embedded_cli = [=[' + $cli + ']=] -- NONAPP_MANAGED_CLI_PATH'
 $body='-- NoNapp managed Clink integration v1'+[Environment]::NewLine+$template.Replace($marker,$replacement)
 [void][IO.Directory]::CreateDirectory($root)
 $temp=Join-Path $dir ('.nonapp-'+[guid]::NewGuid().ToString('N')+'.tmp')
 try{
  [IO.File]::WriteAllText($temp,$body,(New-Object System.Text.UTF8Encoding($false)))
  if([IO.File]::Exists($target)){throw 'Target appeared; refusing overwrite.'}
  [IO.File]::Move($temp,$target)
  $metadata=[ordered]@{Target=$target;Hash=(Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash;CliPath=$cli}|ConvertTo-Json
  $journalTemp=Join-Path $root ('.journal-'+[guid]::NewGuid().ToString('N')+'.tmp')
  try{
   [IO.File]::WriteAllText($journalTemp,$metadata,[Text.Encoding]::UTF8)
   if([IO.File]::Exists($journal)){throw 'Journal appeared; refusing overwrite.'}
   [IO.File]::Move($journalTemp,$journal)
  }finally{if([IO.File]::Exists($journalTemp)){[IO.File]::Delete($journalTemp)}}
 }finally{if([IO.File]::Exists($temp)){[IO.File]::Delete($temp)}}
 Write-Host 'NoNapp Clink: ENABLED. Clink configuration unchanged.';return
}
if(-not $state){
 if([IO.File]::Exists($target)){throw 'Unmanaged target exists; refusing deletion.'}
 if($Action -eq 'Disable'){Write-Host 'NoNapp Clink: already disabled.'};return
}
if($state.Target -ne $target){throw 'Journal points to a different scripts folder.'}
if(-not [IO.File]::Exists($target)){throw 'Managed script missing; journal retained.'}
if((Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash -ne $state.Hash){throw 'Managed Lua changed; refusing deletion.'}
if($Action -eq 'PreviewDisable'){
 [pscustomobject]@{Path=$target;Before=[IO.File]::ReadAllBytes($target);After=$null}
 [pscustomobject]@{Path=$journal;Before=[IO.File]::ReadAllBytes($journal);After=$null}
 return
}
[IO.File]::Delete($target)
[IO.File]::Delete($journal)
Write-Host 'NoNapp Clink: DISABLED; only managed Lua removed.'
