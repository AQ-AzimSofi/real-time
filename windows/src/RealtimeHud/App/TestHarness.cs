using System.Collections.Concurrent;
using System.Diagnostics;
using System.Text;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using NAudio.Wave;
using RealtimeHud.Audio;
using RealtimeHud.Intelligence;
using RealtimeHud.Session;
using RealtimeHud.Transcription;
using RealtimeHud.UI;

namespace RealtimeHud.App;

/// <summary>Command line checks without a meeting: --test, --explain, --snapshot and --capture-check.</summary>
internal static class TestHarness
{
    private static readonly string[] Commands = ["--test", "--explain", "--snapshot", "--capture-check"];

    public static bool Handles(string[] arguments) => arguments.Any(Commands.Contains);

    public static int Run(string[] arguments)
    {
        Console.OutputEncoding = Encoding.UTF8;
        try
        {
            if (Option(arguments, "--snapshot") is { } imagePath) SaveSnapshot(imagePath, arguments.Contains("--preview"));
            else if (Option(arguments, "--test") is { } audioPath) Task.Run(() => TranscribeFileAsync(audioPath)).GetAwaiter().GetResult();
            else if (arguments.Contains("--explain")) Task.Run(ExplainSampleAsync).GetAwaiter().GetResult();
            else if (arguments.Contains("--capture-check")) Task.Run(() => CheckCaptureAsync(Option(arguments, "--capture-check"))).GetAwaiter().GetResult();
            else throw new ArgumentException("usage: RealtimeHUD --test <audio file> | --explain | --snapshot <out.png> [--preview] | --capture-check [seconds]");
            return 0;
        }
        catch (Exception error)
        {
            Console.WriteLine($"FAILED: {error.Message}");
            return 1;
        }
    }

    private static string? Option(string[] arguments, string name) =>
        arguments.SkipWhile(argument => argument != name).Skip(1).FirstOrDefault();

    private static ApiKey RequireKey() =>
        ApiKeyResolver.Resolve("") ?? throw new InvalidOperationException("No Gemini API key found");

    private static async Task TranscribeFileAsync(string path)
    {
        var settings = new AppSettings();
        var key = RequireKey();
        var clock = Stopwatch.StartNew();
        var finals = new List<string>();
        var transcriber = new GeminiLiveTranscriber(new GeminiLiveConfig(key.Value, settings.LiveModel, settings.VocabularyTerms));
        transcriber.EventReceived += received =>
        {
            Console.WriteLine($"{clock.Elapsed.TotalSeconds,6:F2}s {received.Kind,-7}: {received.Text}");
            if (received.Kind == TranscriptEventKind.Final) finals.Add(received.Text);
        };
        transcriber.Start();
        await StreamFileAsync(path, transcriber);
        await transcriber.StopAsync();
        if (finals.Count == 0) throw new InvalidOperationException("No final transcript arrived");

        var assistant = new MeetingAssistant(new GeminiTextModel(key.Value, settings.TextModel));
        var analysis = await assistant.AnalyzeAsync(string.Concat(finals), [], []);
        Console.WriteLine($"EN: {analysis.En}");
        foreach (var term in analysis.Terms ?? []) Console.WriteLine($"TERM: {term.Word} ({term.Reading}) - {term.Meaning}");
        var summary = await assistant.UpdateSummaryAsync(MeetingSummary.Empty, finals.Select(text => $"相手: {text}").ToList());
        Console.WriteLine(TranscriptLog.SummaryMarkdown(summary));
    }

    /// <summary>Feeds the file in 100 ms chunks at real-time pace, like live capture would, then two seconds of silence.</summary>
    private static async Task StreamFileAsync(string path, GeminiLiveTranscriber transcriber)
    {
        using var reader = new MediaFoundationReader(path);
        var resampler = new SpeechResampler(reader.WaveFormat);
        var buffer = new byte[reader.WaveFormat.AverageBytesPerSecond / 10 / reader.WaveFormat.BlockAlign * reader.WaveFormat.BlockAlign];
        for (var bytes = reader.Read(buffer, 0, buffer.Length); bytes > 0; bytes = reader.Read(buffer, 0, buffer.Length))
        {
            transcriber.Append(resampler.Convert(buffer.AsSpan(0, bytes)));
            await Task.Delay(100);
        }
        foreach (var _ in Enumerable.Range(0, 20))
        {
            transcriber.Append(new float[SpeechResampler.SampleRate / 10]);
            await Task.Delay(100);
        }
    }

    private static async Task ExplainSampleAsync()
    {
        var lines = SampleContent.Segments.Select(segment => segment.Line).ToList();
        var assistant = new MeetingAssistant(new GeminiTextModel(RequireKey().Value, new AppSettings().TextModel));
        var explanation = await assistant.ExplainAsync(
            new ExplanationRequest(SampleContent.Summary, lines.SkipLast(2).ToList(), lines.TakeLast(2).ToList()));
        foreach (var point in explanation.Points) Console.WriteLine($"- {point}");
    }

    /// <summary>Opens both default devices together and prints what arrives each second. Nothing is saved or sent.</summary>
    private static async Task CheckCaptureAsync(string? requestedSeconds)
    {
        var seconds = int.Parse(requestedSeconds ?? "3");
        await Task.WhenAll(Enum.GetValues<Speaker>().Select(speaker => CheckSourceAsync(speaker, seconds)));
    }

    private static async Task CheckSourceAsync(Speaker speaker, int seconds)
    {
        var received = new ConcurrentQueue<float[]>();
        await using var source = new DeviceCapture(new CaptureOptions(speaker), received.Enqueue);
        source.StatusChanged += message => Console.WriteLine($"{speaker}: {message}");
        await source.StartAsync();
        foreach (var second in Enumerable.Range(1, seconds))
        {
            await Task.Delay(TimeSpan.FromSeconds(1));
            var samples = Enumerable.Range(0, received.Count).SelectMany(_ => received.TryDequeue(out var chunk) ? chunk : []).ToArray();
            var peak = samples.Select(Math.Abs).DefaultIfEmpty(0).Max();
            Console.WriteLine($"{speaker} {second}s: {samples.Length / (double)SpeechResampler.SampleRate:F2}s of audio, peak {peak:F4}");
        }
    }

    private static void SaveSnapshot(string path, bool isPreview)
    {
        var settings = new AppSettings { ShowTranslation = true, ShowTerms = true, TranscriptHeight = 260 };
        var session = new SessionController(settings, SessionServices.Live(settings));
        if (!isPreview) session.LoadDemo();
        var view = new OverlayView(new OverlayViewModel(session, settings) { IsPreviewing = isPreview });
        var window = new Window
        {
            Content = view,
            WindowStyle = WindowStyle.None,
            SizeToContent = SizeToContent.WidthAndHeight,
            Left = -3000,
            ShowInTaskbar = false,
            ShowActivated = false,
        };
        window.Show();
        window.Dispatcher.Invoke(() => { }, System.Windows.Threading.DispatcherPriority.ApplicationIdle);
        var image = new RenderTargetBitmap((int)view.ActualWidth * 2, (int)view.ActualHeight * 2, 192, 192, PixelFormats.Pbgra32);
        image.Render(view);
        var encoder = new PngBitmapEncoder { Frames = { BitmapFrame.Create(image) } };
        using var file = File.Create(path);
        encoder.Save(file);
        window.Close();
    }
}
