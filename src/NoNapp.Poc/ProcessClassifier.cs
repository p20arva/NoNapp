using System.Text.RegularExpressions;
namespace NoNapp.Poc;
public static partial class ProcessClassifier
{
    [GeneratedRegex(@"(?i)(?:^|\s)/c(?:\s|$)")]
    private static partial Regex CmdRunSwitch();
    [GeneratedRegex(@"(?i)\.bat\b|\.cmd\b")]
    private static partial Regex BatchExtension();
    [GeneratedRegex(@"(?i)(?:^|\s)[-/]file(?:\s|:)")]
    private static partial Regex PowerShellFileSwitch();
    [GeneratedRegex(@"(?i)\.ps1\b")]
    private static partial Regex PowerShellExtension();
    [GeneratedRegex(@"(?i)\.pyw?\b")]
    private static partial Regex PythonExtension();
    public static string? Classify(string processName, string? commandLine)
    {
        if (string.IsNullOrWhiteSpace(commandLine)) return null;
        var name = Path.GetFileName(processName).ToLowerInvariant();
        if (name == "cmd.exe" && CmdRunSwitch().IsMatch(commandLine) && BatchExtension().IsMatch(commandLine)) return "batch";
        if ((name == "powershell.exe" || name == "pwsh.exe") && PowerShellFileSwitch().IsMatch(commandLine) && PowerShellExtension().IsMatch(commandLine)) return "powershell-script";
        if ((name == "python.exe" || name == "pythonw.exe" || name == "py.exe") && PythonExtension().IsMatch(commandLine)) return "python-script";
        return null;
    }
}
