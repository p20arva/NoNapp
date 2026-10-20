using System.ComponentModel;
using System.Runtime.InteropServices;

namespace NoNapp.Poc;

public sealed class NativePowerGuard : IPowerGuard, IDisposable
{
    private const int PowerRequestSystemRequired = 1;
    private readonly IntPtr _reasonText;
    private IntPtr _handle;
    private bool _active;
    private bool _disposed;
    [StructLayout(LayoutKind.Sequential)]
    private struct ReasonContext
    {
        public uint Version;
        public uint Flags;
        public IntPtr SimpleReasonString;
    }
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern IntPtr PowerCreateRequest(ref ReasonContext context);
    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool PowerSetRequest(IntPtr handle, int requestType);
    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool PowerClearRequest(IntPtr handle, int requestType);
    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool CloseHandle(IntPtr handle);
    public NativePowerGuard()
    {
        if (!OperatingSystem.IsWindows()) throw new PlatformNotSupportedException("NoNapp requires Windows.");
        _reasonText = Marshal.StringToHGlobalUni("NoNapp: a recognized task is running");
        try
        {
            var context = new ReasonContext { Version = 0, Flags = 1, SimpleReasonString = _reasonText };
            _handle = PowerCreateRequest(ref context);
            if (_handle == IntPtr.Zero || _handle == new IntPtr(-1))
                throw new Win32Exception(Marshal.GetLastWin32Error(), "PowerCreateRequest failed");
        }
        catch { Marshal.FreeHGlobal(_reasonText); throw; }
    }
    public void SetActive(bool required)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        if (_active == required) return;
        bool ok = required
            ? PowerSetRequest(_handle, PowerRequestSystemRequired)
            : PowerClearRequest(_handle, PowerRequestSystemRequired);
        if (!ok) throw new Win32Exception(Marshal.GetLastWin32Error(), "Windows power request operation failed");
        _active = required;
    }
    public void Dispose()
    {
        if (_disposed) return;
        try
        {
            if (_active) PowerClearRequest(_handle, PowerRequestSystemRequired);
        }
        finally
        {
            if (_handle != IntPtr.Zero && _handle != new IntPtr(-1)) CloseHandle(_handle);
            Marshal.FreeHGlobal(_reasonText);
            _handle = IntPtr.Zero;
            _disposed = true;
        }
    }
}
