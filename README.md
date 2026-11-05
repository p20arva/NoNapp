# NoNapp

**Your tasks run. Your PC stays awake.**

NoNapp is an **experimental** Windows utility to prevent inactivity-triggered system sleep *while recognized jobs execute*, and release the request afterward. It should eventually be an install-once tool for interactive PowerShell/CMD, scripts, BAT/CMD launched by double-click, Windows shortcuts and chosen executables.

> **Current stage:** experimental development, not yet a public release. The native power-request agent, per-user login autostart, self-contained Windows installer, experimental process watcher, and opt-in persistent PowerShell/CMD integrations are implemented on the `feature/interactive-shell-hooks` branch. Real Windows 11 testing confirms automatic sleep-request acquire/release for ordinary commands in Windows PowerShell 5.1, PowerShell 7.6.9 and CMD with Clink 1.9.35, including Ctrl+C in PowerShell 7 and normal behavior after reboot. These are observed test cases, **not a guarantee that all commands, launch methods or Windows configurations are covered**.

## Quick start for developers

Prerequisite: Windows 10/11 and [.NET 10 SDK](https://dotnet.microsoft.com/en-us/download/dotnet/10.0).

```powershell
dotnet build .\src\NoNapp.Poc\NoNapp.Poc.csproj -c Release
dotnet run --project .\tests\NoNapp.Tests\NoNapp.Tests.csproj -c Release
# P01: Prevent sleep for 90 seconds (Ctrl+C stops early):
dotnet run --project .\src\NoNapp.Poc -- hold 90
# P03: EXPERIMENTAL watcher for certain process launches:
dotnet run --project .\src\NoNapp.Poc -- watch
```

For Windows manual verification see the [PoC testing instructions](docs/POC-TESTING.md), [agent tests](docs/AGENT-TESTING.md), and the [interactive shell hooks test log](docs/SHELL-HOOKS-POC.md). Verify the system power request with `powercfg /requests` in a separate **elevated PowerShell started with `-NoProfile`** while a task runs, then repeat after it exits. Without `-NoProfile`, the measuring shell's own NoNapp hook may briefly trigger a SYSTEM request.


## Experimental persistent shell integration (feature branch)

**Developer/tester setup, not a public one-click release.** The installed Agent and CLI must first be upgraded together to feature-compatible binaries using the recovery-aware installer and its readiness checks. Do not overwrite binaries while jobs are active. See the [shell hook testing and rollout log](docs/SHELL-HOOKS-POC.md) before enabling anything.

Clink is a separate dependency for CMD integration. From a Windows PowerShell 5.1 or PowerShell 7 console in the repository directory, after the correct Agent/CLI installation and Clink verification, the opt-in manager supports:

```powershell
# Read-only: inspect managed PowerShell and CMD/Clink integration.
.\installer\Manage-NoNappPersistentHooks.ps1 -Action Status

# Opt in for NEW PowerShell/CMD ConsoleHost sessions.
.\installer\Manage-NoNappPersistentHooks.ps1 -Action Enable -ClinkExe 'C:\Program Files (x86)\clink\clink_x64.exe'

# Remove only the managed PowerShell profile blocks and Clink scripts.
.\installer\Manage-NoNappPersistentHooks.ps1 -Action Disable
```

The `-ClinkExe` example is installation-specific: use an **existing executable in the matching Clink installation directory**. Existing CMD AutoRun commands are accepted only if they match a recognized standalone Clink launcher for that same installation; arbitrary or combined commands are rejected instead of overwritten. PowerShell profile backups and manager journals are kept for safer reversibility. Restart shells to test the newly enabled or disabled hooks. Disable managed hooks **before** any NoNapp upgrade or uninstall.

### What is verified

- Real Windows PowerShell 5.1 and PowerShell 7.6.9: persistent hook autoload, `Start-Sleep` raises and releases the SYSTEM power request; `DISPLAY` stays unaffected.
- Real CMD / Clink 1.9.35: a long `timeout` raises and releases the SYSTEM power request.
- Real PowerShell 7: Ctrl+C interruption releases the request.
- Real Windows reboot: installed Agent auto-starts and the PowerShell 7 hook continues working. An independent `pwsh.exe -NoProfile` measuring console confirmed `SYSTEM: None` before and after a command.
- Real persistent hooks Enable → Disable → Enable: PowerShell and CMD runtime checks passed again after reactivation; existing Clink AutoRun remained unchanged during Disable.

Production recovery restore, all uninstall/upgrade edge cases, and broad cross-device compatibility remain **release gates**, not claims of completion. The GitHub pull request remains Draft pending review and explicit approval.

## Product roadmap

- [Product requirements](docs/REQUIREMENTS.md)
- [Proposed architecture](docs/ARCHITECTURE.md)
- [PoC test plan](docs/POC-TESTING.md)

The prototype requests `PowerRequestSystemRequired` **only**, so it does not intentionally prevent the display from turning off. No permanent power-plan modification is made. Manual sleep and some Modern Standby/battery scenarios are not overridden.

### Experimental detection scope

- Watcher: long-running `cmd.exe /c <something.bat|cmd>`, `pwsh.exe/powershell.exe -File <script.ps1>`, and `python.exe/py.exe <script.py>` where process metadata is accessible.
- Windows shortcuts may work **only** when their launched target matches one of these patterns; arbitrary GUI applications are not blanket-protected.
- Interactive PowerShell 5.1/7 and CMD/Clink shell hooks, per-user Agent auto-start, and install/uninstall scripts are present in the feature branch. The shell hooks are **opt-in**, not silently installed as part of installing the Agent. The full range of custom prompts, remoting, shortcuts, generic executables, reliable descendant tracking, and all interrupted/crash scenarios remains unverified; GUI/tray and arbitrary executable rules are not part of the validated scope.

## License

MIT — see [LICENSE](LICENSE).


## Production recovery Apply (Issue #6 — experimental branch)

The feature branch adds a separately opted-in production recovery action to the existing recovery command. This is NOT approved for use on a working machine until isolated tests and controlled operator acceptance are complete.

- List and Preview remain read-only.
- Apply needs an exact lowercase checkpoint ID, explicit -AllowAgentInterruption and case-sensitive -Confirmation matching RESTORE plus the ID.
- The installed Agent must already be STOPPED. Production Apply refuses to interrupt an active Agent or working shell.
- Managed PowerShell and Clink hooks must be disabled; unexpected profile markers and Clink script fragments block recovery.
- Other supported command interpreter processes must be closed; unknown or uninspectable process state blocks recovery.
- The engine creates a durable previous-version safety checkpoint, then rechecks both checkpoint integrity and readiness before copying files.
- During executable replacement, Recovery owns the existing per-logon-session NoNapp Agent singleton mutex, blocking other compatible Agent instances from starting. The lease is released before the deliberate restored-Agent start, including its failure/rollback paths. Separate-process tests cover contention, reentrant acquisition and release.
- If the restored Agent fails to start (including a silent non-start), Recovery attempts to reacquire the singleton before rollback. The shared transaction invokes a fail-closed rollback-file guard before copying old binaries and restoring startup configuration; if the mutex is owned elsewhere, the transaction preserves backups and reports ROLLBACK INCOMPLETE. Fault-injection tests cover silent, throwing and mutex-contended startup.
- The restored binary hashes, login startup, process path and running state are verified. Incomplete rollback retains diagnostics and backups.
- Public entrypoint uses fixed current-user installation and recovery paths. It does not edit the Windows power plan.

The mutex lock is cooperative protection for NoNapp Agent startup only, not a system-wide process-creation lock. It does not prevent third-party scripts or commands from starting, nor eliminate all races once the lease is released for the restored Agent to start. The admission check remains conservative, and a production smoke test is required before release.

See https://github.com/p20arva/NoNapp/issues/6 .
