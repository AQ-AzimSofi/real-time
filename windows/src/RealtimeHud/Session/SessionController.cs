using System.Collections.Immutable;
using System.Collections.ObjectModel;
using RealtimeHud.App;
using RealtimeHud.Audio;
using RealtimeHud.Intelligence;
using RealtimeHud.Transcription;

namespace RealtimeHud.Session;

/// <summary>Everything a session talks to outside the process, replaceable in tests.</summary>
public sealed record SessionServices(
    string Directory,
    Func<Speaker, Action<float[]>, IAudioSource> CreateSource,
    Func<ApiKey, ITranscriber> CreateTranscriber,
    Func<ApiKey, ITextModel> CreateTextModel,
    Func<ApiKey?> ResolveApiKey)
{
    public static SessionServices Live(AppSettings settings) => new(
        TranscriptLog.DefaultDirectory,
        (speaker, onSamples) => new DeviceCapture(new CaptureOptions(speaker, settings.EchoCancellation), onSamples),
        key => new GeminiLiveTranscriber(new GeminiLiveConfig(key.Value, settings.LiveModel, settings.VocabularyTerms)),
        key => new GeminiTextModel(key.Value, settings.TextModel),
        () => ApiKeyResolver.Resolve(settings.ApiKeyVariable));
}

/// <summary>Runs one meeting: capture, transcription, translation, summary and recording. Used from the UI thread.</summary>
public sealed class SessionController(AppSettings settings, SessionServices services) : Observable
{
    private static readonly TimeSpan FragmentTimeout = TimeSpan.FromSeconds(2);
    private static readonly TimeSpan EchoWindow = TimeSpan.FromSeconds(15);
    private static readonly TimeSpan AnalysisTimeout = TimeSpan.FromSeconds(10);
    private const int StalledAfterSeconds = 3;

    private readonly SynchronizationContext? uiContext = SynchronizationContext.Current;
    private readonly SemaphoreSlim transition = new(1);
    private readonly List<IAudioSource> sources = [];
    private readonly List<Task> analyses = [];
    private readonly Dictionary<Speaker, ITranscriber> transcribers = [];
    private readonly Dictionary<Speaker, string> pendingText = [];
    private readonly Dictionary<Speaker, CancellationTokenSource> flushTimers = [];

    private CancellationTokenSource? summaryLoop;
    private CancellationTokenSource? recordingWatch;
    private MeetingAssistant? assistant;
    private TranscriptLog? log;
    private volatile MeetingRecording? recording;
    private int summarizedCount;
    private int clearCount;

    private bool isRunning;
    private bool isRecordOnly;
    private string status = "Idle";
    private DateTime startedAt;
    private DateTime recordingStartedAt;
    private bool isRecording;
    private long recordingBytes;
    private bool isRecordingStalled;
    private bool isExplaining;
    private bool isSummarizing;
    private float micLevel;
    private float systemLevel;
    private MeetingSummary summary = MeetingSummary.Empty;
    private Explanation? explanation;
    private ImmutableList<Term> terms = [];
    private ImmutableDictionary<Speaker, string> partials = ImmutableDictionary<Speaker, string>.Empty;

    public ObservableCollection<Segment> Segments { get; } = [];

    public bool IsRunning { get => isRunning; private set => Set(ref isRunning, value); }
    public bool IsRecordOnly { get => isRecordOnly; private set => Set(ref isRecordOnly, value); }
    public DateTime StartedAt { get => startedAt; private set => Set(ref startedAt, value); }
    public bool IsRecording { get => isRecording; private set => Set(ref isRecording, value); }
    public DateTime RecordingStartedAt { get => recordingStartedAt; private set => Set(ref recordingStartedAt, value); }
    public long RecordingBytes { get => recordingBytes; private set => Set(ref recordingBytes, value); }
    public bool IsRecordingStalled { get => isRecordingStalled; private set => Set(ref isRecordingStalled, value); }
    public bool IsExplaining { get => isExplaining; private set => Set(ref isExplaining, value); }
    public bool IsSummarizing { get => isSummarizing; private set => Set(ref isSummarizing, value); }
    public float MicLevel { get => micLevel; private set => Set(ref micLevel, value); }
    public float SystemLevel { get => systemLevel; private set => Set(ref systemLevel, value); }
    public MeetingSummary Summary { get => summary; private set => Set(ref summary, value); }
    public Explanation? Explanation { get => explanation; private set => Set(ref explanation, value); }
    public ImmutableList<Term> Terms { get => terms; private set => Set(ref terms, value); }
    public ImmutableDictionary<Speaker, string> Partials { get => partials; private set => Set(ref partials, value); }

