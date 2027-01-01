namespace RealtimeHud.Session;

public static class FragmentJoining
{
    private const int MaxLength = 120;

    public static bool ShouldFlush(string joined)
    {
        var endsSentence = joined.Length > 0 && "。？！?!".Contains(joined[^1]);
        return endsSentence || joined.Length > MaxLength;
    }
}

/// <summary>
/// Without headphones the mic hears the speakers, so 自分 repeats 相手.
/// A line whose character pairs mostly appear in the other side's recent speech is that echo.
/// </summary>
public static class EchoDetection
{
    private const double Threshold = 0.6;

    public static bool IsEcho(string text, string others)
    {
        var mine = Bigrams(text);
        if (mine.Count == 0) return false;
        var shared = mine.Intersect(Bigrams(others)).Count();
        return (double)shared / mine.Count >= Threshold;
    }

    public static IReadOnlySet<string> Bigrams(string text)
    {
        var letters = string.Concat(text.Where(character => !char.IsWhiteSpace(character) && !char.IsPunctuation(character)));
        return Enumerable.Range(0, Math.Max(0, letters.Length - 1))
            .Select(start => letters.Substring(start, 2))
            .ToHashSet();
    }
}
