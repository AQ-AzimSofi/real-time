using System.Net.WebSockets;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Threading.Channels;
using RealtimeHud.Audio;

namespace RealtimeHud.Transcription;

public enum TranscriptEventKind
{
    Partial,
    Final,
    Status,
    Error,
}

public sealed record TranscriptEvent(TranscriptEventKind Kind, string Text);

public interface ITranscriber
{
    event Action<TranscriptEvent>? EventReceived;

    void Start();

    /// <summary>Takes 16 kHz mono samples. Safe to call from any thread.</summary>
    void Append(float[] samples);

    /// <summary>Ends the audio and waits briefly for the last transcript to arrive.</summary>
    Task StopAsync();
}

public sealed record GeminiLiveConfig(string ApiKey, string Model, IReadOnlyList<string> Vocabulary);

/// <summary>
/// Streams PCM to the Gemini Live API over a WebSocket. A session lasts at most 10 minutes, so the connection is
/// rotated every 9: the new socket takes over the audio while the old one drains its last result.
/// </summary>
public sealed class GeminiLiveTranscriber(GeminiLiveConfig config) : ITranscriber
{
    private const string Endpoint = "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent";
    private const int ChunkBytes = 1_600;
    private const int MaxBacklogChunks = 32_000 * 30 / ChunkBytes;
    private static readonly TimeSpan RotationInterval = TimeSpan.FromMinutes(9);
    private static readonly TimeSpan DrainTime = TimeSpan.FromSeconds(3);
    private static readonly TimeSpan ReconnectDelay = TimeSpan.FromSeconds(1);

    private sealed class Connection
    {
        public ClientWebSocket Socket { get; } = new();
        public Channel<string> Outbound { get; } = Channel.CreateUnbounded<string>();
        public CancellationTokenSource Cancellation { get; } = new();
        public bool IsReady { get; set; }
        public bool IsFinishing { get; set; }
    }

    private readonly Lock gate = new();
    private readonly Queue<byte[]> backlog = new();
    private readonly List<byte> pending = [];
    private Connection? current;
    private bool isRunning;

    public event Action<TranscriptEvent>? EventReceived;

    public void Start()
    {
        lock (gate)
        {
            isRunning = true;
            OpenConnection();
        }
    }

    public void Append(float[] samples)
    {
        var pcm = Pcm16.FromSamples(samples);
        lock (gate)
        {
            if (!isRunning) return;
            pending.AddRange(pcm);
            while (pending.Count >= ChunkBytes)
            {
                var chunk = pending.GetRange(0, ChunkBytes).ToArray();
                pending.RemoveRange(0, ChunkBytes);
                SendOrQueue(chunk);
            }
        }
    }

    public Task StopAsync()
    {
        lock (gate)
        {
            if (!isRunning) return Task.CompletedTask;
            isRunning = false;
            var connection = current;
            current = null;
            return connection is null ? Task.CompletedTask : FinishAsync(connection);
        }
    }

    /// <summary>Auth and config errors fail the same way on every retry, so they stop the stream instead.</summary>
    internal static bool IsFatal(string reason)
    {
        string[] fatalPhrases = ["api key", "permission", "not found", "invalid argument", "unsupported", "status code '401'", "status code '403'"];
        return fatalPhrases.Any(phrase => reason.Contains(phrase, StringComparison.OrdinalIgnoreCase));
    }

    // Members below that touch `current`, `backlog` or a connection's flags are called with `gate` held.

    private void OpenConnection()
    {
        var connection = new Connection();
        current = connection;
        connection.Outbound.Writer.TryWrite(SetupMessage());
        _ = RunAsync(connection);
        _ = RotateLaterAsync(connection);
    }

    private async Task RunAsync(Connection connection)
    {
        var token = connection.Cancellation.Token;
        try
        {
            await connection.Socket.ConnectAsync(new Uri($"{Endpoint}?key={Uri.EscapeDataString(config.ApiKey)}"), token);
            var sending = SendLoopAsync(connection);
            var receiving = ReceiveLoopAsync(connection);
            await await Task.WhenAny(sending, receiving);
            HandleDisconnect(connection, connection.Socket.CloseStatusDescription ?? "connection closed");
        }
        catch (Exception error) when (error is WebSocketException or OperationCanceledException or IOException or HttpRequestException)
        {
            HandleDisconnect(connection, connection.Socket.CloseStatusDescription ?? error.Message);
        }
        finally
        {
            await connection.Cancellation.CancelAsync();
            connection.Socket.Dispose();
        }
    }

    private async Task RotateLaterAsync(Connection connection)
    {
        await Task.Delay(RotationInterval, connection.Cancellation.Token).ContinueWith(_ => { }, TaskScheduler.Default);
        if (connection.Cancellation.IsCancellationRequested) return;
        Rotate(connection);
    }

    private void Rotate(Connection old)
    {
        lock (gate)
        {
            if (!isRunning || current != old) return;
            OpenConnection();
            _ = FinishAsync(old);
        }
    }