    public string Status
    {
        get => status;
        private set
        {
            Set(ref status, value);
            DebugLog.Write($"status: {value}");
        }
    }

    public string? LogPath => log?.FilePath;

    public void Announce(string message) => Status = message;

    public Task ToggleAsync() => InTransitionAsync(() => IsRunning ? StopCoreAsync() : StartCoreAsync());

    public Task StartAsync() => InTransitionAsync(StartCoreAsync);

    public Task StopAsync() => InTransitionAsync(StopCoreAsync);

    public Task RestartAsync() => InTransitionAsync(async () =>
    {
        await StopCoreAsync();
        await StartCoreAsync();
    });

    /// <summary>Starts a recording at any moment, starting a session first if needed, or stops the current one.</summary>
    public Task ToggleRecordingAsync() => InTransitionAsync(async () =>
    {
        if (IsRecordOnly && IsRunning)
        {
            await StopCoreAsync();
            return;
        }
        if (IsRecording)
        {
            Status = await StopRecordingAsync();
            return;
        }
        if (!IsRunning) await StartCoreAsync();
        if (IsRunning && !IsRecording) StartRecording();
    });

    /// <summary>The whole session file, including lines cleared from the screen, plus the summary so far while running.</summary>
    public string? TranscriptForClipboard()
    {
        if (log is null) return null;
        var current = IsRunning ? TranscriptLog.SummaryMarkdown(Summary, "Summary (so far)") : null;
        return log.Contents + current;
    }

    /// <summary>Empties the overlay only. The file keeps everything, and the next summary starts from here.</summary>
    public void ClearScreen()
    {
        Segments.Clear();
        Terms = [];
        Summary = MeetingSummary.Empty;
        Explanation = null;
        summarizedCount = 0;
        clearCount++;
    }

    public async Task SummarizeNowAsync()
    {
        if (assistant is null)
        {
            Status = "要約 needs a running or finished Gemini session";
            return;
        }
        if (Segments.Count <= summarizedCount)
        {
            Status = "要約 is up to date";
            return;
        }
        await RefreshSummaryAsync();
    }

    /// <summary>Explains roughly the last minute, with the 要約 and earlier lines as background.</summary>
    public async Task ExplainRecentAsync()
    {
        if (assistant is null)
        {
            Status = "説明 needs a running or finished Gemini session";
            return;
        }
        if (IsExplaining) return;
        var request = BuildExplanationRequest();
        if (request.LastLines.Count == 0)
        {
            Status = "Nothing to explain yet";
            return;
        }
        var clearCountAtRequest = clearCount;
        IsExplaining = true;
        try
        {
            var result = await assistant.ExplainAsync(request);
            if (clearCount != clearCountAtRequest) return;
            Explanation = result;
            log?.Note($"説明: {string.Join(" / ", result.Points)}");
        }
        catch (Exception error)
        {
            Status = $"説明: {error.Message}";
        }
        finally
        {
            IsExplaining = false;
        }
    }

    public void LoadDemo(int extraLines = 0)
    {
        StartedAt = DateTime.Now.AddSeconds(-754);
        IsRunning = true;
        Status = "Listening";
        foreach (var segment in SampleContent.Segments) Segments.Add(segment);
        foreach (var index in Enumerable.Range(1, extraLines))
        {
            var speaker = index % 2 == 0 ? Speaker.Me : Speaker.Them;
            Segments.Add(new Segment(speaker, DateTime.Now, $"追加の発言その{index}です。議題の確認をお願いします。"));
        }
        Partials = SampleContent.Partials;
        Terms = SampleContent.Terms;
        Summary = SampleContent.Summary;
        RecordingStartedAt = DateTime.Now.AddSeconds(-95);
        RecordingBytes = 6_100_000;
        IsRecording = true;
        MicLevel = 0.1f;
        SystemLevel = 0.2f;
    }

