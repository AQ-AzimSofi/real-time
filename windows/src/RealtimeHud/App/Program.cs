using RealtimeHud.UI;

namespace RealtimeHud.App;

public static class Program
{
    private const int ParentProcess = -1;

    [STAThread]
    public static int Main(string[] arguments)
    {
        if (TestHarness.Handles(arguments))
        {
            NativeMethods.AttachConsole(ParentProcess);
            return TestHarness.Run(arguments);
        }
        // A second copy would fight over the hotkeys and could finalize the first one's running recording.
        using var instance = new Mutex(initiallyOwned: true, @"Local\RealtimeHUD", out var isFirst);
        return isFirst ? new HudApplication(arguments).Run() : 0;
    }
}
