using System.Runtime.InteropServices;
using NAudio.Wave;
using RealtimeHud.Audio;

namespace RealtimeHud.Tests;

public class SpeechResamplerTests
{
    private static readonly WaveFormat Stereo48k = WaveFormat.CreateIeeeFloatWaveFormat(48_000, 2);

    private static byte[] StereoTone(double hertz, int frames, int startFrame = 0)
    {
        var samples = Enumerable.Range(0, frames * 2)
            .Select(index => 0.5f * (float)Math.Sin(2 * Math.PI * hertz * (startFrame + index / 2) / 48_000))
            .ToArray();
        return MemoryMarshal.AsBytes<float>(samples).ToArray();
    }

    private static float[] ConvertOneSecond(double hertz)
    {
        var resampler = new SpeechResampler(Stereo48k);
        return Enumerable.Range(0, 100).SelectMany(chunk => resampler.Convert(StereoTone(hertz, 480, chunk * 480))).ToArray();
    }

    [Fact]
    public void Convert_Stereo48k_GivesOneThirdOfTheFrames() => Assert.InRange(ConvertOneSecond(440).Length, 15_800, 16_000);

    [Fact]
    public void Convert_SpeechFrequency_KeepsLevelAndHasNoClicksBetweenChunks()
    {
        var settled = ConvertOneSecond(440).Skip(1_000).ToArray();
        var largestStep = settled.Zip(settled.Skip(1), (first, second) => Math.Abs(second - first)).Max();

        Assert.InRange(settled.Max(), 0.45f, 0.55f);
        Assert.InRange(largestStep, 0, 0.5f * 2 * MathF.PI * 440 / 16_000 * 1.1f);
    }

    [Fact]
    public void Convert_ToneAboveTheOutputRange_IsRemoved() =>
        Assert.InRange(ConvertOneSecond(12_000).Skip(1_000).Max(), 0, 0.05f);

    [Fact]
    public void Convert_SurroundOutput_KeepsTheLevelOfTheFrontPair()
    {
        var resampler = new SpeechResampler(WaveFormat.CreateIeeeFloatWaveFormat(16_000, 8));
        var samples = Enumerable.Range(0, 16_000 * 8).Select(index => index % 8 < 2 ? 0.5f : 0f).ToArray();

        var converted = resampler.Convert(MemoryMarshal.AsBytes<float>(samples));

        Assert.InRange(converted[8_000], 0.49f, 0.51f);
    }

    [Fact]
    public void FromSamples_OutOfRange_IsClamped()
    {
        var values = MemoryMarshal.Cast<byte, short>(Pcm16.FromSamples([2f, -2f, 0.5f, 0f])).ToArray();

        Assert.Equal([short.MaxValue, -short.MaxValue, 16_383, 0], values);
    }
}

public sealed class MeetingRecordingTests : IDisposable
{
    private readonly TemporaryDirectory directory = new();

    public void Dispose() => directory.Dispose();

    private static double DurationSeconds(string path)
    {
        using var reader = new MediaFoundationReader(path);
        return reader.TotalTime.TotalSeconds;
    }

    [Fact]
    public async Task Finish_TwoTracks_MixesToTheLongestAndDeletesRawFolder()
    {
        var recording = new MeetingRecording(directory.Path);
        recording.Write(Tone.Seconds(1), Speaker.Me);
        recording.Write(Tone.Seconds(3), Speaker.Them);

        var output = await recording.FinishAsync();

        Assert.Equal(recording.OutputPath, output);
        Assert.InRange(DurationSeconds(output), 2.8, 3.2);
        Assert.False(Directory.Exists(recording.Folder));
    }

    [Fact]
    public async Task Write_BothTracks_CountsAllBytes()
    {
        var recording = new MeetingRecording(directory.Path);
        recording.Write(Tone.Seconds(1), Speaker.Me);
        recording.Write(Tone.Seconds(1), Speaker.Them);

        Assert.Equal(64_000, recording.TotalBytes);
        await recording.FinishAsync();
    }

    [Fact]
    public async Task Write_AfterAStall_PadsWithSilence()
    {
        var recording = new MeetingRecording(directory.Path, DateTime.Now.AddSeconds(-10));
        recording.Write(Tone.Seconds(1), Speaker.Me);

        Assert.InRange(recording.TotalBytes / 32_000.0, 9.8, 10.2);
        Assert.InRange(DurationSeconds(await recording.FinishAsync()), 9.5, 10.5);
    }

    [Fact]
    public async Task Finish_NothingCaptured_FailsAndKeepsRawFolder()
    {
        var recording = new MeetingRecording(directory.Path);

        await Assert.ThrowsAsync<InvalidDataException>(recording.FinishAsync);
        Assert.True(Directory.Exists(recording.Folder));
    }

    [Fact]
    public async Task Finalize_UnwritableOutput_KeepsRawFiles()
    {
        var folder = CrashedFolder("2026-01-01_100000");

        await Assert.ThrowsAnyAsync<Exception>(() => MeetingRecording.FinalizeAsync(folder, Path.Combine(directory.Path, "missing", "out.m4a")));

        Assert.Equal(32_000, new FileInfo(MeetingRecording.TrackPath(folder, Speaker.Me)).Length);
    }

    [Fact]
    public async Task RecoverLeftovers_FolderFromBeforeLaunch_IsFinalized()
    {
        var folder = CrashedFolder("2026-01-01_100000");

        var recovered = await MeetingRecording.RecoverLeftoversAsync(directory.Path, DateTime.Now.AddMinutes(1));

        Assert.Equal([Path.Combine(directory.Path, "2026-01-01_100000_recording.m4a")], recovered);
        Assert.InRange(DurationSeconds(recovered[0]), 0.8, 1.2);
        Assert.False(Directory.Exists(folder));
    }

    [Fact]
    public async Task RecoverLeftovers_FolderFromThisRun_IsLeftAlone()
    {
        var folder = CrashedFolder("2026-01-01_100000");

        Assert.Empty(await MeetingRecording.RecoverLeftoversAsync(directory.Path, DateTime.Now.AddMinutes(-1)));
        Assert.True(Directory.Exists(folder));
    }

    [Fact]
    public async Task Verify_MixShorterThanRawAudio_Fails()
    {
        var shortRecording = new MeetingRecording(directory.Path, DateTime.Now.AddSeconds(-1));
        shortRecording.Write(Tone.Seconds(1), Speaker.Me);
        var output = await shortRecording.FinishAsync();
        var longFolder = CrashedFolder("2026-01-01_100000", seconds: 5);

        Assert.Throws<InvalidDataException>(() => MeetingRecording.Verify(output, longFolder));
    }

    private string CrashedFolder(string stamp, int seconds = 1)
    {
        var folder = Directory.CreateDirectory(Path.Combine(directory.Path, $"{stamp}.recording")).FullName;
        File.WriteAllBytes(MeetingRecording.TrackPath(folder, Speaker.Me), Pcm16.FromSamples(Tone.Seconds(seconds)));
        return folder;
    }
}