    private async Task InTransitionAsync(Func<Task> change)
    {
        await transition.WaitAsync();
        try
        {
            await change();
        }
        finally
        {
            transition.Release();
        }
    }

    // Start and stop

    private async Task StartCoreAsync()
    {
        if (IsRunning) return;
        var engine = settings.Engine;
        var key = engine == Engine.Gemini ? services.ResolveApiKey() : null;
        if (engine == Engine.Gemini && key is null)
        {
            Status = "Error: Gemini API key is not set (tray icon > Settings)";
            return;
        }

        ClearScreen();
        log = null;
        StartedAt = DateTime.Now;
        IsRecordOnly = engine == Engine.RecordOnly;
        IsRunning = true;
        Status = "Starting";
        assistant = key is null ? null : new MeetingAssistant(services.CreateTextModel(key));

        var problems = await StartSourcesAsync(key);
        if (sources.Count == 0)
        {
            var reason = problems.Count == 0 ? "Turn on the microphone or system audio in Settings" : string.Join(" / ", problems);
            await AbortStartAsync(reason);
            return;
        }
        if (key is not null)
        {
            log = new TranscriptLog(StartedAt, $"{engine.Label()}, {settings.LiveModel}", services.Directory);
            StartSummaryLoop();
        }
        Status = string.Join(". ", problems.Prepend(IsRecordOnly ? "Recording only" : "Listening"));
        if (!IsRecordOnly && !settings.SaveAudio) return;
        StartRecording();
        if (IsRecordOnly && !IsRecording) await AbortStartAsync(Status);
    }

    private async Task AbortStartAsync(string reason)
    {
        await StopCoreAsync();
        Status = reason.StartsWith("Error") ? reason : $"Error: {reason}";
    }

    /// <summary>Each source starts independently: a denied permission on one must not take down the other.</summary>
    private async Task<IReadOnlyList<string>> StartSourcesAsync(ApiKey? key)
    {
        var problems = new List<string>();
        foreach (var speaker in EnabledSpeakers())
        {
            try
            {
                await StartSourceAsync(speaker, key);
            }
            catch (Exception error)
            {
                problems.Add($"{speaker.Label()} off: {error.Message}");
            }
        }
        return problems;
    }

    private IEnumerable<Speaker> EnabledSpeakers()
    {
        if (settings.CaptureMic) yield return Speaker.Me;
        if (settings.CaptureSystem) yield return Speaker.Them;
    }

    private async Task StartSourceAsync(Speaker speaker, ApiKey? key)
    {
        var transcriber = key is null ? null : services.CreateTranscriber(key);
        var meter = new AudioMeter(speaker, level => OnUi(() => ShowLevel(speaker, level)));
        var source = services.CreateSource(speaker, samples =>
        {
            meter.Record(samples);
            recording?.Write(samples, speaker);
            transcriber?.Append(samples);
        });
        source.StatusChanged += message => OnUi(() => Status = message);
        await source.StartAsync();
        sources.Add(source);
        if (transcriber is null) return;

        transcriber.EventReceived += received => OnUi(() => HandleTranscript(received, speaker));
        transcribers[speaker] = transcriber;
        transcriber.Start();
    }

    private async Task StopCoreAsync()
    {
        if (!IsRunning) return;
        Status = "Stopping";
        summaryLoop?.Cancel();
        foreach (var source in sources) await source.DisposeAsync();
        sources.Clear();
        var recordingResult = IsRecording ? await StopRecordingAsync() : null;

        await Task.WhenAll(transcribers.Values.Select(transcriber => transcriber.StopAsync()));
        transcribers.Clear();
        FlushPending(Speaker.Them);
        FlushPending(Speaker.Me);
        Partials = Partials.Clear();
        await FinishLogAsync();

        MicLevel = 0;
        SystemLevel = 0;
        IsRunning = false;
        Status = recordingResult ?? (log is null ? "Stopped" : $"Stopped. Transcript saved to {Path.GetFileName(log.FilePath)}");
    }

