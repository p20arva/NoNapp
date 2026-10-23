using System.Collections.Concurrent;
using System.Diagnostics;
using System.IO.Pipes;
using System.Text;

namespace NoNapp.Poc;

/// <summary>
/// Experimental local shell adapter. Only the current Windows user can
/// connect; messages include only an action and a PID, never command text.
/// </summary>
public sealed class ShellControlServer : IDisposable
{
    private readonly TaskRegistry _registry;
    private readonly ConcurrentDictionary<TaskKey, byte> _shellTasks = new();
    private readonly CancellationTokenSource _cts = new();
    private Task? _server;
    private Task? _sweeper;
    private int _disposed;

    public ShellControlServer(TaskRegistry registry) => _registry = registry;

    public void Start()
    {
        ObjectDisposedException.ThrowIf(Volatile.Read(ref _disposed) != 0, this);
        if (_server is not null) throw new InvalidOperationException("Shell server already running.");
        _server = Task.Run(() => ServeAsync(_cts.Token));
        _sweeper = Task.Run(() => SweepAsync(_cts.Token));
    }

    public static bool TryParse(string? message, out bool begin, out int pid)
    {
        begin = false;
        pid = 0;
        if (message is null || message.Length > 64) return false;
        var parts = message.Split(' ', StringSplitOptions.RemoveEmptyEntries);
        if (parts.Length != 2 || !int.TryParse(parts[1], out pid) || pid <= 0) return false;
        if (parts[0] == "BEGIN") { begin = true; return true; }
        if (parts[0] == "END") return true;
        return false;
    }

    public static bool IsSupportedShell(string processName)
        => Path.GetFileName(processName).ToLowerInvariant()
            is "pwsh.exe" or "powershell.exe" or "cmd.exe";

    // Negative PID separates an interactive shell hold from process watcher
    // holds for the same process (distinct lifetimes, one shared guard).
    private static TaskKey Key(int pid, long startTicks) => new(-pid, startTicks);

    private bool Apply(string? message)
    {
        if (!TryParse(message, out bool begin, out int pid)) return false;
        try
        {
            using var proc = Process.GetProcessById(pid);
            if (proc.HasExited || !IsSupportedShell(proc.ProcessName + ".exe"))
                return false;
            var key = Key(pid, proc.StartTime.ToUniversalTime().Ticks);
            if (begin)
            {
                if (!_shellTasks.TryAdd(key, 0)) return true; // repeated BEGIN
                try { _registry.Start(key, "interactive-shell"); }
                catch { _shellTasks.TryRemove(key, out _); throw; }
            }
            else if (_shellTasks.TryRemove(key, out _))
                _registry.End(key);
            return true; // END without a previous BEGIN is harmless
        }
        catch (Exception ex) when (ex is ArgumentException or InvalidOperationException
            or System.ComponentModel.Win32Exception or UnauthorizedAccessException)
        { return false; }
    }

    private async Task ServeAsync(CancellationToken token)
    {
        while (!token.IsCancellationRequested)
        {
            using var pipe = new NamedPipeServerStream(
                AgentControl.ShellPipeName, PipeDirection.InOut, 1,
                PipeTransmissionMode.Byte,
                PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly);
            try
            {
                await pipe.WaitForConnectionAsync(token).ConfigureAwait(false);
                using var reader = new StreamReader(pipe, Encoding.UTF8, true, 1024, leaveOpen: true);
                using var writer = new StreamWriter(pipe, new UTF8Encoding(false), 1024, leaveOpen: true)
                    { AutoFlush = true };
                // A connected but silent client must not monopolize the single
                // shell command pipe and block other terminals indefinitely.
                using var clientDeadline = CancellationTokenSource.CreateLinkedTokenSource(token);
                clientDeadline.CancelAfter(TimeSpan.FromSeconds(2));
                string? line = await reader.ReadLineAsync(clientDeadline.Token).ConfigureAwait(false);
                bool ok = Apply(line);
                await writer.WriteLineAsync(ok ? "OK" : "ERR").ConfigureAwait(false);
            }
            catch (OperationCanceledException) when (token.IsCancellationRequested) { break; }
            catch (OperationCanceledException) { } // stalled client; accept next shell
            catch (IOException) { } // disconnected shell; reconcile next cycle
        }
    }

    private async Task SweepAsync(CancellationToken token)
    {
        try
        {
            using var timer = new PeriodicTimer(TimeSpan.FromSeconds(2));
            while (await timer.WaitForNextTickAsync(token).ConfigureAwait(false))
            {
                foreach (var key in _shellTasks.Keys)
                {
                    try
                    {
                        using var proc = Process.GetProcessById(-key.Pid);
                        if (!proc.HasExited && proc.StartTime.ToUniversalTime().Ticks == key.StartTicksUtc)
                            continue;
                    }
                    catch (Exception ex) when (ex is ArgumentException or InvalidOperationException
                        or System.ComponentModel.Win32Exception or UnauthorizedAccessException) { }
                    if (_shellTasks.TryRemove(key, out _)) _registry.End(key);
                }
            }
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested) { }
    }

    public void Dispose()
    {
        if (Interlocked.Exchange(ref _disposed, 1) != 0) return;
        _cts.Cancel();
        foreach (var t in new[] { _server, _sweeper })
        {
            try { t?.GetAwaiter().GetResult(); }
            catch (OperationCanceledException) { }
        }
        foreach (var key in _shellTasks.Keys)
            if (_shellTasks.TryRemove(key, out _)) _registry.End(key);
        _cts.Dispose();
    }
}
