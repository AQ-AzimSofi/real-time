using System.Text.Json;
using System.Text.Json.Serialization;

namespace RealtimeHud.App;

[JsonConverter(typeof(JsonStringEnumConverter<Engine>))]
public enum Engine
{
    Gemini,
    RecordOnly,
}

[JsonConverter(typeof(JsonStringEnumConverter<OverlayCorner>))]
public enum OverlayCorner
{
    TopLeft,
    TopRight,
    BottomLeft,
    BottomRight,
}

public static class EngineNames
{
    public static string Label(this Engine engine) =>
        engine == Engine.Gemini ? "Gemini (cloud)" : "Record only (no transcription)";
}

public sealed class AppSettings : Observable
{
    private Engine engine = Engine.Gemini;
    private bool captureMic = true;
    private bool captureSystem = true;
    private bool echoCancellation;
    private bool saveAudio;
    private string liveModel = "gemini-3.5-transcribe-live";
    private string textModel = "gemini-3.5-flash-lite";
    private string apiKeyVariable = "";
    private string vocabulary = "";
    private double summaryIntervalSeconds = 60;
    private bool showTranslation;
    private bool showTerms;
    private bool showSummary = true;
    private double transcriptHeight = 180;
    private double summaryHeight = 120;
    private double overlayOpacity = 1;
    private double backgroundOpacity = 0.72;
    private double fontSize = 14;
    private string overlayScreen = "";
    private OverlayCorner overlayCorner = OverlayCorner.TopLeft;
    private string? savePath;

    public static string Folder { get; } =
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "RealtimeHUD");

    public Engine Engine { get => engine; set => Set(ref engine, value); }
    public bool CaptureMic { get => captureMic; set => Set(ref captureMic, value); }
    public bool CaptureSystem { get => captureSystem; set => Set(ref captureSystem, value); }
    public bool EchoCancellation { get => echoCancellation; set => Set(ref echoCancellation, value); }
    public bool SaveAudio { get => saveAudio; set => Set(ref saveAudio, value); }
    public string LiveModel { get => liveModel; set => Set(ref liveModel, value); }
    public string TextModel { get => textModel; set => Set(ref textModel, value); }
    /// <summary>Environment variable to read the key from; empty means automatic.</summary>
    public string ApiKeyVariable { get => apiKeyVariable; set => Set(ref apiKeyVariable, value); }
    public string Vocabulary { get => vocabulary; set => Set(ref vocabulary, value); }
    public double SummaryIntervalSeconds { get => summaryIntervalSeconds; set => Set(ref summaryIntervalSeconds, value); }
    public bool ShowTranslation { get => showTranslation; set => Set(ref showTranslation, value); }
    public bool ShowTerms { get => showTerms; set => Set(ref showTerms, value); }
    public bool ShowSummary { get => showSummary; set => Set(ref showSummary, value); }
    public double TranscriptHeight { get => transcriptHeight; set => Set(ref transcriptHeight, value); }
    public double SummaryHeight { get => summaryHeight; set => Set(ref summaryHeight, value); }
    public double OverlayOpacity { get => overlayOpacity; set => Set(ref overlayOpacity, value); }
    public double BackgroundOpacity { get => backgroundOpacity; set => Set(ref backgroundOpacity, value); }
    public double FontSize { get => fontSize; set => Set(ref fontSize, value); }
    /// <summary>A display device name such as \\.\DISPLAY2; empty means the primary display.</summary>
    public string OverlayScreen { get => overlayScreen; set => Set(ref overlayScreen, value); }
    public OverlayCorner OverlayCorner { get => overlayCorner; set => Set(ref overlayCorner, value); }

    [JsonIgnore]
    public IReadOnlyList<string> VocabularyTerms =>
        Vocabulary.Split([',', '、', '\n'], StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);

    public static AppSettings Load(string path)
    {
        var settings = Read(path);
        settings.savePath = path;
        return settings;
    }

    protected override void Notify(string name)
    {
        base.Notify(name);
        if (savePath is null) return;
        Directory.CreateDirectory(Path.GetDirectoryName(savePath)!);
        File.WriteAllText(savePath, JsonSerializer.Serialize(this));
    }

    private static AppSettings Read(string path)
    {
        if (!File.Exists(path)) return new AppSettings();
        try
        {
            return JsonSerializer.Deserialize<AppSettings>(File.ReadAllText(path)) ?? new AppSettings();
        }
        catch (JsonException error)
        {
            Session.DebugLog.Write($"settings file is damaged, using defaults: {error.Message}");
            return new AppSettings();
        }
    }
}
