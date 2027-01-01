using System.Runtime.InteropServices;
using NAudio.CoreAudioApi;
using NAudio.Wave;
using RealtimeHud.Session;

namespace RealtimeHud.Audio;

public interface IAudioSource : IAsyncDisposable
{
    event Action<string>? StatusChanged;

    Task StartAsync();
}

public sealed record CaptureOptions(Speaker Speaker, bool CancelsEcho = false);

/// <summary>
/// Captures the default microphone (Me) or everything other apps play (Them).
/// Once a second it checks the stream and reopens it when the default microphone changed or audio stopped arriving
/// (headset unplugged, sleep), retrying until it works again.
/// </summary>
public sealed class DeviceCapture(CaptureOptions options, Action<float[]> onSamples) : IAudioSource
{
    private readonly CancellationTokenSource cancellation = new();
    private CaptureStream? stream;
    private Task supervision = Task.CompletedTask;

    public event Action<string>? StatusChanged;

    private string SourceName => options.Speaker == Speaker.Me ? "Mic" : "System audio";

    /// <summary>Audio devices are opened off the UI thread: their COM objects are used from capture threads.</summary>
    public async Task StartAsync()
    {
        stream = await Task.Run(() => CaptureStream.OpenAsync(options, onSamples));
        supervision = Task.Run(SuperviseAsync);
    }

    public async ValueTask DisposeAsync()
    {
        await cancellation.CancelAsync();
        await supervision;
        await Task.Run(() => stream?.Dispose());
        cancellation.Dispose();
    }

    private async Task SuperviseAsync()
    {
        using var timer = new PeriodicTimer(TimeSpan.FromSeconds(1));
        try
        {
            while (await timer.WaitForNextTickAsync(cancellation.Token)) await ReopenIfNeededAsync();
        }
        catch (OperationCanceledException)
        {
            DebugLog.Write($"{SourceName}: capture stopped");
        }
    }

    private async Task ReopenIfNeededAsync()
    {
        if (stream is { IsHealthy: true }) return;

        var wasLost = stream is null;
        stream?.Dispose();
        stream = null;
        try
        {
            stream = await CaptureStream.OpenAsync(options, onSamples);
            StatusChanged?.Invoke(stream.DeviceName is null ? $"{SourceName} restarted" : $"{SourceName} switched to {stream.DeviceName}");
        }
        catch (Exception error) when (error is CaptureException or COMException or InvalidOperationException)
        {
            if (wasLost) return;
            StatusChanged?.Invoke($"{SourceName} lost, retrying: {error.Message}");
        }
    }
}

public sealed class CaptureException(string message) : Exception(message);

internal sealed class CaptureStream : IDisposable
{
    private const int AccessDenied = unchecked((int)0x80070005);
    private static readonly TimeSpan SilentDeathTimeout = TimeSpan.FromSeconds(3);

    private readonly WasapiRecorder recorder;
    private readonly Speaker speaker;
    private readonly string? microphoneId;
    private long lastDataAt = Environment.TickCount64;
    private volatile bool hasStopped;

    private CaptureStream(WasapiRecorder recorder, Speaker speaker, Action<float[]> onSamples)
    {
        this.recorder = recorder;
        this.speaker = speaker;
        microphoneId = recorder.DeviceId;
        DeviceName = recorder.DeviceFriendlyName;
        var resampler = new SpeechResampler(recorder.WaveFormat);
        recorder.DataAvailable += (buffer, flags, _, _) =>
        {
            Interlocked.Exchange(ref lastDataAt, Environment.TickCount64);
            var isSilent = flags.HasFlag(AudioClientBufferFlags.Silent);
            var samples = resampler.Convert(isSilent ? new byte[buffer.Length] : buffer);
            if (samples.Length > 0) onSamples(samples);
        };
        recorder.RecordingStopped += (_, stopped) =>
        {
            hasStopped = true;
            if (stopped.Exception is null) return;
            DebugLog.Write($"capture {speaker.FileName()} stopped: {stopped.Exception.Message}");
        };
        recorder.StartRecording();
    }

    public string? DeviceName { get; }

    public bool IsHealthy =>
        !hasStopped
        && Environment.TickCount64 - Interlocked.Read(ref lastDataAt) < SilentDeathTimeout.TotalMilliseconds
        && (speaker == Speaker.Them || microphoneId == DefaultMicrophoneId());

    public static async Task<CaptureStream> OpenAsync(CaptureOptions options, Action<float[]> onSamples)
    {
        try
        {
            var recorder = options.Speaker == Speaker.Me ? BuildMicrophone(options.CancelsEcho) : await BuildSystemAudioAsync();
            return new CaptureStream(recorder, options.Speaker, onSamples);
        }
        catch (Exception error) when (error.HResult == AccessDenied)
        {
            throw new CaptureException("Microphone access denied (Windows Settings > Privacy & security > Microphone > Let desktop apps access your microphone)");
        }
    }

    public void Dispose() => recorder.Dispose();

    private static WasapiRecorder BuildMicrophone(bool cancelsEcho)
    {
        using var devices = new MMDeviceEnumerator();
        if (!devices.HasDefaultAudioEndpoint(DataFlow.Capture, Role.Console)) throw new CaptureException("No microphone found");
        var builder = new WasapiRecorderBuilder().WithDevice(devices.GetDefaultAudioEndpoint(DataFlow.Capture, Role.Console));
        return cancelsEcho ? builder.WithCommunicationsMode().Build() : builder.Build();
    }

    /// <summary>
    /// Takes what apps play before the speaker volume is applied and from every output device. Ordinary loopback capture
    /// records some devices after the volume, so a quiet speaker setting would make 相手 too quiet to transcribe.
    /// </summary>
    private static Task<WasapiRecorder> BuildSystemAudioAsync() => new WasapiRecorderBuilder()
        .WithProcessLoopback((uint)Environment.ProcessId, ProcessLoopbackMode.ExcludeTargetProcessTree)
        .WithFormat(WaveFormat.CreateIeeeFloatWaveFormat(48_000, 2))
        .BuildAsync();

    private static string? DefaultMicrophoneId()
    {
        using var devices = new MMDeviceEnumerator();
        if (!devices.HasDefaultAudioEndpoint(DataFlow.Capture, Role.Console)) return null;
        using var device = devices.GetDefaultAudioEndpoint(DataFlow.Capture, Role.Console);
        return device.ID;
    }
}
