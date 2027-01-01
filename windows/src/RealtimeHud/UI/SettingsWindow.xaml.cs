using System.Windows;
using RealtimeHud.App;
using Screen = System.Windows.Forms.Screen;

namespace RealtimeHud.UI;

public sealed record Choice(string Label, object Value);

public sealed class SettingsViewModel : Observable
{
    public SettingsViewModel(AppSettings settings, IReadOnlyList<HotKey> hotKeys)
    {
        Settings = settings;
        HotKeyText = string.Join("\n", hotKeys.Select(hotKey => $"{hotKey.Shortcut,-15} {hotKey.Description}"));
        settings.PropertyChanged += (_, _) => Refresh();
    }

    public AppSettings Settings { get; }
    public string HotKeyText { get; }

    public IReadOnlyList<Choice> Engines { get; } =
        Enum.GetValues<Engine>().Select(engine => new Choice(engine.Label(), engine)).ToList();

    public IReadOnlyList<Choice> KeyVariables { get; } =
        ApiKeyResolver.AvailableVariables().Select(name => new Choice(name, name)).Prepend(new Choice("Automatic", "")).ToList();

    public IReadOnlyList<Choice> Screens { get; } =
        Screen.AllScreens.Select(ScreenChoice).Prepend(new Choice("Primary display", "")).ToList();

    public IReadOnlyList<Choice> Corners { get; } =
    [
        new("Top left", OverlayCorner.TopLeft),
        new("Top right", OverlayCorner.TopRight),
        new("Bottom left", OverlayCorner.BottomLeft),
        new("Bottom right", OverlayCorner.BottomRight),
    ];

    public string EngineNote => Settings.Engine == Engine.Gemini
        ? "Audio is streamed to Google for transcription. Applies from the next start."
        : "Saves the meeting as one .m4a file. Nothing leaves this PC and no API key is needed. Applies from the next start.";

    public string KeySource => ApiKeyResolver.Resolve(Settings.ApiKeyVariable) is { } key
        ? $"Using the key from {key.Source}"
        : "No key found. Set GEMINI_API_KEY, or paste a key above.";

    public void Refresh()
    {
        Notify(nameof(EngineNote));
        Notify(nameof(KeySource));
    }

    private static Choice ScreenChoice(Screen screen) =>
        new($"{screen.DeviceName.TrimStart('\\', '.')} ({screen.Bounds.Width} x {screen.Bounds.Height})", screen.DeviceName);
}

public partial class SettingsWindow : Window
{
    private readonly SettingsViewModel viewModel;

    public SettingsWindow(SettingsViewModel viewModel)
    {
        this.viewModel = viewModel;
        DataContext = viewModel;
        InitializeComponent();
    }

    private void SaveKey(object sender, RoutedEventArgs args)
    {
        if (PastedKey.Password.Trim().Length == 0) return;
        SecretStore.Save(PastedKey.Password.Trim());
        PastedKey.Clear();
        viewModel.Refresh();
    }

    private void RemoveKey(object sender, RoutedEventArgs args)
    {
        SecretStore.Save("");
        PastedKey.Clear();
        viewModel.Refresh();
    }
}
