# Phase 4: background agent manual test (experimental)

The Phase 4 implementation is on the feature branch until Windows build, integration and uninstall verification. The current process poller is still not a complete interactive PowerShell/CMD hook. Do not use for unattended critical jobs.

## Prerequisites
Windows 10/11 x64, .NET 10 SDK. Use **normal PowerShell** for NoNapp; an **elevated PowerShell** only for `powercfg /requests`.

```powershell
git fetch origin
git switch feature/background-agent-autostart
dotnet build .\src\NoNapp.Agent\NoNapp.Agent.csproj -c Release
dotnet build .\src\NoNapp.Cli\NoNapp.Cli.csproj -c Release
```

## Install (per-user; opts in to autostart)

```powershell
.\installer\Install-NoNapp.ps1
& "$env:LOCALAPPDATA\Programs\NoNapp\NoNapp.Cli.exe" doctor
& "$env:LOCALAPPDATA\Programs\NoNapp\NoNapp.Cli.exe" status
```

Optional `-SkipAutoStart` avoids adding login startup. The installer publishes self-contained `win-x64` executables to the user's `%LOCALAPPDATA%\Programs\NoNapp`, sets **only** `HKCU\Software\Microsoft\Windows\CurrentVersion\Run\NoNapp`, and starts the agent once.

## Check background behavior
1. Close the PowerShell used for installation. `status` should still report RUNNING from a new shell.
2. Double-click `examples\test-long.bat` and run `powercfg /requests` from an **elevated** terminal while active. Look for `NoNapp.Agent.exe` under SYSTEM.
3. After job exits and at least two polling cycles (4 seconds), run elevated `powercfg /requests` again. Verify NoNapp request is gone.
4. `NoNapp.Cli.exe start` twice should not create multiple instances; `stop` should release request.
5. Log out and back in only if autostart was explicitly installed; verify `status`.
6. Repeat with a `.lnk` pointing to `test-long.bat`, then with overlapping scripts.

## Uninstall

```powershell
.\installer\Uninstall-NoNapp.ps1
```

After removal, verify `HKCU:\Software\Microsoft\Windows\CurrentVersion\Run` no longer has `NoNapp`. Do **not** delete unrelated Run values. Existing Windows power plan is unchanged.

If the agent fails, check `%LOCALAPPDATA%\NoNapp\agent-errors.log` but do not upload logs containing sensitive machine information.
