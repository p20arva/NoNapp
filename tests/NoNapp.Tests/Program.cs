using NoNapp.Poc;
using System.ComponentModel;
using System.Diagnostics;
using System.Collections.Concurrent;
using System.Reflection;
var checks = 0;
void Check(bool ok, string description)
{
    checks++;
    if (!ok) throw new Exception($"FAILED: {description}");
    Console.WriteLine($"PASS: {description}");
}
var fake = new FakePowerGuard();
var registry = new TaskRegistry(fake);
var a = new TaskKey(100, 1);
var b = new TaskKey(101, 2);
Check(registry.Start(a, "batch"), "first start");
Check(registry.Start(b, "python-script"), "second start");
Check(!registry.Start(a, "batch"), "deduplicate");
Check(fake.Transitions.SequenceEqual([true]), "single awake request");
Check(registry.End(a), "end first");
Check(fake.Transitions.SequenceEqual([true]), "still awake");
Check(registry.End(b), "end last");
Check(fake.Transitions.SequenceEqual([true, false]), "released");
Check(ProcessClassifier.Classify("cmd.exe", "cmd.exe /c \"C:\\Jobs\\long.bat\"") == "batch", "batch classification");
Check(ProcessClassifier.Classify("pwsh.exe", "pwsh -File C:\\Jobs\\long.ps1") == "powershell-script", "ps1 classification");
Check(ProcessClassifier.Classify("python.exe", "python C:\\Jobs\\crawl.py") == "python-script", "python classification");
Check(ProcessClassifier.Classify("cmd.exe", "cmd.exe /k") == null, "idle shell not classified");

Check(ProcessClassifier.Classify("cmd.exe", "cmd.exe /D /C call \"C:\\Jobs\\nested-task.cmd\"") == "batch", "nested CMD batch classification");
Check(ProcessClassifier.Classify("cmd.exe", "cmd.exe /D /C \"echo hello\"") == null, "plain nested CMD ignored by watcher");
Check(ProcessClassifier.Classify("cmd.exe", "cmd.exe /D /K") == null, "interactive nested CMD ignored by watcher");
Check(ShellControlServer.TryParse("BEGIN 123", out bool begin, out int pid) && begin && pid == 123, "valid BEGIN message");
Check(ShellControlServer.TryParse("END 123", out begin, out pid) && !begin && pid == 123, "valid END message");
Check(!ShellControlServer.TryParse("BEGIN -1", out _, out _), "reject negative PID");
Check(!ShellControlServer.TryParse("BEGIN 1 extra", out _, out _), "reject extra fields");
Check(!ShellControlServer.TryParse("BEGIN " + new string('x', 100), out _, out _), "reject oversized message");
Check(ShellControlServer.IsSupportedShell("pwsh.exe"), "PowerShell shell supported");
Check(ShellControlServer.IsSupportedShell("cmd.exe"), "CMD shell supported");
Check(!ShellControlServer.IsSupportedShell("python.exe"), "reject noninteractive process");

// ShellHoldTracker: atomic bookkeeping, duplicate messages, and expiry.
var shellGuard = new FakePowerGuard();
var shellRegistry = new TaskRegistry(shellGuard);
var tracker = new ShellHoldTracker(shellRegistry);
var shellA = new TaskKey(-200, 100);
var shellB = new TaskKey(-201, 101);
Check(tracker.Begin(shellA), "shell first BEGIN");
Check(!tracker.Begin(shellA), "shell duplicate BEGIN ignored");
Check(tracker.Begin(shellB), "shell second BEGIN");
Check(shellGuard.Transitions.SequenceEqual([true]), "shells share one power request");
Check(tracker.End(shellA), "shell first END");
Check(shellRegistry.Count == 1 && shellGuard.Transitions.SequenceEqual([true]), "second shell keeps request");
Check(!tracker.End(shellA), "duplicate shell END ignored");
Check(tracker.Sweep(key => key == shellB) == 0, "live shell not swept");
Check(tracker.Sweep(_ => false) == 1, "exited shell swept");
Check(shellRegistry.Count == 0 && shellGuard.Transitions.SequenceEqual([true, false]), "last shell releases request");
Check(tracker.Begin(shellA), "shell can begin again");
tracker.Clear();
Check(shellRegistry.Count == 0 && shellGuard.Transitions.SequenceEqual([true, false, true, false]), "clear releases every request");

// Simultaneous shell message load must not leak or double-toggle the guard.
var concurrentGuard = new FakePowerGuard();
var concurrentRegistry = new TaskRegistry(concurrentGuard);
var concurrent = new ShellHoldTracker(concurrentRegistry);
Parallel.For(0, 100, i =>
{
    var key = new TaskKey(-(i + 500), i + 1000);
    concurrent.Begin(key);
    concurrent.End(key);
});
Check(concurrent.Count == 0 && concurrentRegistry.Count == 0, "100 parallel BEGIN/END pairs leave no holds");
Check(concurrentGuard.Transitions.Count % 2 == 0 && !concurrentGuard.Transitions.Last(), "parallel operations release request");


