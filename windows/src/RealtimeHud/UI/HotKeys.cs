using System.Windows.Input;
using System.Windows.Interop;

namespace RealtimeHud.UI;

public sealed record HotKey(Key Key, string Label, string Description, Action Action)
{
    public string Shortcut => $"Ctrl+Alt+{Label}";
}

/// <summary>Global Ctrl+Alt hotkeys that work while other apps are focused.</summary>
public sealed class HotKeys : IDisposable
{
    private static readonly nint MessageOnlyParent = -3;

    private readonly HwndSource window = new(new HwndSourceParameters("RealtimeHUD hotkeys") { ParentWindow = MessageOnlyParent });
    private readonly IReadOnlyList<HotKey> hotKeys;

    public HotKeys(IReadOnlyList<HotKey> hotKeys)
    {
        this.hotKeys = hotKeys;
        window.AddHook(HandleMessage);
        Unavailable = hotKeys.Where((hotKey, id) => !Register(hotKey, id)).ToList();
    }

    /// <summary>Shortcuts another app already owns.</summary>
    public IReadOnlyList<HotKey> Unavailable { get; }

    public void Dispose()
    {
        foreach (var id in Enumerable.Range(0, hotKeys.Count)) NativeMethods.UnregisterHotKey(window.Handle, id);
        window.Dispose();
    }

    private bool Register(HotKey hotKey, int id) => NativeMethods.RegisterHotKey(
        window.Handle, id, NativeMethods.ModAltControlNoRepeat, (uint)KeyInterop.VirtualKeyFromKey(hotKey.Key));

    private nint HandleMessage(nint handle, int message, nint id, nint keys, ref bool handled)
    {
        if (message != NativeMethods.HotKeyMessage) return 0;
        handled = true;
        hotKeys[(int)id].Action();
        return 0;
    }
}
