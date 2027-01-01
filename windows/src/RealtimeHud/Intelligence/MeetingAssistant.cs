namespace RealtimeHud.Intelligence;

public sealed record ExplanationRequest(
    MeetingSummary Summary,
    IReadOnlyList<string> EarlierLines,
    IReadOnlyList<string> LastLines);

/// <summary>Translation, term lookups, the running summary and "explain the last minute".</summary>
public sealed class MeetingAssistant(ITextModel model)
{
    private const int MaxInputCharacters = 12_000;

    public async Task<SegmentAnalysis> AnalyzeAsync(string segment, IReadOnlyList<string> context, IReadOnlyList<string> knownTerms)
    {
        var prompt = $"""
            CONTEXT (earlier):
            {string.Join("\n", context.TakeLast(4))}

            KNOWN_TERMS: {string.Join(", ", knownTerms.TakeLast(60))}

            NEW:
            {segment}
            """;
        return ModelJson.Decode<SegmentAnalysis>(await model.GenerateJsonAsync(Prompts.Analyze, prompt));
    }

    public async Task<MeetingSummary> UpdateSummaryAsync(MeetingSummary previous, IReadOnlyList<string> newLines)
    {
        var lines = KeepEnd(string.Join("\n", newLines), MaxInputCharacters);
        var prompt = $"PREVIOUS SUMMARY:\n{ModelJson.Encode(previous)}\n\nNEW LINES:\n{lines}";
        return ModelJson.Decode<MeetingSummary>(await model.GenerateJsonAsync(Prompts.Summary, prompt));
    }

    public async Task<Explanation> ExplainAsync(ExplanationRequest request)
    {
        var last = KeepEnd(string.Join("\n", request.LastLines), MaxInputCharacters / 3);
        var earlier = KeepEnd(string.Join("\n", request.EarlierLines), MaxInputCharacters - last.Length);
        var prompt = $"MEETING SUMMARY:\n{ModelJson.Encode(request.Summary)}\n\nEARLIER LINES:\n{earlier}\n\nLAST LINES:\n{last}";
        return ModelJson.Decode<Explanation>(await model.GenerateJsonAsync(Prompts.Explain, prompt));
    }

    private static string KeepEnd(string text, int maxLength) => text.Length <= maxLength ? text : text[^maxLength..];
}
