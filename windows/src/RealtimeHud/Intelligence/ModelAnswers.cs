using System.Text.Encodings.Web;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace RealtimeHud.Intelligence;

public sealed record Term([property: JsonPropertyName("term")] string Word, string Meaning, string? Reading = null);

public sealed record SegmentAnalysis(string? En = null, IReadOnlyList<Term>? Terms = null);

public sealed record MeetingSummary(IReadOnlyList<string> Points, IReadOnlyList<string> Todos)
{
    public static readonly MeetingSummary Empty = new([], []);

    [JsonIgnore]
    public bool IsEmpty => Points.Count == 0 && Todos.Count == 0;
}

public sealed record Explanation(IReadOnlyList<string> Points);

public static class ModelJson
{
    private static readonly JsonSerializerOptions Options = new(JsonSerializerDefaults.Web)
    {
        Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping,
        RespectNullableAnnotations = true,
        RespectRequiredConstructorParameters = true,
    };

    /// <summary>Reads the JSON object in model text, tolerating code fences or prose around it.</summary>
    public static T Decode<T>(string text)
    {
        var start = text.IndexOf('{');
        var end = text.LastIndexOf('}');
        if (start < 0 || end < start) throw new ModelException("Model returned no JSON");
        return JsonSerializer.Deserialize<T>(text[start..(end + 1)], Options)
            ?? throw new ModelException("Model returned no JSON");
    }

    public static string Encode<T>(T value) => JsonSerializer.Serialize(value, Options);
}

public sealed class ModelException(string message) : Exception(message);
