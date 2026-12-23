[Setup]
AppId={{FC311DEE-137B-497E-98A3-1C8509002DA3}
AppName=NoNapp
AppVersion={#ReleaseVersion}
AppVerName=NoNapp {#ReleaseVersion}
AppPublisher=NoNapp contributors
AppPublisherURL=https://github.com/p20arva/NoNapp
AppSupportURL=https://github.com/p20arva/NoNapp/issues
DefaultDirName={localappdata}\Programs\NoNapp
DisableDirPage=yes
UsePreviousAppDir=no
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64os
ArchitecturesInstallIn64BitMode=x64os
MinVersion=10.0.19045
WizardStyle=modern
LicenseFile={#PackageRoot}\support\LICENSE.txt
OutputBaseFilename=NoNapp-{#ReleaseVersion}-windows-x64-setup
Compression=lzma2
SolidCompression=yes
CloseApplications=no
RestartApplications=no
AllowCancelDuringInstall=no
SetupLogging=yes
UninstallLogging=yes
UninstallDisplayIcon={app}\NoNapp.Agent.exe

[Tasks]
Name: "autostart"; Description: "Start NoNapp when I sign in to Windows"

[Files]
Source: "{#PackageRoot}\NoNapp-payload.zip"; Flags: dontcopy
Source: "Deploy-Package.ps1"; Flags: dontcopy
Source: "{#PackageRoot}\support\*"; DestDir: "{app}\support"; Flags: recursesubdirs ignoreversion

[Code]
function SetProcessEnvironment(const Name, Value: String): Boolean;
  external 'SetEnvironmentVariableW@kernel32.dll stdcall';

function RunNoNappScript(const ScriptPath, Arguments: String): String;
var
  ExitCode, I: Integer;
  PreviousModulePath: String;
  Output: TExecOutput;
begin
  Result := '';
  PreviousModulePath := GetEnv('PSModulePath');
  // Setup can inherit PowerShell 7 module paths from the shell that launched it.
  if not SetProcessEnvironment('PSModulePath', ExpandConstant('{sys}\WindowsPowerShell\v1.0\Modules')) then
  begin
    Result := 'Could not configure Windows PowerShell system modules.';
    Exit;
  end;
  try
    if not ExecAndCaptureOutput(ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe'),
      '-NoLogo -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "' +
      ScriptPath + '" ' + Arguments, ExtractFileDir(ScriptPath), SW_HIDE,
      ewWaitUntilTerminated, ExitCode, Output) then
    begin
      Result := 'Could not start Windows PowerShell (' + IntToStr(ExitCode) + ').';
      Exit;
    end;
  finally
    SetProcessEnvironment('PSModulePath', PreviousModulePath);
  end;
  for I := 0 to GetArrayLength(Output.StdOut) - 1 do
    Log(Output.StdOut[I]);
  for I := 0 to GetArrayLength(Output.StdErr) - 1 do
    Log(Output.StdErr[I]);
  if ExitCode <> 0 then
  begin
    Result := 'NoNapp could not complete this operation (exit ' + IntToStr(ExitCode) + ').';
    for I := 0 to GetArrayLength(Output.StdErr) - 1 do
      Result := Result + #13#10 + Output.StdErr[I];
  end;
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  StartupMode: String;
begin
  if CompareText(ExpandConstant('{app}'), ExpandConstant('{localappdata}\Programs\NoNapp')) <> 0 then
  begin
    Result := 'NoNapp must be installed in its per-user Programs folder.';
    Exit;
  end;
  if WizardIsTaskSelected('autostart') then
    StartupMode := 'Enabled'
  else
    StartupMode := 'Disabled';
  ExtractTemporaryFile('NoNapp-payload.zip');
  ExtractTemporaryFile('Deploy-Package.ps1');
  Result := RunNoNappScript(ExpandConstant('{tmp}\Deploy-Package.ps1'), '-LoginStartup ' + StartupMode);
end;

function InitializeUninstall(): Boolean;
var
  Problem: String;
begin
  Problem := RunNoNappScript(ExpandConstant('{app}\support\installer\Uninstall-NoNapp.ps1'), '');
  Result := Problem = '';
  if not Result then
    SuppressibleMsgBox(Problem, mbError, MB_OK, IDOK);
end;
