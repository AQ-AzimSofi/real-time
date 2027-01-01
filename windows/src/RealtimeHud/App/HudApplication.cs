using System.Diagnostics;
using System.Windows;
using System.Windows.Input;
using RealtimeHud.Audio;
using RealtimeHud.Session;
using RealtimeHud.UI;

namespace RealtimeHud.App;

public sealed class HudApplication : Application
{
    private readonly AppSettings settings = AppSettings.Load(Path.Combine(AppSettings.Folder, "settings.json"));
    private readonly IReadOnlyList<string> arguments;
    private SessionController session = null!;
    private OverlayWindow overlay = null!;
    private HotKeys hotKeys = null!;
    private TrayIcon tray = null!;
    private IReadOnlyList<HotKey> shortcuts = [];
    private SettingsWindow? settingsWindow;

    public HudApplication(IReadOnlyList<string> arguments)
    {
        this.arguments = arguments;
        ShutdownMode = ShutdownMode.OnExplicitShutdown;
        DispatcherUnhandledException += (_, failure) => DebugLog.Write($"crash: {failure.Exception}");
    }

    private bool IsDemo => arguments.Contains("--demo");

    protected override async void OnStartup(StartupEventArgs args)
    {
        base.OnStartup(args);
        session = new SessionController(settings, SessionServices.Live(settings));
        overlay = new OverlayWindow(new OverlayViewModel(session, settings), isCapturable: IsDemo);
        overlay.ShowPinned();

        shortcuts = CreateShortcuts();
        hotKeys = new HotKeys(shortcuts);
        tray = new TrayIcon(session, settings, shortcuts, new TrayActions(SelectEngine, OpenCurrentTranscript, OpenFolder, Quit));
        if (IsDemo)
        {
            session.LoadDemo();
            return;
        }
        if (hotKeys.Unavailable.Count > 0)
        {
            session.Announce($"Used by another app: {string.Join(", ", hotKeys.Unavailable.Select(hotKey => hotKey.Shortcut))}");
        }
        if (settings.Engine == Engine.Gemini && ApiKeyResolver.Resolve(settings.ApiKeyVariable) is null) OpenSettings();
        if (arguments.Contains("--autostart")) await session.StartAsync();
        await RecoverCrashedRecordingsAsync(Process.GetCurrentProcess().StartTime);
    }

    protected override void OnExit(ExitEventArgs args)
    {
        hotKeys.Dispose();
        tray.Dispose();
        base.OnExit(args);
    }

    private IReadOnlyList<HotKey> CreateShortcuts() =>
    [
        new(Key.S, "S", "Start / stop", () => _ = session.ToggleAsync()),
        new(Key.R, "R", "Start / stop recording", () => _ = session.ToggleRecordingAsync()),
        new(Key.E, "E", "Explain the last minute", () => _ = session.ExplainRecentAsync()),
        new(Key.Y, "Y", "Summarize now", () => _ = session.SummarizeNowAsync()),
        new(Key.C, "C", "Copy the whole transcript", CopyTranscript),
        new(Key.K, "K", "Clear the screen", session.ClearScreen),
        new(Key.H, "H", "Show / hide the overlay", overlay.ToggleVisible),
        new(Key.Space, "Space", "Edit mode: click, scroll, select text", overlay.ToggleInteractive),
        new(Key.OemComma, ",", "Open / close Settings", ToggleSettings),
    ];

    private async Task RecoverCrashedRecordingsAsync(DateTime launchedAt)
    {
        var recovered = await MeetingRecording.RecoverLeftoversAsync(TranscriptLog.DefaultDirectory, launchedAt);
        if (recovered.Count == 0) return;
        session.Announce($"Recovered {recovered.Count} unfinished recording(s): {string.Join(", ", recovered.Select(Path.GetFileName))}");
    }

    /// <summary>Switching while a session runs restarts it, so the new mode takes effect immediately.</summary>
    private void SelectEngine(Engine engine)
    {
        if (settings.Engine == engine) return;
        settings.Engine = engine;
        if (session.IsRunning) _ = session.RestartAsync();
    }

    private void CopyTranscript()
    {
        var text = session.TranscriptForClipboard();
        if (text is null)
        {
            session.Announce("Nothing to copy yet");
            return;
        }
        try
        {
            Clipboard.SetDataObject(text, copy: true);
            session.Announce($"Copied transcript ({text.Split('\n').Count(line => line.StartsWith("- ["))} lines)");
        }
        catch (System.Runtime.InteropServices.COMException)
        {
            session.Announce("Clipboard is in use by another app, try again");
        }
    }

    private void OpenCurrentTranscript()
    {
        if (session.LogPath is null)
        {
            OpenFolder();
            return;
        }
        Process.Start(new ProcessStartInfo(session.LogPath) { UseShellExecute = true });
    }

    private static void OpenFolder()
    {
        Directory.CreateDirectory(TranscriptLog.DefaultDirectory);
        Process.Start(new ProcessStartInfo(TranscriptLog.DefaultDirectory) { UseShellExecute = true });
    }

    private void ToggleSettings()
    {
        if (settingsWindow is { IsActive: true })
        {
            settingsWindow.Close();
            return;
        }
        OpenSettings();
    }

    private void OpenSettings()
    {
        if (settingsWindow is null)
        {
            settingsWindow = new SettingsWindow(new SettingsViewModel(settings, shortcuts));
            settingsWindow.Closed += (_, _) =>
            {
                settingsWindow = null;
                overlay.SetPreview(false);
            };
            PlaceBesideOverlay(settingsWindow);
        }
        overlay.SetPreview(true);
        settingsWindow.Show();
        settingsWindow.Activate();
    }

    private void PlaceBesideOverlay(Window window)
    {
        var isLeft = settings.OverlayCorner is OverlayCorner.TopLeft or OverlayCorner.BottomLeft;
        window.Left = isLeft ? overlay.Left + overlay.ActualWidth + 20 : Math.Max(0, overlay.Left - window.Width - 20);
        window.Top = SystemParameters.WorkArea.Top + 12;
    }

    /// <summary>Quitting waits for the session to stop, so the recording is finalized and the summary written.</summary>
    private async void Quit()
    {
        await session.StopAsync();
        Shutdown();
    }
}
