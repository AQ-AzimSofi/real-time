using RealtimeHud.App;
using RealtimeHud.Audio;
using RealtimeHud.Intelligence;
using RealtimeHud.Session;
using RealtimeHud.Transcription;

namespace RealtimeHud.Tests;

public sealed class SessionControllerTests : IDisposable
{
    private readonly TemporaryDirectory directory = new();
    private readonly AppSettings settings = new();
    private readonly Dictionary<Speaker, FakeSource> sources = [];
    private readonly List<FakeTranscriber> transcribers = [];
    private readonly FakeModel model = new();
    private bool hasKey = true;
    private Speaker? brokenSource;

    public void Dispose() => directory.Dispose();

    private sealed class FakeSource(Action<float[]> onSamples, bool isBroken) : IAudioSource
    {
        public event Action<string>? StatusChanged;

        public Task StartAsync() => isBroken ? throw new CaptureException("no device") : Task.CompletedTask;

        public void Play(double seconds) => onSamples(Tone.Seconds(seconds));

        public void Report(string message) => StatusChanged?.Invoke(message);

        public ValueTask DisposeAsync() => ValueTask.CompletedTask;
    }

    private sealed class FakeTranscriber : ITranscriber
    {
        public event Action<TranscriptEvent>? EventReceived;

        public string? LastWords { get; init; }

        public int SamplesReceived { get; private set; }

        public void Start() { }

        public void Append(float[] samples) => SamplesReceived += samples.Length;

        public void Say(string text) => EventReceived?.Invoke(new TranscriptEvent(TranscriptEventKind.Final, text));

        public Task StopAsync()
        {
            if (LastWords is not null) Say(LastWords);
            return Task.CompletedTask;
        }
    }

    private sealed class FakeModel : ITextModel
    {
        public Task<string> GenerateJsonAsync(string system, string prompt) =>
            Task.FromResult("""{"en":"english","terms":[],"points":["point"],"todos":["todo"]}""");
    }

    /// <summary>xUnit's context runs posted work in parallel, unlike a UI thread. Without one, events are handled immediately.</summary>
    private SessionController CreateSession(string? lastWords = null)
    {
        SynchronizationContext.SetSynchronizationContext(null);
        return new SessionController(settings, new SessionServices(
            directory.Path,
            (speaker, onSamples) => sources[speaker] = new FakeSource(onSamples, speaker == brokenSource),
            _ =>
            {
                var transcriber = new FakeTranscriber { LastWords = lastWords };
                transcribers.Add(transcriber);
                return transcriber;
            },
            _ => model,
            () => hasKey ? new ApiKey("key", "test") : null));
    }

    private string[] Files(string pattern) => Directory.GetFiles(directory.Path, pattern);

    [Fact]
    public async Task RecordOnly_SavesOneAudioFileAndNeverUsesGemini()
    {
        settings.Engine = Engine.RecordOnly;
        hasKey = false;
        var session = CreateSession();

        await session.ToggleAsync();
        Assert.True(session.IsRecording);
        sources[Speaker.Me].Play(1);
        sources[Speaker.Them].Play(1);
        await session.ToggleAsync();

        Assert.False(session.IsRunning);
        Assert.Empty(transcribers);
        Assert.Single(Files("*_recording.m4a"));
        Assert.Empty(Files("*.md"));
        Assert.StartsWith("Recording saved:", session.Status);
    }

    [Fact]
    public async Task RecordOnly_RecordingHotkey_AlsoStartsAndStops()
    {
        settings.Engine = Engine.RecordOnly;
        var session = CreateSession();

        await session.ToggleRecordingAsync();
        Assert.True(session.IsRecording);
        sources[Speaker.Me].Play(1);
        await session.ToggleRecordingAsync();

        Assert.False(session.IsRunning);
        Assert.Single(Files("*_recording.m4a"));
    }

    [Fact]
    public async Task Gemini_RecordingHotkey_KeepsTheSessionRunningWhenRecordingStops()
    {
        var session = CreateSession();

        await session.ToggleRecordingAsync();
        sources[Speaker.Me].Play(1);
        await session.ToggleRecordingAsync();

        Assert.True(session.IsRunning);
        Assert.False(session.IsRecording);
        Assert.Equal(16_000, transcribers[0].SamplesReceived);
        await session.StopAsync();
    }

    [Fact]
    public async Task Gemini_WithoutKey_DoesNotStart()
    {
        hasKey = false;
        var session = CreateSession();

        await session.StartAsync();

        Assert.False(session.IsRunning);
        Assert.Contains("API key", session.Status);
    }

    [Fact]
    public async Task Gemini_TranslatesAndSavesTheTranscriptWithSummary()
    {
        settings.ShowTranslation = true;
        var session = CreateSession();

        await session.StartAsync();
        transcribers[1].Say("確認します。");
        await session.StopAsync();

        var transcript = File.ReadAllText(Assert.Single(Files("*.md")));
        Assert.Contains("相手: 確認します。\n  > english", transcript);
        Assert.Contains("## Summary\n\n- point", transcript);
    }

    [Fact]
    public async Task Gemini_FragmentsAreJoinedIntoOneSentence()
    {
        var session = CreateSession();
        await session.StartAsync();

        transcribers[1].Say("来週の会議は");
        transcribers[1].Say("十時からです。");

        Assert.Equal("来週の会議は十時からです。", Assert.Single(session.Segments).Japanese);
        await session.StopAsync();
    }

    [Fact]
    public async Task Gemini_WordsFinalizedDuringStop_AreKept()
    {
        settings.CaptureMic = false;
        var session = CreateSession(lastWords: "最後の一言");

        await session.StartAsync();
        await session.StopAsync();

        Assert.Contains("相手: 最後の一言", File.ReadAllText(Assert.Single(Files("*.md"))));
    }

    [Fact]
    public async Task Gemini_MicEchoOfTheSpeakers_IsDropped()
    {
        var session = CreateSession();
        await session.StartAsync();

        transcribers[1].Say("明日の会議は十時からです。");
        transcribers[0].Say("明日の会議は十時からです。");

        Assert.Equal(Speaker.Them, Assert.Single(session.Segments).Speaker);
        await session.StopAsync();
    }

    [Fact]
    public async Task OneBrokenSource_DoesNotStopTheOther()
    {
        brokenSource = Speaker.Me;
        var session = CreateSession();

        await session.StartAsync();

        Assert.True(session.IsRunning);
        Assert.Contains("自分 off: no device", session.Status);
        await session.StopAsync();
    }

    [Fact]
    public async Task NoWorkingSource_StopsWithAnErrorAndLeavesNoFiles()
    {
        brokenSource = Speaker.Me;
        settings.CaptureSystem = false;
        settings.Engine = Engine.RecordOnly;
        var session = CreateSession();

        await session.StartAsync();

        Assert.False(session.IsRunning);
        Assert.StartsWith("Error:", session.Status);
        Assert.Empty(Directory.GetFileSystemEntries(directory.Path));
    }

    [Fact]
    public async Task ClearScreen_KeepsTheSavedTranscript()
    {
        var session = CreateSession();
        await session.StartAsync();
        transcribers[1].Say("確認します。");

        session.ClearScreen();

        Assert.Empty(session.Segments);
        Assert.Contains("確認します。", session.TranscriptForClipboard());
        await session.StopAsync();
    }
}
