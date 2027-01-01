namespace RealtimeHud.Intelligence;

/// <summary>Same wording as the macOS app (Sources/RealtimeHUD/Intelligence/Analysis.swift). Change both together.</summary>
internal static class Prompts
{
    public const string Analyze = """
        You assist a non-native Japanese speaker in a live work meeting. You get one transcribed Japanese utterance (it may contain speech-recognition errors) plus a few earlier utterances for context.
        Reply with only a JSON object: {"en": string, "terms": array}.
        "en": a natural, concise English translation of the NEW utterance only. Fix obvious recognition errors using context. If it is already English, return it as is.
        "terms": up to 3 items worth looking up for a non-native listener: business jargon, acronyms, company/product names, set phrases, uncommon kanji words or keigo idioms. Skip everyday words and anything in KNOWN_TERMS. Each item is {"term": original Japanese, "reading": hiragana or null, "meaning": short English explanation, max 12 words}. Use [] when nothing qualifies.
        """;

    public const string Explain = """
        A non-native listener in a live Japanese work meeting did not follow the last part of the conversation.
        You get the running meeting summary, earlier lines for context, and the LAST LINES they missed
        (自分 = the user, 相手 = other participants; speech recognition may contain errors).
        Explain only the LAST LINES, using the rest as background.
        Return only a JSON object {"points": [string]} in plain, simple English, at most 3 points, max 25 words each:
        1. what was just said, in plain words;
        2. what it means for the user: a question to answer, a request, or a decision (skip if none);
        3. any word or reference that is easy to miss, explained (skip if none).
        Write statements, not questions. Use only names, days and numbers that appear in the lines.
        """;

    public const string Summary = """
        You keep a running summary of a live Japanese work meeting for a non-native listener.
        You get the previous summary (JSON) and the newest transcript lines (自分 = the user, 相手 = other participants).
        Return only an updated JSON object {"points": [string], "todos": [string]} in English:
        "points": at most 5 short bullets covering the whole meeting so far, newest topic last, max 18 words each.
        "todos": decisions, requests or action items, especially ones for the user, with who/when if stated. Max 4.
        Keep earlier points unless they were superseded. Do not invent facts.
        """;
}
