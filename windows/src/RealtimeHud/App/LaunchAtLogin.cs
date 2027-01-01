using Microsoft.Win32;

namespace RealtimeHud.App;

public static class LaunchAtLogin
{
    private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    private const string ValueName = "RealtimeHUD";

    public static bool IsEnabled
    {
        get
        {
            using var key = Registry.CurrentUser.OpenSubKey(RunKey);
            return key?.GetValue(ValueName) is not null;
        }
    }

    public static void Toggle()
    {
        using var key = Registry.CurrentUser.CreateSubKey(RunKey);
        if (key.GetValue(ValueName) is null)
        {
            key.SetValue(ValueName, $"\"{Environment.ProcessPath}\"");
            return;
        }
        key.DeleteValue(ValueName);
    }
}
