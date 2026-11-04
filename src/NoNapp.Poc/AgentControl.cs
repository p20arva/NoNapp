namespace NoNapp.Poc;

/// <summary>
/// Per-logon-session control signal shared between the hidden agent and CLI.
/// No machine-wide service or administrator privileges are required.
/// </summary>
public static class AgentControl
{
    public const string MutexName = @"Local\NoNapp.Agent.SingleInstance.v1";
    public const string StopEventName = @"Local\NoNapp.Agent.Stop.v1";
    public const string ShellPipeName = "NoNapp.Agent.Shell.v1";

    public static bool IsRunning()
    {
        if (!OperatingSystem.IsWindows()) return false;
        try
        {
            using var handle = EventWaitHandle.OpenExisting(StopEventName);
            return true;
        }
        catch (WaitHandleCannotBeOpenedException) { return false; }
    }

    public static bool RequestStop()
    {
        if (!OperatingSystem.IsWindows()) return false;
        try
        {
            using var handle = EventWaitHandle.OpenExisting(StopEventName);
            return handle.Set();
        }
        catch (WaitHandleCannotBeOpenedException) { return false; }
    }
}
