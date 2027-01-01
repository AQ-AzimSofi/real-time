using System.Net.Http.Json;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace RealtimeHud.Intelligence;

public interface ITextModel
{
    /// <summary>Returns the model's raw text, expected to contain a JSON object.</summary>
    Task<string> GenerateJsonAsync(string system, string prompt);
}

public sealed class GeminiTextModel(string apiKey, string model) : ITextModel
{
    private static readonly HttpClient Http = new() { Timeout = TimeSpan.FromSeconds(30) };

    public async Task<string> GenerateJsonAsync(string system, string prompt)
    {
        using var request = new HttpRequestMessage(
            HttpMethod.Post,
            $"https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent");
        request.Headers.Add("x-goog-api-key", apiKey);
        request.Content = JsonContent.Create(new
        {
            systemInstruction = new { parts = new[] { new { text = system } } },
            contents = new[] { new { role = "user", parts = new[] { new { text = prompt } } } },
            generationConfig = new { responseMimeType = "application/json", temperature = 0.2 },
        });

        using var response = await Http.SendAsync(request);
        var body = await response.Content.ReadAsStringAsync();
        if (!response.IsSuccessStatusCode)
        {
            throw new ModelException($"Gemini HTTP {(int)response.StatusCode}: {ErrorMessage(body)}");
        }
        var text = ReadText(body);
        return text.Length > 0 ? text : throw new ModelException("Model returned no text");
    }

    /// <summary>One line, because the overlay header shows it.</summary>
    internal static string ErrorMessage(string body)
    {
        try
        {
            return JsonNode.Parse(body)?["error"]?["message"]?.GetValue<string>().ReplaceLineEndings(" ") ?? "no details";
        }
        catch (Exception error) when (error is JsonException or InvalidOperationException)
        {
            return "no details";
        }
    }

    private static string ReadText(string body)
    {
        var parts = JsonNode.Parse(body)?["candidates"]?[0]?["content"]?["parts"]?.AsArray() ?? [];
        return string.Concat(parts.Select(part => part?["text"]?.GetValue<string>()));
    }
}
