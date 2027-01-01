using System.Drawing;
using System.Drawing.Drawing2D;
using System.Windows.Forms;
using RealtimeHud.App;
using RealtimeHud.Session;

namespace RealtimeHud.UI;

public sealed record TrayActions(
    Action<Engine> SelectEngine,
    Action OpenCurrentTranscript,
    Action OpenFolder,
    Action Quit);

public sealed class TrayIcon : IDisposable
{
    private readonly NotifyIcon icon;
    private readonly Icon idleIcon = DrawIcon(Color.FromArgb(140, 255, 166));
    private readonly Icon runningIcon = DrawIcon(Color.FromArgb(255, 90, 80));
    private readonly SessionController session;

    public TrayIcon(SessionController session, AppSettings settings, IReadOnlyList<HotKey> hotKeys, TrayActions actions)
    {
        this.session = session;
        var engineItems = Enum.GetValues<Engine>()
            .Select(engine => new ToolStripMenuItem(engine.Label(), null, (_, _) => actions.SelectEngine(engine)) { Tag = engine })
            .ToList();
        var login = new ToolStripMenuItem("Launch at login", null, (_, _) => LaunchAtLogin.Toggle());

        var menu = new ContextMenuStrip();
        foreach (var hotKey in hotKeys)
        {
            menu.Items.Add(new ToolStripMenuItem(hotKey.Description, null, (_, _) => hotKey.Action()) { ShortcutKeyDisplayString = hotKey.Shortcut });
        }
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.AddRange([.. engineItems]);
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add("Open current transcript", null, (_, _) => actions.OpenCurrentTranscript());
        menu.Items.Add("Open transcripts folder", null, (_, _) => actions.OpenFolder());
        menu.Items.Add(login);
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add("Quit", null, (_, _) => actions.Quit());
        menu.Opening += (_, _) =>
        {
            engineItems.ForEach(item => item.Checked = (Engine)item.Tag! == settings.Engine);
            login.Checked = LaunchAtLogin.IsEnabled;
        };

        icon = new NotifyIcon { Icon = idleIcon, Text = "Realtime HUD", ContextMenuStrip = menu, Visible = true };
        session.PropertyChanged += (_, change) =>
        {
            if (change.PropertyName == nameof(SessionController.IsRunning)) ShowState();
        };
    }

    public void Dispose()
    {
        icon.Visible = false;
        icon.Dispose();
        idleIcon.Dispose();
        runningIcon.Dispose();
    }

    private void ShowState()
    {
        icon.Icon = session.IsRunning ? runningIcon : idleIcon;
        icon.Text = session.IsRunning ? "Realtime HUD (running)" : "Realtime HUD";
    }

    private static Icon DrawIcon(Color color)
    {
        using var bitmap = new Bitmap(32, 32);
        using var graphics = Graphics.FromImage(bitmap);
        using var background = new SolidBrush(Color.FromArgb(30, 30, 30));
        using var line = new Pen(color, 4) { StartCap = LineCap.Round, EndCap = LineCap.Round };
        graphics.SmoothingMode = SmoothingMode.AntiAlias;
        graphics.FillEllipse(background, 0, 0, 31, 31);
        graphics.DrawLine(line, 9, 12, 23, 12);
        graphics.DrawLine(line, 9, 20, 18, 20);
        var handle = bitmap.GetHicon();
        using var borrowed = Icon.FromHandle(handle);
        var owned = (Icon)borrowed.Clone();
        NativeMethods.DestroyIcon(handle);
        return owned;
    }
}
