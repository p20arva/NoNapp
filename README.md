# NoNapp

**Your tasks run. Your PC stays awake.**

NoNapp is an **experimental** Windows utility to prevent inactivity-triggered system sleep *while recognized jobs execute*, and release the request afterward. It should eventually be an install-once tool for interactive PowerShell/CMD, scripts, BAT/CMD launched by double-click, Windows shortcuts and chosen executables.

> **Current stage:** v0.1 experimental proof of concept. **Not installed automatically, not production-ready, and not yet validated on Windows hardware.** The current PoC covers the native sleep API and a limited process watcher only. It does **not** yet intercept all interactive terminal commands or support every shortcut.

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

For Windows manual verification see **[PoC testing instructions](docs/POC-TESTING.md)**. Verify the system power request with `powercfg /requests` while a task runs, then repeat after it exits.

## Product roadmap

- [Product requirements](docs/REQUIREMENTS.md)
- [Proposed architecture](docs/ARCHITECTURE.md)
- [PoC test plan](docs/POC-TESTING.md)

The prototype requests `PowerRequestSystemRequired` **only**, so it does not intentionally prevent the display from turning off. No permanent power-plan modification is made. Manual sleep and some Modern Standby/battery scenarios are not overridden.

### Experimental detection scope

- Watcher: long-running `cmd.exe /c <something.bat|cmd>`, `pwsh.exe/powershell.exe -File <script.ps1>`, and `python.exe/py.exe <script.py>` where process metadata is accessible.
- Windows shortcuts may work **only** when their launched target matches one of these patterns; arbitrary GUI applications are not blanket-protected.
- Interactive shell hooks, auto-start, install/uninstall, rule config, GUI/tray, and reliable descendant tracking are **future work**.

## License

MIT — see [LICENSE](LICENSE).