var identities = new Dictionary<int, ShellProcessNode>
{
    [900] = new(900, 500, 5000, "NoNapp.Cli.exe"),
    [500] = new(500, 100, 4000, "cmd.exe"),
    [100] = new(100, 1, 3000, "pwsh.exe"),
    [901] = new(901, 100, 5001, "NoNapp.Cli.exe"),
    [902] = new(902, 500, 5002, "other.exe")
};
ShellProcessNode? LookupNode(int pid) => identities.TryGetValue(pid, out var node) ? node : null;
Check(ShellClientIdentity.IsAuthorizedChain(901, 100, LookupNode), "direct CLI child of PowerShell accepted");
Check(ShellClientIdentity.IsAuthorizedChain(900, 500, LookupNode), "direct CLI child of CMD accepted");
Check(ShellClientIdentity.IsAuthorizedChain(900, 100, LookupNode), "nested CMD wrapper ancestry accepted");
Check(!ShellClientIdentity.IsAuthorizedChain(900, 200, LookupNode), "unrelated claimed PID denied");
Check(!ShellClientIdentity.IsAuthorizedChain(902, 500, LookupNode), "non-CLI client denied");
Check(!ShellClientIdentity.IsAuthorizedChain(900, 900, LookupNode), "self-claimed PID denied");
Check(!ShellClientIdentity.IsAuthorizedChain(900, 100, pid => pid == 500 ? new ShellProcessNode(500, 100, 6000, "cmd.exe") : LookupNode(pid)), "PID reuse / parent newer than child denied");

// Integration contract: Shell Bridge and ProcessWatcher register distinct keys
// in the SAME TaskRegistry. Ending either source cannot release another hold.
var mixedGuard = new FakePowerGuard();
var mixedRegistry = new TaskRegistry(mixedGuard);
var mixedShells = new ShellHoldTracker(mixedRegistry);
var watchedKey = new TaskKey(3456, 9000);
var interactiveKey = new TaskKey(-3456, 9000);
Check(mixedRegistry.Start(watchedKey, "powershell-script"), "mixed: watcher starts first");
Check(mixedShells.Begin(interactiveKey), "mixed: shell starts second");
Check(mixedRegistry.Count == 2 && mixedGuard.Transitions.SequenceEqual([true]),
    "mixed: same source PID has distinct tracker keys and one guard request");
Check(mixedShells.End(interactiveKey), "mixed: shell ends before watcher");
Check(mixedRegistry.Count == 1 && mixedGuard.Transitions.SequenceEqual([true]),
    "mixed: watcher still holds when shell ends");
Check(mixedRegistry.End(watchedKey), "mixed: watcher finishes last");
Check(mixedRegistry.Count == 0 && mixedGuard.Transitions.SequenceEqual([true, false]),
    "mixed: last watcher releases guard");
Check(mixedShells.Begin(interactiveKey), "mixed: shell starts first");
Check(mixedRegistry.Start(watchedKey, "powershell-script"), "mixed: watcher starts second");
Check(mixedRegistry.End(watchedKey), "mixed: watcher ends before shell");
Check(mixedRegistry.Count == 1 && mixedGuard.Transitions.SequenceEqual([true, false, true]),
    "mixed: shell still holds when watcher ends");
Check(mixedShells.Sweep(_ => false) == 1, "mixed: expired shell swept");
Check(mixedRegistry.Count == 0 && mixedGuard.Transitions.SequenceEqual([true, false, true, false]),
    "mixed: last shell releases guard");
Check(!mixedRegistry.End(watchedKey) && !mixedShells.End(interactiveKey),
    "mixed: duplicate release ignored");
Check(mixedShells.Begin(interactiveKey) && mixedRegistry.Start(watchedKey, "batch"),
    "mixed: both mechanisms can restart");
mixedShells.Clear();
Check(mixedRegistry.Count == 1 && mixedGuard.Transitions.Last(),
    "mixed: shell clear keeps independent watcher active");
mixedRegistry.Clear();
Check(mixedRegistry.Count == 0 && !mixedGuard.Transitions.Last(),
    "mixed: global clear releases final watcher");

// Failure-injection: failed Windows release must keep the task registered
// until a subsequent release succeeds, including watcher reconciliation.
var retryGuard = new FailOnceReleaseGuard();
var retryRegistry = new TaskRegistry(retryGuard);
var retryTracker = new ShellHoldTracker(retryRegistry);
var retryKey = new TaskKey(-710, 7100);
Check(retryTracker.Begin(retryKey), "failure injection shell hold begins");
bool releaseFailed = false;
try { retryTracker.End(retryKey); } catch (Win32Exception) { releaseFailed = true; }
Check(releaseFailed && retryTracker.Count == 1 && retryRegistry.Count == 1,
    "failed shell release retains retryable registry hold");
