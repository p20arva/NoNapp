using NoNapp.Poc;

if (!OperatingSystem.IsWindows()) return 2;

// Mutexes and stop events live in this user's Windows logon session.
// A second start must never create another watcher or sleep request.
using var singleton = new Mutex(initiallyOwned: true, AgentControl.MutexName, out bool firstInstance);
if (!firstInstance) return 0;

try
{
    using var guard = new NativePowerGuard();
    var tasks = new TaskRegistry(guard);
    using var watcher = new ProcessWatcher(tasks);
    watcher.Start();
    using var shells = new ShellControlServer(tasks);
    shells.Start();
    // Advertise readiness only after watcher initialization succeeds.
    using var stop = new EventWaitHandle(false, EventResetMode.AutoReset, AgentControl.StopEventName);

    // This is a Windows-subsystem executable: no terminal window or admin token.
    // OS process termination closes the power request handle as a final fallback.
    stop.WaitOne();
    tasks.Clear();
    return 0;
}
catch (Exception ex)
{
    try
    {
        string logDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "NoNapp");
        Directory.CreateDirectory(logDir);
        // Do not record process command lines, environment variables, or arguments.
        File.AppendAllText(Path.Combine(logDir, "agent-errors.log"),
            $"{DateTimeOffset.Now:O} {ex.GetType().Name}: {ex.Message}{Environment.NewLine}");
    }
    catch (IOException) { }
    catch (UnauthorizedAccessException) { }
    return 1;
}
finally
{
    singleton.ReleaseMutex();
}
