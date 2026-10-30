using System.Diagnostics;
using System.IO.Pipes;
using System.Management;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace NoNapp.Poc;

public readonly record struct ShellProcessNode(int Pid, int ParentPid, long StartTicksUtc, string Name);

/// <summary>
/// Checks that the pipe client is a NoNapp CLI process launched by the shell
/// named in the BEGIN/END message. Clink can insert one cmd.exe /c wrapper.
/// This is a provenance check within the per-user pipe boundary, not a sandbox
/// or a defense against a hostile same-user process with parent spoofing rights.
/// </summary>
public static class ShellClientIdentity
{
    private const int MaxParentHops = 3;

    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetNamedPipeClientProcessId(
        SafePipeHandle pipe, out uint clientProcessId);

    public static bool IsAuthorized(NamedPipeServerStream pipe, int claimedShellPid)
    {
        if (!OperatingSystem.IsWindows() || claimedShellPid <= 0) return false;
        if (!GetNamedPipeClientProcessId(pipe.SafePipeHandle, out uint pid)
            || pid == 0 || pid > int.MaxValue)
            return false;

        return IsAuthorizedChain((int)pid, claimedShellPid, Resolve);
    }

    // Public solely to allow deterministic tests without Windows process state.
    public static bool IsAuthorizedChain(
        int clientPid, int claimedShellPid, Func<int, ShellProcessNode?> resolve)
    {
        if (clientPid <= 0 || claimedShellPid <= 0 || resolve is null
            || clientPid == claimedShellPid)
            return false;

        var visited = new HashSet<int>();
        int currentPid = clientPid;
        long childStart = long.MaxValue;
        for (int hop = 0; hop <= MaxParentHops; hop++)
        {
            if (!visited.Add(currentPid)) return false;
            ShellProcessNode? identity = resolve(currentPid);
            if (identity is not { } node || node.Pid != currentPid
                || node.StartTicksUtc <= 0 || node.StartTicksUtc > childStart)
                return false;

            if (hop == 0)
            {
                if (!string.Equals(Path.GetFileName(node.Name), "NoNapp.Cli.exe",
                    StringComparison.OrdinalIgnoreCase)) return false;
            }
            else
            {
                if (!ShellControlServer.IsSupportedShell(node.Name)) return false;
                if (currentPid == claimedShellPid) return true;
            }

            if (node.ParentPid <= 0 || node.ParentPid == currentPid) return false;
            childStart = node.StartTicksUtc;
            currentPid = node.ParentPid;
        }
        return false;
    }

    private static ShellProcessNode? Resolve(int pid)
    {
        try
        {
            using var process = Process.GetProcessById(pid);
            if (process.HasExited) return null;

            using var query = new ManagementObjectSearcher(
                $"SELECT ParentProcessId FROM Win32_Process WHERE ProcessId={pid}");
            using var matches = query.Get();
            foreach (ManagementBaseObject item in matches)
            {
                if (item["ParentProcessId"] is not { } parent) return null;
                return new ShellProcessNode(
                    pid, Convert.ToInt32(parent), process.StartTime.ToUniversalTime().Ticks,
                    process.ProcessName + ".exe");
            }
        }
        catch (Exception ex) when (ex is ArgumentException
            or InvalidOperationException or System.ComponentModel.Win32Exception
            or ManagementException or UnauthorizedAccessException
            or ObjectDisposedException or System.Runtime.InteropServices.COMException)
        {
            return null;
        }
        return null;
    }
}
