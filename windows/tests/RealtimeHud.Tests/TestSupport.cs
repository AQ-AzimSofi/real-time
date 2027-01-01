using RealtimeHud.Audio;

namespace RealtimeHud.Tests;

public sealed class TemporaryDirectory : IDisposable
{
    public string Path { get; } = Directory.CreateTempSubdirectory("RealtimeHudTests-").FullName;

    public void Dispose() => Directory.Delete(Path, recursive: true);
}

public static class Tone
{
    public static float[] Seconds(double seconds) =>
        Enumerable.Range(0, (int)(seconds * SpeechResampler.SampleRate)).Select(index => 0.3f * MathF.Sin(index * 0.1f)).ToArray();
}
