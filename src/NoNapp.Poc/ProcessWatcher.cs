using System.Collections.Concurrent;
using System.Diagnostics;
using System.Management;

namespace NoNapp.Poc;

public sealed class ProcessWatcher : IDisposable
{
    private readonly TaskRegistry _registry;
    private readonly ManagementEventWatcher _started = new(new WqlEventQuery("SELECT * FROM Win32_ProcessStartTrace"));
    private readonly ConcurrentDictionary<TaskKey, Process> _observed = new();
    private readonly PeriodicTimer _reconcileTimer = new(TimeSpan.FromSeconds(2));
    private readonly CancellationTokenSource _cts = new();
    private Task? _reconciler;
    private int _disposed;
    public ProcessWatcher(TaskRegistry registry) => _registry = registry;
    public void Start()
    {
        _started.EventArrived += (_, e) =>
        {
            if (e.NewEvent.Properties["ProcessID"]?.Value is { } value)
                Inspect(Convert.ToInt32(value));
        };
        _started.Start();
        try
        {
            ScanExisting();
            _reconciler = Task.Run(ReconcileAsync);
        }
        catch { _started.Stop(); throw; }
    }
    private void ScanExisting()
    {
        using var searcher = new ManagementObjectSearcher(
            "SELECT ProcessId FROM Win32_Process WHERE Name='cmd.exe' OR Name='powershell.exe' OR Name='pwsh.exe' OR Name='python.exe' OR Name='pythonw.exe' OR Name='py.exe'");
        using var results = searcher.Get();
        foreach (ManagementBaseObject item in results)
            if (item["ProcessId"] is { } value) Inspect(Convert.ToInt32(value));
    }
    private void Inspect(int pid)
    {
        if (Volatile.Read(ref _disposed) != 0) return;
        try
        {
            using var searcher = new ManagementObjectSearcher($"SELECT Name,CommandLine FROM Win32_Process WHERE ProcessId={pid}");
            using var results = searcher.Get();
            foreach (ManagementBaseObject item in results)
            {
                var kind = ProcessClassifier.Classify(item["Name"]?.ToString() ?? "", item["CommandLine"]?.ToString());
                if (kind is null) continue;
                var process = Process.GetProcessById(pid);
                TaskKey? registered = null;
                try
                {
                    var key = new TaskKey(pid, process.StartTime.ToUniversalTime().Ticks);
                    if (!_observed.TryAdd(key, process)) { process.Dispose(); return; }
                    registered = key;
                    if (_registry.Start(key, kind))
                        Console.WriteLine($"[start] {kind}, pid={pid}; active={_registry.Count}");
                    process.Exited += (_, _) => End(key);
                    process.EnableRaisingEvents = true;
                    if (process.HasExited) End(key);
                    return;
                }
                catch
                {
                    if (registered is { } key) End(key);
                    else process.Dispose();
                    throw;
                }
            }
        }
        catch (Exception ex) when (ex is ArgumentException or InvalidOperationException
            or System.ComponentModel.Win32Exception or ManagementException) { }
    }
    private void End(TaskKey key)
    {
        if (!_observed.TryRemove(key, out var process)) return;
        try
        {
            if (_registry.End(key))
                Console.WriteLine($"[end] pid={key.Pid}; active={_registry.Count}");
        }
        finally { process.Dispose(); }
    }
    private async Task ReconcileAsync()
    {
        try
        {
            while (await _reconcileTimer.WaitForNextTickAsync(_cts.Token))
                foreach (var item in _observed)
                    try { if (item.Value.HasExited) End(item.Key); }
                    catch (InvalidOperationException) { End(item.Key); }
        }
        catch (OperationCanceledException) { }
    }
    public void Dispose()
    {
        if (Interlocked.Exchange(ref _disposed, 1) != 0) return;
        _cts.Cancel();
        try { _started.Stop(); } catch (InvalidOperationException) { }
        _started.Dispose();
        _reconcileTimer.Dispose();
        try { _reconciler?.GetAwaiter().GetResult(); } catch (OperationCanceledException) { }
        foreach (var key in _observed.Keys) End(key);
        _cts.Dispose();
    }
}
