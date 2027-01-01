using System.Text;
using RealtimeHud.Audio;
using RealtimeHud.Intelligence;

namespace RealtimeHud.Session;

public sealed record Segment(Speaker Speaker, DateTime Time, string Japanese, string? English = null)
{
    public Guid Id { get; } = Guid.NewGuid();

    public string Line => $"{Speaker.Label()}: {Japanese}";
}

/// <summary>
/// Appends every finished segment to a Markdown file so a meeting can be turned into 議事録 later.
/// Text that cannot be written because another program locks the file is kept and written with the next line.
/// </summary>
public sealed class TranscriptLog
{
    private readonly StringBuilder unwritten = new();

    public static string DefaultDirectory { get; } =
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments), "RealtimeHUD");

    public TranscriptLog(DateTime startedAt, string engine, string directory)
    {
        Directory.CreateDirectory(directory);
        FilePath = Path.Combine(directory, $"{startedAt:yyyy-MM-dd_HHmmss}.md");
        Write($"# Meeting {startedAt:yyyy-MM-dd HH:mm}\n\nEngine: {engine}\n\n## Transcript\n\n");
    }

    public string FilePath { get; }

    public string Contents
    {
        get
        {
            using var file = new FileStream(FilePath, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
            using var reader = new StreamReader(file);
            return reader.ReadToEnd() + unwritten;
        }
    }

    public void Append(Segment segment)
    {
        var english = segment.English is null ? "" : $"\n  > {segment.English}";
        Write($"- [{segment.Time:HH:mm:ss}] {segment.Line}{english}\n");
    }

    public void Note(string text) => Write($"- [{DateTime.Now:HH:mm:ss}] {text}\n");

    public void Finish(MeetingSummary summary) => Write(SummaryMarkdown(summary) ?? "");

    public static string? SummaryMarkdown(MeetingSummary summary, string title = "Summary")
    {
        if (summary.IsEmpty) return null;
        var points = string.Join("\n", summary.Points.Select(point => $"- {point}"));
        var todos = string.Join("\n", summary.Todos.Select(todo => $"- [ ] {todo}"));
        return $"\n## {title}\n\n{points}\n\n## TODO\n\n{todos}\n";
    }

    private void Write(string text)
    {
        unwritten.Append(text);
        try
        {
            using var file = new FileStream(FilePath, FileMode.Append, FileAccess.Write, FileShare.ReadWrite | FileShare.Delete);
            file.Write(Encoding.UTF8.GetBytes(unwritten.ToString()));
            unwritten.Clear();
        }
        catch (IOException error)
        {
            DebugLog.Write($"transcript not written yet: {error.Message}");
        }
    }
}
