using NoNapp.Poc;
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
Console.WriteLine($"All {checks} tests passed");
internal sealed class FakePowerGuard : IPowerGuard
{
    public List<bool> Transitions { get; } = [];
    public void SetActive(bool required) => Transitions.Add(required);
}
