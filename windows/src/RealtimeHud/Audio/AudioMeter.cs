using RealtimeHud.Session;

namespace RealtimeHud.Audio;

/// <summary>Reports the level for the overlay, and every 5 s the peak to the log, so "no transcript" can be told apart from "no audio".</summary>
public sealed class AudioMeter(Speaker speaker, Action<float> onLevel)
{
    private static readonly TimeSpan LevelInterval = TimeSpan.FromMilliseconds(100);
    private static readonly TimeSpan LogInterval = TimeSpan.FromSeconds(5);

    private DateTime lastLevelAt = DateTime.UtcNow;
    private DateTime lastLogAt = DateTime.UtcNow;
    private float levelPeak;
    private float logPeak;
    private int buffers;

    /// <summary>Called from one capture thread at a time.</summary>
    public void Record(float[] samples)
    {
        var peak = samples.Max(Math.Abs);
        levelPeak = Math.Max(levelPeak, peak);
        logPeak = Math.Max(logPeak, peak);
        buffers++;
        ReportLevel();
        ReportLog();
    }

    private void ReportLevel()
    {
        if (DateTime.UtcNow - lastLevelAt < LevelInterval) return;
        onLevel(levelPeak);
        levelPeak = 0;
        lastLevelAt = DateTime.UtcNow;
    }

    private void ReportLog()
    {
        if (DateTime.UtcNow - lastLogAt < LogInterval) return;
        DebugLog.Write($"audio {speaker.FileName()}: {buffers} buffers, peak {logPeak:F3}");
        buffers = 0;
        logPeak = 0;
        lastLogAt = DateTime.UtcNow;
    }
}
