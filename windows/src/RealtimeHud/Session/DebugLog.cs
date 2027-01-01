namespace RealtimeHud.Session;

/// <summary>Plain-text diagnostics next to the transcripts: statuses, errors and per-source audio levels.</summary>
public static class DebugLog
{
    private static readonly Lock Gate = new();

    public static string FilePath { get; } = Path.Combine(TranscriptLog.DefaultDirectory, "debug.log");

    public static void Write(string message)
    {
        lock (Gate)
        {
            try
            {
                Directory.CreateDirectory(TranscriptLog.DefaultDirectory);
                File.AppendAllText(FilePath, $"{DateTime.Now:HH:mm:ss.fff} {message}\n");
            }
            catch (IOException)
            {
                // Diagnostics must never stop a meeting, for example while a sync client holds the file.
            }
        }
    }
}
