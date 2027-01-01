using System.Text.Json;
using RealtimeHud.App;
using RealtimeHud.Audio;
using RealtimeHud.Intelligence;
using RealtimeHud.Session;
using RealtimeHud.Transcription;

namespace RealtimeHud.Tests;

public class TranscriptTextTests
{
    [Theory]
    [InlineData("明日の会議は十時からです", "明日の会議は十時からです", true)]
    [InlineData("明日の会議は十時から", "それでは明日の会議は十時からです", true)]
    [InlineData("明日、会議。", "明日 会議", true)]
    [InlineData("了解です、確認します", "明日の会議は十時からです", false)]
    [InlineData("明日の会議は十時からです", "", false)]
    [InlineData("あ", "あ", false)]
    [InlineData("あいかきくけ", "あいうえお", false)]
    public void IsEcho_ComparesCharacterPairs(string mine, string others, bool expected) =>
        Assert.Equal(expected, EchoDetection.IsEcho(mine, others));

    [Theory]
    [InlineData("確認します。", true)]
    [InlineData("確認しますか？", true)]
    [InlineData("確認しますが", false)]
    [InlineData("", false)]
    public void ShouldFlush_AtSentenceEnd(string text, bool expected) => Assert.Equal(expected, FragmentJoining.ShouldFlush(text));

    [Fact]
    public void ShouldFlush_OnlyPastTheLengthCap()
    {
        Assert.False(FragmentJoining.ShouldFlush(new string('あ', 120)));
        Assert.True(FragmentJoining.ShouldFlush(new string('あ', 121)));
    }
}

public class ModelJsonTests
{
    [Theory]
    [InlineData("""{"points":["a"],"todos":["b"]}""")]
    [InlineData("```json\n{\"points\":[\"a\"],\"todos\":[\"b\"]}\n```")]
    [InlineData("Here it is:\n{\"points\":[\"a\"],\"todos\":[\"b\"]}\nHope that helps.")]
    public void Decode_FindsTheObject(string text)
    {
        var summary = ModelJson.Decode<MeetingSummary>(text);

        Assert.Equal(["a"], summary.Points);
        Assert.Equal(["b"], summary.Todos);
    }

    [Fact]
    public void Decode_TermWithoutReading_IsAccepted()
    {
        var analysis = ModelJson.Decode<SegmentAnalysis>("""{"en":"hi","terms":[{"term":"SLA","reading":null,"meaning":"service level"}]}""");

        Assert.Equal(new Term("SLA", "service level"), Assert.Single(analysis.Terms!));
    }

    [Fact]
    public void Decode_NoJson_Throws() => Assert.Throws<ModelException>(() => ModelJson.Decode<MeetingSummary>("no json"));

    [Theory]
    [InlineData("{points: [oops}")]
    [InlineData("""{"other":1}""")]
    [InlineData("""{"points":null,"todos":[]}""")]
    public void Decode_WrongShape_Throws(string text) => Assert.Throws<JsonException>(() => ModelJson.Decode<MeetingSummary>(text));

    [Fact]
    public void Encode_KeepsJapaneseReadable() =>
        Assert.Equal("""{"points":["検収"],"todos":[]}""", ModelJson.Encode(new MeetingSummary(["検収"], [])));
}

public class GeminiErrorTests
{
    [Theory]
    [InlineData("{\n  \"error\": {\n    \"code\": 503,\n    \"message\": \"High demand.\\nTry later.\"\n  }\n}", "High demand. Try later.")]
    [InlineData("<html>Bad gateway</html>", "no details")]
    [InlineData("[]", "no details")]
    public void ErrorMessage_IsOneReadableLine(string body, string expected) =>
        Assert.Equal(expected, GeminiTextModel.ErrorMessage(body));

    [Theory]
    [InlineData("API key not valid. Please pass a valid API key.", true)]
    [InlineData("models/x is not found for API version v1beta", true)]
    [InlineData("connection closed", false)]
    public void IsFatal_OnlyForErrorsThatRetryingCannotFix(string reason, bool expected) =>
        Assert.Equal(expected, GeminiLiveTranscriber.IsFatal(reason));
}

