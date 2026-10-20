# NoNapp architecture — experimental

**Objective:** prevent inactivity system sleep only while a qualifying task is active, without keeping the monitor on or changing Windows power plans.

## Core components
- `NativePowerGuard`: owns one PowerCreateRequest handle; sets or clears PowerRequestSystemRequired.
- `TaskRegistry`: serializes active task transitions by PID + process creation timestamp; overlap holds a single Windows power request.
- `ProcessClassifier`: conservative classification by launcher command line; never re-executes observed commands or logs complete command lines.
- `ProcessWatcher`: experimental WMI start events, initial enumeration, exit signals and reconciliation.

## Planned integrations
- PowerShell interactive command boundaries: profile/PSReadLine integration; handle multiline editing, Ctrl+C, custom prompts and no-profile launches.
- CMD interactive command boundaries: optional Clink adapter, subject to proof-of-concept validation.
- Double-click BAT/PS1 and .lnk: observe launched processes; a .lnk is not a persistent process.
- Opt-in EXE rules: configured by executable identity, not a blanket keep-awake rule for all programs.
- Per-user auto-start agent, uninstall restoration, diagnostics, tray UI.

## Reliability and safety
Power request held iff the registry has one or more qualifying tasks; release on final completion. Monitor PID reuse, observer races, lost events and exits; independently reconcile liveness. Ignore idle shells. Avoid command-line logging to protect secrets. Windows Modern Standby and explicit/manual sleep can limit behavior.

## Validation gates
Windows CI build + deterministic registry tests are the baseline. A Windows physical or virtual user-session test must demonstrate `powercfg /requests` behavior under simultaneous tasks and unusual exits. Shipping install-once support requires further tests of interactive shells, shortcuts and login startup.
