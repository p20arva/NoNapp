# NoNapp experimental Windows verification

> Do not use this proof of concept to protect unattended critical work. It is not yet an installed agent. The *native sleep request* was manually observed on Windows in a prior Phase 2 ZIP build, but automatic detection and the current GitHub source remain unverified.

## Prerequisites
- Windows 10 or 11, .NET 10 SDK.
- Open a **standard (non-elevated) PowerShell** in a checkout of `https://github.com/p20arva/NoNapp` (not the separate Phase 2 ZIP directory).
- **Run `powercfg /requests` only in a separate elevated (Administrator) PowerShell/Terminal.** On this Windows installation, a normal PowerShell prints `This command requires administrator privileges and must be executed from an elevated command prompt.` This is a permission requirement of the diagnostic command—not a NoNapp failure or a reason to run the NoNapp watcher as Administrator.
- To open an elevated window: Win+X → Terminal (Admin), then `powercfg /requests`.

```powershell
dotnet build .\src\NoNapp.Poc\NoNapp.Poc.csproj -c Release
dotnet run --project .\tests\NoNapp.Tests\NoNapp.Tests.csproj -c Release
```

## P01: Native power request

In one PowerShell window run:

```powershell
dotnet run --project .\src\NoNapp.Poc -- hold 90
```

In a separate **Administrator** PowerShell run `powercfg /requests`. Verify a NoNapp request under SYSTEM while held, **no** NoNapp request after completion or Ctrl+C. DISPLAY must not be held by NoNapp.

**Previous observation (2026-10-20):** User ran the original Phase 2 PoC ZIP with .NET SDK 10.0.402. During `hold 90`, SYSTEM listed `NoNapp.Poc.exe` with reason `NoNapp PoC: a recognized task is running`; DISPLAY was `None`. The console later reported release. An independent after-exit `powercfg /requests` result is not yet recorded. The GitHub source has differences from this ZIP: repeat P01 from this checkout.

## P03: BAT launched by double-click

Start `dotnet run --project .\src\NoNapp.Poc -- watch`. Double-click `examples\test-long.bat` in Explorer, or a Windows shortcut pointing to this BAT. Use `powercfg /requests` from an **elevated Administrator PowerShell** while running and after it exits. Keep the watcher and BAT at normal user privileges.

Record:
1. Whether `[start] batch` appears in the watcher console.
2. Whether SYSTEM contains a NoNapp request during BAT execution.
3. Whether both watcher count and SYSTEM request return to idle after BAT finishes.
4. Whether two simultaneous BAT windows keep one SYSTEM request until both finish.

## Limits

Detection is heuristic and may miss short-running processes. Interactive PowerShell/CMD commands are not yet covered by the watcher alone. Shortcuts are tracked only via recognized launched processes, not by monitoring .lnk files. No autostart or installer yet. Record Windows version, privileges, results and `powercfg /a`; never commit sensitive arguments.