    private async Task FinishLogAsync()
    {
        if (log is null) return;
        await Task.WhenAny(Task.WhenAll(analyses), Task.Delay(AnalysisTimeout));
        analyses.Clear();
        while (IsSummarizing) await Task.Delay(100);
        await RefreshSummaryAsync();
        log.Finish(Summary);
    }

    private void ShowLevel(Speaker speaker, float level)
    {
        if (speaker == Speaker.Me) MicLevel = level;
        else SystemLevel = level;
    }

    private void OnUi(Action action)
    {
        if (uiContext is null)
        {
            action();
            return;
        }
        uiContext.Post(_ => action(), null);
    }

    // Recording

    private void StartRecording()
    {
        try
        {
            var started = new MeetingRecording(services.Directory);
            RecordingStartedAt = started.StartedAt;
            RecordingBytes = 0;
            IsRecordingStalled = false;
            IsRecording = true;
            recording = started;
            log?.Note("● 録音開始");
            recordingWatch = new CancellationTokenSource();
            _ = WatchRecordingAsync(started, recordingWatch.Token);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException)
        {
            Status = $"Error: Recording could not start: {error.Message}";
        }
    }

    /// <summary>A badge that keeps growing proves audio is being saved; it turns into a warning when the bytes stop.</summary>
    private async Task WatchRecordingAsync(MeetingRecording watched, CancellationToken token)
    {
        var unchangedSeconds = 0;
        while (!token.IsCancellationRequested)
        {
            await Task.Delay(TimeSpan.FromSeconds(1));
            if (token.IsCancellationRequested) return;
            unchangedSeconds = watched.TotalBytes == RecordingBytes ? unchangedSeconds + 1 : 0;
            RecordingBytes = watched.TotalBytes;
            IsRecordingStalled = unchangedSeconds >= StalledAfterSeconds;
        }
    }

    private async Task<string> StopRecordingAsync()
    {
        var finished = recording;
        if (finished is null) return Status;
        recording = null;
        recordingWatch?.Cancel();
        IsRecording = false;
        IsRecordingStalled = false;
        Status = "Saving recording…";
        try
        {
            var name = Path.GetFileName(await finished.FinishAsync());
            log?.Note($"■ 録音停止: {name}");
            return $"Recording saved: {name}";
        }
        catch (Exception error)
        {
            return $"Recording kept as raw audio in {Path.GetFileName(finished.Folder)}: {error.Message}";
        }
    }

    // Transcript

    private void HandleTranscript(TranscriptEvent received, Speaker speaker)
    {
        if (!IsRunning) return;
        switch (received.Kind)
        {
            case TranscriptEventKind.Partial:
                Partials = Partials.SetItem(speaker, pendingText.GetValueOrDefault(speaker, "") + received.Text);
                break;
            case TranscriptEventKind.Final:
                CollectFinal(received.Text.Trim(), speaker);
                break;
            default:
                Status = received.Text;
                break;
        }
    }

    /// <summary>
    /// Gemini finalizes on short pauses, often mid-sentence. Fragments are joined until the sentence ends
    /// or the speaker is quiet for 2 s, so translation sees whole sentences.
    /// </summary>
    private void CollectFinal(string text, Speaker speaker)
    {
        var joined = pendingText.GetValueOrDefault(speaker, "") + text;
        pendingText[speaker] = joined;
        Partials = Partials.SetItem(speaker, joined);
        CancelFlushTimer(speaker);
        if (FragmentJoining.ShouldFlush(joined))
        {
            FlushPending(speaker);
            return;
        }
        var timer = new CancellationTokenSource();
        flushTimers[speaker] = timer;
        _ = FlushLaterAsync(speaker, timer.Token);
    }

    private async Task FlushLaterAsync(Speaker speaker, CancellationToken token)
    {
        await Task.Delay(FragmentTimeout);
        if (token.IsCancellationRequested) return;
        FlushPending(speaker);
    }

