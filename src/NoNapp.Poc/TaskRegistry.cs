namespace NoNapp.Poc;

public interface IPowerGuard
{
    void SetActive(bool required);
}
public readonly record struct TaskKey(int Pid, long StartTicksUtc);
public readonly record struct TrackedTask(TaskKey Key, string Kind);

public sealed class TaskRegistry
{
    private readonly object _sync = new();
    private readonly IPowerGuard _guard;
    private readonly Dictionary<TaskKey, TrackedTask> _active = new();
    public TaskRegistry(IPowerGuard guard) => _guard = guard;
    public int Count { get { lock (_sync) return _active.Count; } }
    public IReadOnlyList<TrackedTask> Snapshot()
    {
        lock (_sync) return _active.Values.ToArray();
    }
    public bool Start(TaskKey key, string kind)
    {
        lock (_sync)
        {
            if (_active.ContainsKey(key)) return false;
            if (_active.Count == 0) _guard.SetActive(true);
            _active.Add(key, new TrackedTask(key, kind));
            return true;
        }
    }
    public bool End(TaskKey key)
    {
        lock (_sync)
        {
            if (!_active.ContainsKey(key)) return false;
            if (_active.Count == 1) _guard.SetActive(false);
            _active.Remove(key);
            return true;
        }
    }
    public void Clear()
    {
        lock (_sync)
        {
            if (_active.Count == 0) return;
            _guard.SetActive(false);
            _active.Clear();
        }
    }
}
