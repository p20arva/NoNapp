using System.Diagnostics;
using System.IO.Pipes;
using Microsoft.Win32;
using NoNapp.Poc;

if (!OperatingSystem.IsWindows())
{
    Console.Error.WriteLine("NoNapp is Windows-only.");
    return 2;
}
if (args.Length == 0 || args[0] is "help" or "--help" or "-h")
{
    Console.WriteLine("NoNapp command-line control (experimental)");
    Console.WriteLine("Usage: NoNapp.Cli.exe status | start | stop | doctor");
    return args.Length == 1 ? 0 : 2;
}
var command = args[0].ToLowerInvariant();
try
{
    if (command is "shell-begin" or "shell-end")
    {
        if (args.Length != 2 || !int.TryParse(args[1], out int pid) || pid <= 0) return 2;
        using var pipe = new NamedPipeClientStream(".", AgentControl.ShellPipeName, PipeDirection.InOut);
        pipe.Connect(300);
        using var writer = new StreamWriter(pipe, new System.Text.UTF8Encoding(false), 1024, leaveOpen: true)
        { AutoFlush = true };
        using var reader = new StreamReader(pipe, System.Text.Encoding.UTF8, true, 1024, leaveOpen: true);
        writer.WriteLine((command == "shell-begin" ? "BEGIN " : "END ") + pid);
        // Never let an unresponsive agent keep an interactive prompt blocked.
        using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(2));
        return await reader.ReadLineAsync(deadline.Token) == "OK" ? 0 : 1;
    }
    if (args.Length != 1) return 2;
    switch (command)
    {
        case "status":
            Console.WriteLine(AgentControl.IsRunning() ? "Agent: RUNNING" : "Agent: STOPPED");
            return 0;
        case "start":
        {
            if (AgentControl.IsRunning())
            {
                Console.WriteLine("Agent is already running.");
                return 0;
            }
            var agentPath = Path.Combine(AppContext.BaseDirectory, "NoNapp.Agent.exe");
            if (!File.Exists(agentPath))
            {
                Console.Error.WriteLine($"Agent not found: {agentPath}");
                return 1;
            }
            using var process = Process.Start(new ProcessStartInfo
            {
                FileName = agentPath,
                // Use ShellExecute for the WinExe background agent so it
                // cannot inherit redirected stdout/stderr pipe handles from
                // PowerShell pipelines (which prevents pipeline completion).
                UseShellExecute = true,
                WindowStyle = ProcessWindowStyle.Hidden,
                WorkingDirectory = AppContext.BaseDirectory
            });
            if (process is null) return 1;
            for (int i = 0; i < 30 && !AgentControl.IsRunning(); i++)
            {
                if (process.HasExited) break;
                Thread.Sleep(100);
            }
            bool started = AgentControl.IsRunning();
            Console.WriteLine(started ? "Agent started." : "Agent did not report ready; run doctor.");
            return started ? 0 : 1;
        }
        case "stop":
        {
            if (!AgentControl.RequestStop())
            {
                Console.WriteLine("Agent is not running.");
                return 0;
            }
            for (int i = 0; i < 50 && AgentControl.IsRunning(); i++) Thread.Sleep(100);
            bool stopped = !AgentControl.IsRunning();
            Console.WriteLine(stopped ? "Agent stopped." : "Agent has not stopped yet.");
            return stopped ? 0 : 1;
        }
        case "doctor":
        {
            string runKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
            using var key = Registry.CurrentUser.OpenSubKey(runKey, writable: false);
            var startup = key?.GetValue("NoNapp") as string;
            Console.WriteLine($"Agent: {(AgentControl.IsRunning() ? "RUNNING" : "STOPPED")}");
            Console.WriteLine($"Login auto-start: {(string.IsNullOrEmpty(startup) ? "NOT CONFIGURED" : "CONFIGURED")}");
            Console.WriteLine($"Agent executable: {(File.Exists(Path.Combine(AppContext.BaseDirectory, "NoNapp.Agent.exe")) ? "FOUND" : "MISSING")}");
            string errors = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "NoNapp", "agent-errors.log");
            Console.WriteLine($"Error log: {(File.Exists(errors) ? errors : "none")}");
            return 0;
        }
        default:
            Console.Error.WriteLine("Unknown action; use: status | start | stop | doctor");
            return 2;
    }
}
catch (Exception ex)
{
    Console.Error.WriteLine($"NoNapp CLI error: {ex.Message}");
    return 1;
}
