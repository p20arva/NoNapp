# NoNapp

**Your tasks run. Your PC stays awake.**

NoNapp is an **experimental** Windows utility to prevent inactivity-triggered system sleep *while recognized jobs execute*, and release the request afterward. It should eventually be an install-once tool for interactive PowerShell/CMD, scripts, BAT/CMD launched by double-click, Windows shortcuts and chosen executables.

> **Current stage:** experimental Windows preview. The Windows power-request Agent, per-user login startup, installer, process watcher, and opt-in PowerShell and CMD integration are in `main`. Windows 11 testing covered Windows PowerShell 5.1, PowerShell 7.6.9, and CMD with Clink 1.9.35.

## Install on Windows

Download `NoNapp-<version>-windows-x64-setup.exe` from [GitHub Releases](https://github.com/p20arva/NoNapp/releases). The installer includes the runtime and installs for the current user. Select whether the Agent should start at Windows sign-in. The Agent starts once after installation. Remove NoNapp through **Settings → Apps → Installed apps**.

This preview targets x64 Windows. Shell hooks are opt-in. Before upgrading or uninstalling, finish protected work and disable any managed hooks. The setup executable is unsigned. The release includes `SHA256SUMS.txt` for download verification.

```powershell
& "$env:LOCALAPPDATA\Programs\NoNapp\NoNapp.Cli.exe" doctor
```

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


## Experimental persistent shell integration

Install the Agent and CLI before enabling the hooks. See the [shell hook testing and rollout log](docs/SHELL-HOOKS-POC.md) for tested behavior.

Clink is a separate dependency for CMD integration. Run the following in Windows PowerShell 5.1 or PowerShell 7. When working from source, substitute `./installer/Manage-NoNappPersistentHooks.ps1` for the installed manager.

```powershell
$manager = "$env:LOCALAPPDATA\Programs\NoNapp\support\installer\Manage-NoNappPersistentHooks.ps1"
& $manager -Action Status

# Opt in for NEW PowerShell/CMD ConsoleHost sessions.
& $manager -Action Enable -ClinkExe 'C:\Program Files (x86)\clink\clink_x64.exe'

# Remove only the managed PowerShell profile blocks and Clink scripts.
& $manager -Action Disable
```

The `-ClinkExe` example is installation-specific: use an **existing executable in the matching Clink installation directory**. Existing CMD AutoRun commands are accepted only if they match a recognized standalone Clink launcher for that same installation; arbitrary or combined commands are rejected instead of overwritten. PowerShell profile backups and manager journals are kept for safer reversibility. Restart shells to test the newly enabled or disabled hooks. Disable managed hooks **before** any NoNapp upgrade or uninstall.

### What is verified

- Real Windows PowerShell 5.1 and PowerShell 7.6.9: persistent hook autoload, `Start-Sleep` raises and releases the SYSTEM power request; `DISPLAY` stays unaffected.
- Real CMD / Clink 1.9.35: a long `timeout` raises and releases the SYSTEM power request.
- Real PowerShell 7: Ctrl+C interruption releases the request.
- Real Windows reboot: installed Agent auto-starts and the PowerShell 7 hook continues working. An independent `pwsh.exe -NoProfile` measuring console confirmed `SYSTEM: None` before and after a command.
- Real persistent hooks Enable → Disable → Enable: PowerShell and CMD runtime checks passed again after reactivation; existing Clink AutoRun remained unchanged during Disable.

The [Recovery Apply](#production-recovery-apply) round trip and the [uninstall/reinstall lifecycle](docs/AGENT-TESTING.md#uninstall-and-reinstall) passed on an installed Windows system. Broader Windows compatibility remains a release gate.

## Product roadmap

- [Proposed architecture](docs/ARCHITECTURE.md)
- [PoC test plan](docs/POC-TESTING.md)

The prototype requests `PowerRequestSystemRequired` **only**, so it does not intentionally prevent the display from turning off. No permanent power-plan modification is made. Manual sleep and some Modern Standby/battery scenarios are not overridden.

### Experimental detection scope

- Watcher: long-running `cmd.exe /c <something.bat|cmd>`, `pwsh.exe/powershell.exe -File <script.ps1>`, and `python.exe/py.exe <script.py>` where process metadata is accessible.
- Windows shortcuts may work **only** when their launched target matches one of these patterns; arbitrary GUI applications are not blanket-protected.
- Interactive PowerShell 5.1/7 and CMD/Clink shell hooks, per-user Agent auto-start, and install/uninstall scripts are available in this preview. The shell hooks are **opt-in**, not silently installed as part of installing the Agent. The full range of custom prompts, remoting, shortcuts, generic executables, reliable descendant tracking, and all interrupted/crash scenarios remains unverified; GUI/tray and arbitrary executable rules are not part of the validated scope.

## License

The [NoNapp Free Distribution License 1.0](LICENSE) permits use, modification, and redistribution at no charge.
Paid redistribution or inclusion in a paid product or service requires a separate written commercial license. [Contact the maintainer through GitHub Issues](https://github.com/p20arva/NoNapp/issues) to discuss terms and pricing.

Earlier versions distributed under MIT retain their MIT permissions.

## Production recovery Apply

`installer/Recovery-NoNapp.ps1` provides read-only `List` and `Preview` actions and an explicitly authorized `Apply` action. Finish protected work, make an independent backup, and preview the selected checkpoint before starting recovery.

- List and Preview remain read-only.
- Apply needs an exact lowercase checkpoint ID, explicit -AllowAgentInterruption and case-sensitive -Confirmation matching RESTORE plus the ID.
- The installed Agent must already be STOPPED. Production Apply refuses to interrupt an active Agent or working shell.
- Managed PowerShell and Clink hooks must be disabled; unexpected profile markers and Clink script fragments block recovery.
- Other supported command interpreter processes must be closed; unknown or uninspectable process state blocks recovery.
- The engine creates a durable previous-version safety checkpoint, then rechecks both checkpoint integrity and readiness before copying files.
- During executable replacement, Recovery owns the existing per-logon-session NoNapp Agent singleton mutex, blocking other compatible Agent instances from starting. The lease is released before the deliberate restored-Agent start, including its failure/rollback paths. Separate-process tests cover contention, reentrant acquisition and release.
- If startup fails, Recovery attempts to reacquire the singleton before restoring the previous files and startup entry. If the mutex is owned elsewhere, the transaction preserves backups and reports `ROLLBACK INCOMPLETE`. Fault-injection tests cover silent failure, a thrown error, an error after startup, and mutex contention.
- The restored binary hashes, login startup, process path and running state are verified. Incomplete rollback retains diagnostics and backups.
- Public entrypoint uses fixed current-user installation and recovery paths. It does not edit the Windows power plan.

The mutex coordinates compatible NoNapp Agent instances during file replacement. Keep other interpreters closed until recovery finishes. The Agent takes ownership of the mutex when it starts.

On 2026-12-21, a controlled smoke test restored an older checkpoint on the installed Windows system and then restored the original version. Both operations verified the Agent and CLI hashes, the login startup registry value, and the running Agent's executable path. The original profiles, Clink hooks, and CMD AutoRun were verified after hook reactivation. Both operations retained safety checkpoints. See [Issue #6](https://github.com/p20arva/NoNapp/issues/6).
