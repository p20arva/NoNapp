#Requires -Version 5.1
# Recognize a pre-existing standalone Clink CMD AutoRun without changing registry.
function Test-NoNappClinkAutoRun {
 [CmdletBinding()]
 param(
  [Parameter(Mandatory)][string]$AutoRun,
  [Parameter(Mandatory)][string]$ClinkExe
 )
 $exeName=[IO.Path]::GetFileName($ClinkExe)
 if($exeName -notmatch '^(?:clink|clink_x64|clink_x86)\.(?:exe|bat)$'){return $false}
 # Quoted full path to clink.bat, inject --autorun, optional --profile.
 # Reject extra switches, chained commands, redirection and foreign launchers.
 $pattern='^\s*"(?<launcher>[A-Za-z]:\\[^"]*\\clink\.bat)"\s+inject\s+--autorun(?:\s+--profile\s+(?:"[^"]+"|[^\s"&|<>^]+))?\s*$'
 $match=[regex]::Match($AutoRun,$pattern,[Text.RegularExpressions.RegexOptions]::IgnoreCase)
 if(-not $match.Success){return $false}
 try{
  $launcher=[IO.Path]::GetFullPath($match.Groups['launcher'].Value)
  $exe=[IO.Path]::GetFullPath($ClinkExe)
  if(-not [IO.File]::Exists($launcher)){return $false}
  $left=[IO.Path]::GetDirectoryName($launcher).TrimEnd('\')
  $right=[IO.Path]::GetDirectoryName($exe).TrimEnd('\')
  return [string]::Equals($left,$right,[StringComparison]::OrdinalIgnoreCase)
 }catch{return $false}
}
