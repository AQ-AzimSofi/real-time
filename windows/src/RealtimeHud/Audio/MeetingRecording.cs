using NAudio.MediaFoundation;
using NAudio.Wave;
using NAudio.Wave.SampleProviders;
using RealtimeHud.Session;

namespace RealtimeHud.Audio;

/// <summary>
/// One recording, built to survive crashes: each source is appended as raw 16-bit PCM to its own file in a
/// `.recording` folder, so every byte written is recoverable. On stop both tracks are mixed into one `.m4a`,
/// the result is verified, and only then is the raw folder deleted.
/// </summary>
public sealed class MeetingRecording
{
    private const int BytesPerSecond = SpeechResampler.SampleRate * 2;
    /// <summary>A source that stalls longer than this is padded with silence so both tracks stay aligned in time.</summary>
    private const long GapToleranceBytes = BytesPerSecond / 4;
    private static readonly TimeSpan SyncInterval = TimeSpan.FromSeconds(5);
    private static readonly Speaker[] Speakers = [Speaker.Me, Speaker.Them];

    private readonly Lock gate = new();
    private readonly Dictionary<Speaker, FileStream> tracks;
    private DateTime lastSyncAt = DateTime.UtcNow;
    private bool isClosed;

    public MeetingRecording(string directory, DateTime? startedAt = null)
    {
        StartedAt = startedAt ?? DateTime.Now;
        var stamp = StartedAt.ToString("yyyy-MM-dd_HHmmss");
        Folder = Path.Combine(directory, $"{stamp}.recording");
        OutputPath = OutputPathFor(Folder);
        Directory.CreateDirectory(Folder);
        tracks = Speakers.ToDictionary(
            speaker => speaker,
            speaker => new FileStream(TrackPath(Folder, speaker), FileMode.CreateNew, FileAccess.Write, FileShare.Read));
    }

    public string Folder { get; }

    public string OutputPath { get; }

    public DateTime StartedAt { get; }

    public long TotalBytes { get; private set; }

    /// <summary>Takes 16 kHz mono samples. Safe to call from any thread.</summary>
    public void Write(float[] samples, Speaker speaker)
    {
        var pcm = Pcm16.FromSamples(samples);
        var arrivedAt = DateTime.Now;
        lock (gate)
        {
            if (isClosed) return;
            Append(tracks[speaker], pcm, arrivedAt);
            SyncIfDue();
        }
    }

    public Task<string> FinishAsync()
    {
        lock (gate)
        {
            isClosed = true;
            foreach (var track in tracks.Values)
            {
                track.Flush(flushToDisk: true);
                track.Dispose();
            }
        }
        return FinalizeAsync(Folder, OutputPath);
    }

    public static Task<string> FinalizeAsync(string folder, string outputPath) => Task.Run(() =>
    {
        Mix(folder, outputPath);
        Verify(outputPath, folder);
        Directory.Delete(folder, recursive: true);
        return outputPath;
    });

    /// <summary>Finishes folders left behind by a crash. Folders created after launch belong to this run and are skipped.</summary>
    public static async Task<IReadOnlyList<string>> RecoverLeftoversAsync(string directory, DateTime createdBefore)
    {
        if (!Directory.Exists(directory)) return [];
        var leftovers = Directory.GetDirectories(directory, "*.recording")
            .Where(folder => Directory.GetCreationTime(folder) < createdBefore);
        var recovered = new List<string>();
        foreach (var folder in leftovers)
        {
            try
            {
                recovered.Add(await FinalizeAsync(folder, OutputPathFor(folder)));
                DebugLog.Write($"recovered recording: {Path.GetFileName(folder)}");
            }
            catch (Exception error)
            {
                DebugLog.Write($"recovery failed for {Path.GetFileName(folder)}, raw audio kept: {error.Message}");
            }
        }
        return recovered;
    }

    /// <summary>The mixed file must open and be as long as the longest raw track (within half a second).</summary>
    public static void Verify(string path, string folder)
    {
        var expectedSeconds = LongestTrackBytes(folder) / (double)BytesPerSecond;
        using var reader = new MediaFoundationReader(path);
        var actualSeconds = reader.TotalTime.TotalSeconds;
        if (Math.Abs(actualSeconds - expectedSeconds) <= 0.5) return;
        throw new InvalidDataException($"Mixed file is {actualSeconds:F1}s but the raw audio is {expectedSeconds:F1}s; raw files kept");
    }

    public static string TrackPath(string folder, Speaker speaker) => Path.Combine(folder, $"{speaker.FileName()}.pcm");

    private static string OutputPathFor(string folder) => $"{Path.ChangeExtension(folder, null)}_recording.m4a";

    private static long LongestTrackBytes(string folder) => Speakers
        .Select(speaker => new FileInfo(TrackPath(folder, speaker)))
        .Where(track => track.Exists)
        .Select(track => track.Length)
        .DefaultIfEmpty(0)
        .Max();

    private void Append(FileStream track, byte[] pcm, DateTime arrivedAt)
    {
        var expectedEnd = (long)((arrivedAt - StartedAt).TotalSeconds * SpeechResampler.SampleRate) * 2;
        var gap = expectedEnd - pcm.Length - track.Length;
        var padding = gap > GapToleranceBytes ? gap : 0;
        try
        {
            if (padding > 0) track.SetLength(track.Length + padding);
            track.Seek(0, SeekOrigin.End);
            track.Write(pcm);
            TotalBytes += padding + pcm.Length;
        }
        catch (IOException error)
        {
            DebugLog.Write($"recording write failed: {error.Message}");
        }
    }

    private void SyncIfDue()
    {
        if (DateTime.UtcNow - lastSyncAt < SyncInterval) return;
        lastSyncAt = DateTime.UtcNow;
        foreach (var track in tracks.Values) track.Flush(flushToDisk: true);
    }

    private static void Mix(string folder, string outputPath)
    {
        if (LongestTrackBytes(folder) == 0) throw new InvalidDataException("No audio was captured");

        var format = new WaveFormat(SpeechResampler.SampleRate, 16, 1);
        var tracks = Speakers
            .Select(speaker => TrackPath(folder, speaker))
            .Where(File.Exists)
            .Select(File.OpenRead)
            .ToList();
        try
        {
            var mixed = new MixingSampleProvider(tracks.Select(track => new RawSourceWaveStream(track, format).ToSampleProvider()));
            // The Windows AAC encoder accepts only 44.1 or 48 kHz input and at least 96 kbps.
            var encoderInput = new WdlResamplingSampleProvider(mixed, 48_000).ToWaveProvider16();
            MediaFoundationApi.Startup();
            MediaFoundationEncoder.EncodeToAac(encoderInput, outputPath, 96_000);
        }
        finally
        {
            tracks.ForEach(track => track.Dispose());
        }
    }
}