Check(retryTracker.End(retryKey) && retryTracker.Count == 0 && retryRegistry.Count == 0,
    "second shell release completes after failure");

// A failed shell END must be retried even while its owning shell is alive.
var liveEndGuard = new FailOnceReleaseGuard();
var liveEndRegistry = new TaskRegistry(liveEndGuard);
var liveEndTracker = new ShellHoldTracker(liveEndRegistry);
var liveEndKey = new TaskKey(-711, 7101);
Check(liveEndTracker.Begin(liveEndKey), "live-shell retry test starts hold");
bool liveEndFailed = false;
try { liveEndTracker.End(liveEndKey); } catch (Win32Exception) { liveEndFailed = true; }
Check(liveEndFailed && liveEndTracker.Count == 1 && liveEndRegistry.Count == 1,
    "failed END preserves live shell hold for retry");
Check(liveEndTracker.Sweep(_ => true) == 1 && liveEndRegistry.Count == 0,
    "sweep retries failed END while shell remains alive");

var renewedGuard = new FailOnceReleaseGuard();
var renewedRegistry = new TaskRegistry(renewedGuard);
var renewedTracker = new ShellHoldTracker(renewedRegistry);
var renewedKey = new TaskKey(-712, 7102);
Check(renewedTracker.Begin(renewedKey), "renewed-shell retry test begins");
bool renewedEndFailed = false;
try { renewedTracker.End(renewedKey); } catch (Win32Exception) { renewedEndFailed = true; }
Check(renewedEndFailed, "renewed-shell retry test injects failed END");
Check(!renewedTracker.Begin(renewedKey) && renewedTracker.Count == 1,
    "new BEGIN on live shell cancels pending END");
Check(renewedTracker.Sweep(_ => true) == 0 && renewedRegistry.Count == 1,
    "active shell remains held after renewed BEGIN");
Check(renewedTracker.End(renewedKey) && renewedRegistry.Count == 0,
    "new command END releases power request");

var sweepGuard = new FailOnceReleaseGuard();
var sweepRegistry = new TaskRegistry(sweepGuard);
var sweepTracker = new ShellHoldTracker(sweepRegistry);
Check(sweepTracker.Begin(retryKey), "failure injection sweep hold begins");
bool sweepFailed = false;
try { sweepTracker.Sweep(_ => false); } catch (Win32Exception) { sweepFailed = true; }
Check(sweepFailed && sweepRegistry.Count == 1 && sweepTracker.Count == 1,
    "failed sweep release remains pending");
Check(sweepTracker.Sweep(_ => false) == 1 && sweepRegistry.Count == 0,
    "next sweep clears failed release");

var watchGuard = new FailOnceReleaseGuard();
var watchRegistry = new TaskRegistry(watchGuard);
using (var watch = new ProcessWatcher(watchRegistry))
using (var self = Process.GetCurrentProcess())
{
    var watchKey = new TaskKey(self.Id, self.StartTime.ToUniversalTime().Ticks);
    var field = typeof(ProcessWatcher).GetField("_observed", BindingFlags.Instance | BindingFlags.NonPublic);
    var end = typeof(ProcessWatcher).GetMethod("End", BindingFlags.Instance | BindingFlags.NonPublic);
    Check(field is not null && end is not null, "watcher internal release test hooks found");
    var observed = (ConcurrentDictionary<TaskKey, Process>)field!.GetValue(watch)!;
    Check(observed.TryAdd(watchKey, self), "watcher tracks isolated process handle");
    Check(watchRegistry.Start(watchKey, "batch"), "watcher power request begins");
    end!.Invoke(watch, new object[] { watchKey });
    Check(observed.ContainsKey(watchKey) && watchRegistry.Count == 1,
        "watcher retains process observation when power request release fails");
    end.Invoke(watch, new object[] { watchKey });
    Check(!observed.ContainsKey(watchKey) && watchRegistry.Count == 0,
        "watcher retries release and removes observation after success");
}

Console.WriteLine($"All {checks} tests passed");
internal sealed class FakePowerGuard : IPowerGuard
{
    public List<bool> Transitions { get; } = [];
    public void SetActive(bool required) => Transitions.Add(required);
}

internal sealed class FailOnceReleaseGuard : IPowerGuard
{
    private bool _failNextRelease = true;
    public void SetActive(bool required)
    {
        if (!required && _failNextRelease)
        {
            _failNextRelease = false;
            throw new Win32Exception(5, "Injected PowerClearRequest failure");
        }
    }
}
