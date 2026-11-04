namespace NoNapp.Poc;

/// <summary>
/// Serializes the interactive-shell bookkeeping with the shared power registry.
/// Never publish an unregistered key: the process-exit sweeper must not be able
/// to remove a key between its insertion and the SYSTEM request being acquired.
/// </summary>
public sealed class ShellHoldTracker
{
    private readonly object _sync = new();
    private readonly TaskRegistry _registry;
    private readonly HashSet<TaskKey> _holds = [];
    // END may fail to clear Windows power requests while the shell remains alive.
    // Retry such releases on the periodic sweep; a new BEGIN cancels the pending END.
    private readonly HashSet<TaskKey> _pendingEnd = [];

    public ShellHoldTracker(TaskRegistry registry) => _registry = registry;

    public int Count
    {
        get { lock (_sync) return _holds.Count; }
    }

    public bool Begin(TaskKey key)
    {
        lock (_sync)
        {
            if (_holds.Contains(key))
            {
                _pendingEnd.Remove(key);
                return false;
            }
            // A power request failure leaves the tracker and registry unchanged.
            _registry.Start(key, "interactive-shell");
            _holds.Add(key);
            return true;
        }
    }

    public bool End(TaskKey key)
    {
        lock (_sync)
        {
            if (!_holds.Contains(key)) return false;
            // Preserve the hold and schedule a sweep retry if release fails.
            try { _registry.End(key); }
            catch (System.ComponentModel.Win32Exception)
            {
                _pendingEnd.Add(key);
                throw;
            }
            _holds.Remove(key);
            _pendingEnd.Remove(key);
            return true;
        }
    }

    public int Sweep(Func<TaskKey, bool> isAlive)
    {
        lock (_sync)
        {
            int expired = 0;
            foreach (var key in _holds.ToArray())
            {
                // Retry failed END even for a live, idle shell.
                if (!_pendingEnd.Contains(key) && isAlive(key)) continue;
                _registry.End(key);
                _holds.Remove(key);
                _pendingEnd.Remove(key);
                expired++;
            }
            return expired;
        }
    }

    public void Clear()
    {
        lock (_sync)
        {
            foreach (var key in _holds.ToArray())
            {
                _registry.End(key);
                _holds.Remove(key);
                _pendingEnd.Remove(key);
            }
        }
    }
}
