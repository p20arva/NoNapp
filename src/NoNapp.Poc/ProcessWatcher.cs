using System.Collections.Concurrent;
using System.Diagnostics;
using System.Management;

namespace NoNapp.Poc;

public sealed class ProcessWatcher : IDisposable
{
    private readonly TaskRegistry _registry;
    private readonly ConcurrentDictionary<TaskKey, Process> _observed = new();
    private readonly PeriodicTimer _reconcileTimer = new(TimeSpan.FromSeconds(2));
    private readonly CancellationTokenSource _cts = new();
    private Task? _reconciler;
    private int _disposed;
    public ProcessWatcher(TaskRegistry registry) => _registry = registry;
    public void Start()
    {
        if (Volatile.Read(ref _disposed) != 0)
            throw new ObjectDisposedException(nameof(ProcessWatcher));
        // Read-only Win32_Process queries do not require a privileged
        // Win32_ProcessStartTrace event subscription. They are still subject
        // to the local WMI namespace's permissions.
        try { ScanExisting(); }
        catch (ManagementException ex) when (ex.ErrorCode == ManagementStatus.AccessDenied)
        {
            throw new InvalidOperationException(
                "Read-only Win32_Process enumeration was denied. Check local WMI permissions.", ex);
        }
        catch (UnauthorizedAccessException ex)
        {
            throw new InvalidOperationException(
                "Read-only Win32_Process enumeration was denied. Check local WMI permissions.", ex);
        }
        Console.WriteLine("[watcher] Read-only process polling active (2s); no admin-only event subscription.");
        _reconciler = Task.Run(ReconcileAsync);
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
            or System.ComponentModel.Win32Exception or ManagementException or ObjectDisposedException or UnauthorizedAccessException) { }
    }
    private void End(TaskKey key)
    {
        // Release the registry hold BEFORE removing the observed process.
        // If Windows refuses PowerClearRequest, retain the observation so
        // the 2-second reconciliation pass can retry the release.
        if (!_observed.ContainsKey(key)) return;
        try
        {
            if (_registry.End(key))
                Console.WriteLine($"[end] pid={key.Pid}; active={_registry.Count}");
        }
        catch (System.ComponentModel.Win32Exception ex)
        {
            Console.Error.WriteLine($"[watcher] Power request release failed for pid={key.Pid}; retrying: {ex.Message}");
            return;
        }
        if (_observed.TryRemove(key, out var process)) process.Dispose();
    }
    private async Task ReconcileAsync()
    {
        try
        {
            bool warned = false;
            while (await _reconcileTimer.WaitForNextTickAsync(_cts.Token))
            {
                try
                {
                    ScanExisting();
                    if (warned) { Console.WriteLine("[watcher] Process enumeration restored."); warned = false; }
                }
                catch (Exception ex) when (ex is ManagementException or UnauthorizedAccessException or System.Runtime.InteropServices.COMException)
                {
                    if (!warned) { Console.Error.WriteLine($"[watcher] Enumeration unavailable: {ex.Message}"); warned = true; }
                }
                foreach (var item in _observed)
                    try { if (item.Value.HasExited) End(item.Key); }
                    catch (Exception ex) when (ex is InvalidOperationException or ObjectDisposedException) { End(item.Key); }
            }
        }
        catch (OperationCanceledException) { }
    }
    public void Dispose()
    {
        if (Interlocked.Exchange(ref _disposed, 1) != 0) return;
        _cts.Cancel();
        _reconcileTimer.Dispose();
        try { _reconciler?.GetAwaiter().GetResult(); } catch (OperationCanceledException) { }
        foreach (var key in _observed.Keys) End(key);
        _cts.Dispose();
    }
}