public sealed class ApiKeyTests : IDisposable
{
    private readonly TemporaryDirectory directory = new();

    public void Dispose() => directory.Dispose();

    [Theory]
    [InlineData("K=abc\n", "abc")]
    [InlineData("K=\"abc\"", "abc")]
    [InlineData("K='abc'", "abc")]
    [InlineData("export K=abc", "abc")]
    [InlineData("  K= abc  \n", "abc")]
    [InlineData("A=1\nK=a=b\n", "a=b")]
    [InlineData("K=\"\"\n", null)]
    [InlineData("K_2=x\n", null)]
    public void EnvFile_ReadsTheNamedValue(string contents, string? expected)
    {
        var path = Path.Combine(directory.Path, ".env");
        File.WriteAllText(path, contents);

        Assert.Equal(expected, EnvFile.Value("K", path));
    }

    [Fact]
    public void EnvFile_Missing_ReturnsNull() => Assert.Null(EnvFile.Value("K", Path.Combine(directory.Path, "none")));

    [Fact]
    public void VariableNames_PlainThenPaidThenNumbered() => Assert.Equal(
        ["GEMINI_API_KEY", "GEMINI_API_KEY_PAID", "GEMINI_API_KEY_1", "GEMINI_API_KEY_2"],
        ApiKeyResolver.VariableNames(["GEMINI_API_KEY_2", "PATH", "GEMINI_API_KEY_PAID", "GEMINI_API_KEY_1", "GEMINI_API_KEY", "GEMINI_API_KEY_1"]));
}

public sealed class FileTests : IDisposable
{
    private readonly TemporaryDirectory directory = new();

    public void Dispose() => directory.Dispose();

    [Fact]
    public void TranscriptLog_WritesSameFormatAsTheMacApp()
    {
        var time = new DateTime(2026, 11, 14, 9, 5, 7);
        var log = new TranscriptLog(time, "Test", directory.Path);
        log.Append(new Segment(Speaker.Them, time, "確認します", "I will check"));
        log.Append(new Segment(Speaker.Me, time, "お願いします"));
        log.Finish(new MeetingSummary(["決定A"], ["資料送付"]));

        Assert.Equal("2026-11-14_090507.md", Path.GetFileName(log.FilePath));
        Assert.Equal(
            "# Meeting 2026-11-14 09:05\n\nEngine: Test\n\n## Transcript\n\n" +
            "- [09:05:07] 相手: 確認します\n  > I will check\n- [09:05:07] 自分: お願いします\n" +
            "\n## Summary\n\n- 決定A\n\n## TODO\n\n- [ ] 資料送付\n",
            log.Contents);
    }

    [Fact]
    public void TranscriptLog_LockedFile_KeepsTheLineForTheNextWrite()
    {
        var log = new TranscriptLog(DateTime.Now, "Test", directory.Path);
        using (File.Open(log.FilePath, FileMode.Open, FileAccess.Read, FileShare.None)) log.Note("一行目");
        log.Note("二行目");

        Assert.Matches("一行目\n.*二行目\n$", File.ReadAllText(log.FilePath));
    }

    [Fact]
    public void TranscriptLog_EmptySummary_WritesNothing()
    {
        var log = new TranscriptLog(DateTime.Now, "Test", directory.Path);
        var before = log.Contents;
        log.Finish(MeetingSummary.Empty);

        Assert.Equal(before, log.Contents);
    }

    [Fact]
    public void AppSettings_SurviveARestart()
    {
        var path = Path.Combine(directory.Path, "settings.json");
        var settings = AppSettings.Load(path);
        settings.Engine = Engine.RecordOnly;
        settings.Vocabulary = "検収, SLA、稟議\nFIB";

        var reloaded = AppSettings.Load(path);

        Assert.Equal(Engine.RecordOnly, reloaded.Engine);
        Assert.Equal(["検収", "SLA", "稟議", "FIB"], reloaded.VocabularyTerms);
    }

    [Fact]
    public void AppSettings_DamagedFile_FallsBackToDefaults()
    {
        var path = Path.Combine(directory.Path, "settings.json");
        File.WriteAllText(path, "{ broken");

        Assert.Equal(Engine.Gemini, AppSettings.Load(path).Engine);
    }
}
