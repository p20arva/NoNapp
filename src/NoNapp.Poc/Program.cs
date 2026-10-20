using NoNapp.Poc;
if (!OperatingSystem.IsWindows())
{
    Console.Error.WriteLine("NoNapp requires Windows 10/11.");
    return 2;
}
if (args.Length == 0 || args[0] is "help" or "--help")
{
    Console.WriteLine("NoNapp PoC (experimental)");
    Console.WriteLine("  dotnet run --project src/NoNapp.Poc -- hold 90");
    Console.WriteLine("  dotnet run --project src/NoNapp.Poc -- watch");
    return 0;
}
using var cancellation = new CancellationTokenSource();
Console.CancelKeyPress += (_, e) => { e.Cancel = true; cancellation.Cancel(); };
try
{
    using var guard = new NativePowerGuard();
    if (args[0] == "hold")
    {
        if (args.Length != 2 || !int.TryParse(args[1], out var seconds) || seconds < 1 || seconds > 3600)
        {
            Console.Error.WriteLine("Usage: hold <seconds 1..3600>");
            return 2;
        }
        guard.SetActive(true);
        try { await Task.Delay(TimeSpan.FromSeconds(seconds), cancellation.Token); }
        catch (OperationCanceledException) { }
        guard.SetActive(false);
        Console.WriteLine("Released SYSTEM sleep request.");
        return 0;
    }
    if (args[0] == "watch" && args.Length == 1)
    {
        var tasks = new TaskRegistry(guard);
        using var watcher = new ProcessWatcher(tasks);
        watcher.Start();
        Console.WriteLine("Experimental watcher; Ctrl+C to stop.");
        try { await Task.Delay(Timeout.InfiniteTimeSpan, cancellation.Token); }
        catch (OperationCanceledException) { }
        tasks.Clear();
        return 0;
    }
    Console.Error.WriteLine("Unknown command.");
    return 2;
}
catch (Exception ex)
{
    Console.Error.WriteLine($"NoNapp error: {ex.Message}");
    return 1;
}
