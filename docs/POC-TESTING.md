# NoNapp experimental Windows verification

> Do not use this proof of concept to protect unattended critical work. It is not yet an installed agent. Native request acquisition, automatic BAT/Python recognition, and post-task release have now been observed on Windows. Double-click/shortcut and overlapping-job validations remain incomplete.

## Prerequisites
- Windows 10 or 11, .NET 10 SDK.
- Open **standard non-elevated PowerShell** in a checkout of `https://github.com/p20arva/NoNapp`.
- Run `powercfg /requests` only in a separate **Administrator** PowerShell (Win+X → Terminal Admin); on this user's machine it rejects non-elevated execution. NoNapp watcher itself runs without administrator rights.

```powershell
dotnet build .\src\NoNapp.Poc\NoNapp.Poc.csproj -c Release
dotnet run --project .\tests\NoNapp.Tests\NoNapp.Tests.csproj -c Release
```

## P01: Native power request

Normal shell:

```powershell
dotnet run --project .\src\NoNapp.Poc -- hold 90
```

Administrator shell: `powercfg /requests`, first during hold then **after it completes**. Expect `SYSTEM` NoNapp during and `SYSTEM: None` (absent other apps' requests) afterward; `DISPLAY` should stay None from NoNapp.

**Observed (2026-10-20):** original Phase 2 ZIP binary showed NoNapp PoC reason under SYSTEM during hold; console reported release. Separate after-exit check is not documented.

## P02: Automatic discovery via normal-user watcher

Normal shell #1:

```powershell
dotnet run --project .\src\NoNapp.Poc -- watch
```

Normal shell #2, from repository root:

```powershell
cmd /c ".\examples\test-long.bat"
```

Elevated shell #3: run `powercfg /requests` while the BAT is executing, **then run it again after the watcher prints `[end] ... active=0` and no other recognized jobs are running.** Capture both. If other jobs start immediately, run only the BAT test with other Python jobs paused.

**Observed (2026-10-20):** watcher reported `[start] batch` / `[end]`, plus six Python script start/end pairs. Elevated `powercfg /requests` changed from `SYSTEM: None` to `SYSTEM` NoNapp process request while work was active; `DISPLAY: None`. A follow-up elevated PowerShell 7.6.7 check on 2026-10-21, performed after the watcher reported `active=0`, showed **`SYSTEM: None`** and **`DISPLAY: None`**. This supports request release, assuming the watcher remained running as instructed. This observation confirms working recognition, power-request acquisition and subsequent release in the tested scenario, not every BAT launch method.

## P03: Double-click BAT and Windows shortcut

Repeat P02 with `examples\test-long.bat` launched from Explorer by double-click, then through a `.lnk` pointing to the BAT. Confirm `[start] batch` and SYSTEM during, then `active=0` and `SYSTEM: None` afterward.

## P04: Two overlapping tasks

Run two copies of `examples\test-long.bat` at staggered times while watcher is active. SYSTEM should remain requested after the first ends and only disappear after both end; observe count returning to zero.

## Limits

Read-only process polling every 2 seconds may miss short-running processes; permissions to inspect certain command lines can be restricted. Current watcher does **not** capture all interactive shell built-ins. A .lnk file itself is not a running process. No autostart, installer, or tray UI exists. Avoid sharing/logging sensitive command lines.