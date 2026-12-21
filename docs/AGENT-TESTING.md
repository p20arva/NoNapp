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

## Results from real Windows testing (2026-10-21)

- Install/publish succeeded in non-elevated PowerShell.
- `doctor`: `Agent: RUNNING`, `Login auto-start: CONFIGURED`, `Agent executable: FOUND`, `Error log: none`.
- `status`: `Agent: RUNNING`.
- Elevated `powercfg /requests` displayed `SYSTEM: [PROCESS] ...NoNapp.Agent.exe` with the NoNapp reason, and `DISPLAY: None` during the test.
- **Idle-release PASS (follow-up, 2026-10-21):** CLI `status` reported `Agent: RUNNING`, while elevated `powercfg /requests` showed `SYSTEM: None`, `DISPLAY: None`, and no requests in other categories. Together with the earlier active-request snapshots, this verifies the expected active→idle transition in the manual scenario.
- **CLI lifecycle PASS (2026-10-21):** in a normal PowerShell the user observed `stop` → stopped; `status` → `STOPPED`; `start` → started; `status` → `RUNNING`. No reinstall or reboot needed.
- **Login startup positive but timing uncertain:** after reboot, `doctor` first showed `STOPPED` and later `RUNNING` without manual `start`. Process started at 12:57:21 and OS booted at 12:54:54; logon time not known, so 147 seconds is not evidence of agent startup delay.
- **Still pending:** double-click BAT, shortcut, overlapping-job, strict single-instance, and uninstall verification.

## Check background behavior
1. Close the PowerShell used for installation. `status` should still report RUNNING from a new shell.
2. Double-click `examples\test-long.bat` and run `powercfg /requests` from an **elevated** terminal while active. Look for `NoNapp.Agent.exe` under SYSTEM.
3. **PASS (2026-10-21):** After recognized work finished, with agent still reporting RUNNING, elevated `powercfg /requests` showed no SYSTEM request. Repeat when testing shortcuts and simultaneous jobs.
4. **PASS (2026-10-21):** `stop`, `status`, `start`, `status` returned stopped → STOPPED → started → RUNNING. Starting twice and counting unique processes still requires verification.
5. Log out and back in only if autostart was explicitly installed; verify `status`.
6. Repeat with a `.lnk` pointing to `test-long.bat`, then with overlapping scripts.

## Uninstall and reinstall

1. Finish protected work and close other PowerShell and CMD windows. Run the installed CLI's `doctor` and the hook manager's `Status` action. Record the paths, running state and login startup setting.
2. Save an independent copy of the Agent and CLI, their SHA-256 hashes, the `NoNapp` value under `HKCU:\Software\Microsoft\Windows\CurrentVersion\Run`, and any managed PowerShell profiles, Clink registration, and hook journals. Keep existing recovery checkpoints and profile backups.
3. If persistent hooks are enabled, run `installer/Manage-NoNappPersistentHooks.ps1 -Action Disable`. Verify that the NoNapp hook entries are gone and that third-party CMD AutoRun is intact.
4. Stop the installed Agent with its CLI. Run `installer/Uninstall-NoNapp.ps1` and verify that the Agent process, managed executables, and `NoNapp` Run value are gone. Logs, recovery checkpoints, profile backups and unrelated files stay available.
5. Run `installer/Install-NoNapp.ps1`. Use `-SkipAutoStart` if the original installation had login startup disabled. Verify `doctor`, then re-enable persistent hooks only if they were enabled before. Test in newly opened shells. To verify login startup, sign in again and check that the Agent is running before invoking `start`.

If uninstall reports `Rollback completed`, verify the original executable hashes and the prior startup and running state before retrying. If hook disable reports the same result, check the profile bytes, Clink scripts registration and CMD AutoRun. If either reports `ROLLBACK INCOMPLETE`, retain the independent backup and any `.uninstall-*` staging directory. Resolve the file lock or permissions error and stop the verified installed Agent before restoring missing executables from the backup. Restore only the recorded `NoNapp` Run value and only the NoNapp-managed hook configuration. Verify the hashes, startup and `doctor` before retrying. Keep `%LOCALAPPDATA%\NoNapp\agent-errors.log` local if it contains machine information.

### Issue #7 validation

On 2026-12-21, a controlled live test verified removal, clean reinstall and preservation of recovery data. Elevated `powercfg /requests` confirmed acquire/release of the SYSTEM request in PowerShell 7, Windows PowerShell 5.1 and CMD/Clink. After reboot, Explorer launched the reinstalled Agent from the configured Run value.

The isolated CI tests cover active or orphaned hook markers, mismatched and duplicate Agent processes, missing executables, foreign startup commands, stop failures, locked binaries, failed startup writes, interrupted Clink disable and clean reinstall rollback. They verify the original state after faults and repeat successful removals to check idempotence. The hosted Windows runner also exercises install, upgrade, fault rollback and uninstall with real self-contained executables in disposable paths.
