#Requires -Version 5.1
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '../../installer/NoNapp.UpgradeReadiness.ps1')
$root=Join-Path $env:TEMP ('NoNapp-Readiness-'+[guid]::NewGuid().ToString('N'))
$install=Join-Path $root 'installed'
$hooks=Join-Path $root 'state'
$agent=Join-Path $install 'NoNapp.Agent.exe'
$cli=Join-Path $install 'NoNapp.Cli.exe'
try{
 [void][IO.Directory]::CreateDirectory($install)
 [IO.File]::WriteAllText($agent,'test agent')
 [IO.File]::WriteAllText($cli,'test cli')
 $script:run=@{Exists=$true;Value=('"'+$agent+'"')}
 $script:proc=@([pscustomobject]@{Path=$agent})
 $script:agentStatus='Agent: RUNNING'
 $read={return $script:run}
 $procs={return $script:proc}
 $statusProbe={param($exe) return $script:agentStatus}
 function Probe {
  return Test-NoNappUpgradeReadiness -InstallDir $install -HookStateRoot $hooks -ReadRunEntry $read -GetAgentProcesses $procs -GetAgentStatus $statusProbe
 }
 $baseline=Probe
 if(-not $baseline.Ready){throw ('Expected valid installation to pass. Reasons: ' + ($baseline.Reasons -join '; '))}
 # A short-name alias of the same existing Agent executable must be accepted.
 $script:run=@{Exists=$true;Value=('"'+$agent+'"')}
 $shortName=cmd.exe /D /C "for %I in (""$agent"") do @echo %~sI"
 if($LASTEXITCODE -eq 0 -and $shortName -and [IO.File]::Exists(($shortName | Select-Object -First 1).Trim())){
  $script:run=@{Exists=$true;Value=('"'+($shortName | Select-Object -First 1).Trim()+'"')}
  $shortResult=Probe
  if(-not $shortResult.Ready){throw ('Short-path alias was rejected: '+($shortResult.Reasons -join '; '))}
 }
 $script:run=@{Exists=$true;Value=('"'+$agent+'"')}
 $script:agentStatus='Agent: STOPPED'
 $script:proc=@()
 if(-not (Probe).Ready){throw 'Expected stopped installation to pass.'}
 $script:proc=@([pscustomobject]@{Path=$agent})
 if((Probe).Ready){throw 'Stopped/running mismatch was not blocked.'}
 $script:agentStatus='Agent: RUNNING'
 $script:proc=@([pscustomobject]@{Path=(Join-Path $root 'rogue.exe')})
 if((Probe).Ready){throw 'Other Agent path not blocked.'}
 $script:proc=@([pscustomobject]@{Path=$agent},[pscustomobject]@{Path=$agent})
 if((Probe).Ready){throw 'Duplicate processes not blocked.'}
 $script:proc=@([pscustomobject]@{Path=$agent})
 $script:run=@{Exists=$true;Value='"C:\other\NoNapp.Agent.exe"'}
 if((Probe).Ready){throw 'Customized Run key not blocked.'}
 $script:run=@{Exists=$false;Value=''}
 if(-not (Probe).Ready){throw 'Legitimate missing Run entry must be accepted.'}
 [void][IO.Directory]::CreateDirectory($hooks)
 [IO.File]::WriteAllText((Join-Path $hooks 'profile-example.json'),'{}')
 if((Probe).Ready){throw 'Managed PowerShell journal not blocked.'}
 [IO.File]::Delete((Join-Path $hooks 'profile-example.json'))
 [void][IO.Directory]::CreateDirectory((Join-Path $hooks 'Clink'))
 [IO.File]::WriteAllText((Join-Path $hooks 'Clink/clink-managed.json'),'{}')
 if((Probe).Ready){throw 'Managed Clink journal not blocked.'}
 [IO.File]::Delete((Join-Path $hooks 'Clink/clink-managed.json'))
 [IO.File]::Delete($cli)
 if((Probe).Ready){throw 'Missing installed CLI not blocked.'}
 Write-Host 'PASS: read-only upgrade preflight; valid, stopped, foreign PID, duplicate, custom startup, active hooks and missing CLI'
}finally{Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue}