    private static async Task FinishAsync(Connection connection)
    {
        connection.IsFinishing = true;
        connection.Outbound.Writer.TryWrite("""{"realtimeInput":{"audioStreamEnd":true}}""");
        await Task.Delay(DrainTime);
        await connection.Cancellation.CancelAsync();
    }

    private void HandleDisconnect(Connection connection, string reason)
    {
        lock (gate)
        {
            connection.IsReady = false;
            if (!isRunning || connection != current || connection.IsFinishing) return;
            if (IsFatal(reason))
            {
                isRunning = false;
                Emit(TranscriptEventKind.Error, $"Gemini: {reason}");
                return;
            }
            Emit(TranscriptEventKind.Status, $"Reconnecting: {reason}");
            _ = ReconnectLaterAsync(connection);
        }
    }

    private async Task ReconnectLaterAsync(Connection failed)
    {
        await Task.Delay(ReconnectDelay);
        lock (gate)
        {
            if (!isRunning || current != failed) return;
            OpenConnection();
        }
    }

    private void SendOrQueue(byte[] chunk)
    {
        if (current is { IsReady: true } connection)
        {
            connection.Outbound.Writer.TryWrite(AudioMessage(chunk));
            return;
        }
        backlog.Enqueue(chunk);
        if (backlog.Count > MaxBacklogChunks) backlog.Dequeue();
    }

    private static async Task SendLoopAsync(Connection connection)
    {
        var token = connection.Cancellation.Token;
        await foreach (var message in connection.Outbound.Reader.ReadAllAsync(token))
        {
            await connection.Socket.SendAsync(Encoding.UTF8.GetBytes(message), WebSocketMessageType.Text, endOfMessage: true, token);
        }
    }

    private async Task ReceiveLoopAsync(Connection connection)
    {
        var buffer = new byte[16 * 1024];
        using var message = new MemoryStream();
        while (true)
        {
            var received = await connection.Socket.ReceiveAsync(buffer, connection.Cancellation.Token);
            if (received.MessageType == WebSocketMessageType.Close) return;
            message.Write(buffer, 0, received.Count);
            if (!received.EndOfMessage) continue;
            HandleMessage(Encoding.UTF8.GetString(message.ToArray()), connection);
            message.SetLength(0);
        }
    }

    private void HandleMessage(string text, Connection connection)
    {
        var json = ParseObject(text);
        if (json is null) return;
        if (json.ContainsKey("setupComplete"))
        {
            MarkReady(connection);
            return;
        }
        if (json.ContainsKey("goAway"))
        {
            Rotate(connection);
            return;
        }
        var content = json["serverContent"];
        var partial = content?["interimInputTranscription"]?["text"]?.GetValue<string>();
        if (partial is not null) Emit(TranscriptEventKind.Partial, partial);
        var final = content?["inputTranscription"]?["text"]?.GetValue<string>();
        if (!string.IsNullOrWhiteSpace(final)) Emit(TranscriptEventKind.Final, final);
    }

    private void MarkReady(Connection connection)
    {
        lock (gate)
        {
            connection.IsReady = true;
            if (connection != current) return;
            while (backlog.TryDequeue(out var chunk)) connection.Outbound.Writer.TryWrite(AudioMessage(chunk));
        }
        Emit(TranscriptEventKind.Status, "Gemini connected");
    }

    private static JsonObject? ParseObject(string text)
    {
        try
        {
            return JsonNode.Parse(text) as JsonObject;
        }
        catch (JsonException)
        {
            return null;
        }
    }

    private string SetupMessage()
    {
        var transcription = new JsonObject
        {
            ["languageCodes"] = new JsonArray("ja-JP"),
            ["mode"] = "VERBATIM",
        };
        if (config.Vocabulary.Count > 0)
        {
            transcription["customVocabulary"] = new JsonArray([.. config.Vocabulary.Take(100).Select(word => JsonValue.Create(word))]);
        }
        return new JsonObject
        {
            ["setup"] = new JsonObject
            {
                ["model"] = $"models/{config.Model}",
                ["generationConfig"] = new JsonObject { ["responseModalities"] = new JsonArray("TEXT") },
                ["inputAudioTranscription"] = transcription,
                ["realtimeInputConfig"] = new JsonObject
                {
                    ["automaticActivityDetection"] = new JsonObject
                    {
                        ["startOfSpeechSensitivity"] = "START_SENSITIVITY_HIGH",
                        ["prefixPaddingMs"] = 20,
                    },
                },
            },
        }.ToJsonString();
    }

    private static string AudioMessage(byte[] chunk) => new JsonObject
    {
        ["realtimeInput"] = new JsonObject
        {
            ["audio"] = new JsonObject
            {
                ["data"] = Convert.ToBase64String(chunk),
                ["mimeType"] = "audio/pcm;rate=16000",
            },
        },
    }.ToJsonString();

    private void Emit(TranscriptEventKind kind, string text) => EventReceived?.Invoke(new TranscriptEvent(kind, text));
}