    private void CancelFlushTimer(Speaker speaker)
    {
        if (flushTimers.Remove(speaker, out var timer)) timer.Cancel();
    }

    private void FlushPending(Speaker speaker)
    {
        CancelFlushTimer(speaker);
        if (!pendingText.Remove(speaker, out var text)) return;
        Partials = Partials.Remove(speaker);
        if (speaker == Speaker.Me && IsEchoOfOthers(text))
        {
            DebugLog.Write("dropped a mic line that echoed the speakers");
            return;
        }
        AddSegment(new Segment(speaker, DateTime.Now, text));
    }

    private bool IsEchoOfOthers(string text)
    {
        var cutoff = DateTime.Now - EchoWindow;
        var recent = Segments
            .Where(segment => segment.Speaker == Speaker.Them && segment.Time >= cutoff)
            .Select(segment => segment.Japanese);
        return EchoDetection.IsEcho(text, string.Concat(recent) + Partials.GetValueOrDefault(Speaker.Them, ""));
    }

    private void AddSegment(Segment segment)
    {
        var context = Segments.TakeLast(4).Select(earlier => earlier.Line).ToList();
        Segments.Add(segment);
        if (assistant is null || !(settings.ShowTranslation || settings.ShowTerms))
        {
            log?.Append(segment);
            return;
        }
        analyses.RemoveAll(analysis => analysis.IsCompleted);
        analyses.Add(AnalyzeAsync(assistant, segment, context));
    }

    private async Task AnalyzeAsync(MeetingAssistant translator, Segment segment, IReadOnlyList<string> context)
    {
        var sessionLog = log;
        try
        {
            var knownTerms = Terms.Select(term => term.Word).ToList();
            var analysis = await translator.AnalyzeAsync(segment.Japanese, context, knownTerms);
            var translated = segment with { English = analysis.En };
            sessionLog?.Append(translated);
            var index = Segments.IndexOf(segment);
            if (index < 0) return;
            Segments[index] = translated;
            var known = Terms.Select(term => term.Word).ToHashSet();
            Terms = Terms.InsertRange(0, (analysis.Terms ?? []).Where(term => !known.Contains(term.Word)));
        }
        catch (Exception error)
        {
            Status = $"Translate: {error.Message}";
            sessionLog?.Append(segment);
        }
    }

    // Summary

    private void StartSummaryLoop()
    {
        summaryLoop = new CancellationTokenSource();
        _ = RunSummaryLoopAsync(summaryLoop.Token);
    }

    private async Task RunSummaryLoopAsync(CancellationToken token)
    {
        while (!token.IsCancellationRequested)
        {
            await Task.Delay(TimeSpan.FromSeconds(Math.Max(15, settings.SummaryIntervalSeconds)));
            if (token.IsCancellationRequested) return;
            await RefreshSummaryAsync();
        }
    }

    private async Task RefreshSummaryAsync()
    {
        if (assistant is null || IsSummarizing || Segments.Count <= summarizedCount) return;
        var freshLines = Segments.Skip(summarizedCount).Select(segment => segment.Line).ToList();
        var targetCount = Segments.Count;
        var clearCountAtRequest = clearCount;
        IsSummarizing = true;
        try
        {
            var updated = await assistant.UpdateSummaryAsync(Summary, freshLines);
            if (clearCount != clearCountAtRequest) return;
            Summary = updated;
            summarizedCount = targetCount;
        }
        catch (Exception error)
        {
            Status = $"Summary: {error.Message}";
        }
        finally
        {
            IsSummarizing = false;
        }
    }

    private ExplanationRequest BuildExplanationRequest()
    {
        var cutoff = DateTime.Now.AddMinutes(-1);
        var lines = Segments.Select(segment => segment.Line).ToList();
        var recentCount = Math.Max(Segments.Count(segment => segment.Time >= cutoff), Math.Min(3, lines.Count));
        var unfinished = Partials.Select(partial => $"{partial.Key.Label()}: {partial.Value}");
        return new ExplanationRequest(
            Summary,
            lines.SkipLast(recentCount).TakeLast(40).ToList(),
            lines.TakeLast(recentCount).Concat(unfinished).ToList());
    }
}
