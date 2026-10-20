# NoNapp experimental Windows verification

> Do not use this proof of concept to protect unattended critical work. It is not yet an installed agent and has not been hardware-verified.

## Prerequisites
- Windows 10 or 11, .NET 10 SDK.
- Open PowerShell in the repository root.

```powershell
dotnet build .\src\NoNapp.Poc\NoNapp.Poc.csproj -c Release
dotnet run --project .\tests\NoNapp.Tests\NoNapp.Tests.csproj -c Release
```

## P01: Native power request

In one PowerShell window run:

```powershell
dotnet run --project .\src\NoNapp.Poc -- hold 90
```

In another run `powercfg /requests`. Verify a NoNapp request under SYSTEM while held, no NoNapp request after completion or Ctrl+C. DISPLAY must not be held by NoNapp.

## P03: BAT launched by double-click

Start `dotnet run --project .\src\NoNapp.Poc -- watch`. Run a long-duration BAT using Explorer or a shortcut to the BAT. Use `powercfg /requests` while running and after it exits. Test two simultaneous tasks and termination of one.

## Limits

Detection is heuristic and may miss short-running processes. Interactive PowerShell/CMD commands are not yet covered by the watcher alone. Shortcuts are tracked only via recognized launched processes, not by monitoring .lnk files. No autostart or installer yet. Record Windows version, privileges, results and `powercfg /a`; never commit sensitive arguments.
