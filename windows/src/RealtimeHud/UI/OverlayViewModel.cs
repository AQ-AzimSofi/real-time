using System.Collections;
using System.Collections.Immutable;
using System.ComponentModel;
using RealtimeHud.App;
using RealtimeHud.Audio;
using RealtimeHud.Intelligence;
using RealtimeHud.Session;

namespace RealtimeHud.UI;

/// <summary>What the overlay shows, derived from the session, the settings and the window state.</summary>
public sealed class OverlayViewModel : Observable
{
    private const double LevelBarWidth = 24;
    private const string Hints =
        "Ctrl+Alt+  S 開始/停止   R 録音   E 直前の説明   Y 要約   C コピー   K クリア\nH 隠す   , 設定   Space 操作   終了: トレイアイコン > Quit";

    private bool isInteractive;
    private bool isPreviewing;

    public OverlayViewModel(SessionController session, AppSettings settings)
    {
        Session = session;
        Settings = settings;
        session.PropertyChanged += OnSessionChanged;
        session.Segments.CollectionChanged += (_, _) => NotifySegments();
        settings.PropertyChanged += (_, _) => Notify("");
    }

    public SessionController Session { get; }
    public AppSettings Settings { get; }

    public bool IsInteractive
    {
        get => isInteractive;
        set
        {
            Set(ref isInteractive, value);
            Notify("");
        }
    }

    public bool IsPreviewing
    {
        get => isPreviewing;
        set
        {
            Set(ref isPreviewing, value);
            Notify("");
        }
    }

    /// <summary>Sample text stands in only while Settings is open and nothing real is on screen.</summary>
    public bool ShowsSample => IsPreviewing && !Session.IsRunning && Session.Segments.Count == 0;

    public IEnumerable Segments => ShowsSample ? SampleContent.Segments : Session.Segments;
    public string ThemPartial => Partials.GetValueOrDefault(Speaker.Them, "");
    public string MePartial => Partials.GetValueOrDefault(Speaker.Me, "");
    public IReadOnlyList<Term> Terms => VisibleTerms.Take(IsInteractive ? 20 : 3).ToList();
    public MeetingSummary Summary => ShowsSample ? SampleContent.Summary : Session.Summary;

    public string StateLabel => Session.IsRunning ? (Session.IsRecordOnly ? "REC ONLY" : "LIVE") : "IDLE";
    public string Elapsed => Session.IsRunning && !Session.IsRecordOnly ? FormatElapsed(Session.StartedAt) : "";
    public string RecordingLabel => Session.IsRecordingStalled ? "● REC 停止中?" : "● REC";
    public string RecordingDetail => $"{FormatElapsed(Session.RecordingStartedAt)} {Session.RecordingBytes / 1_048_576.0:F1}MB";
    public double MicBar => LevelBarWidth * Math.Min(1, Session.MicLevel * 4);
    public double SystemBar => LevelBarWidth * Math.Min(1, Session.SystemLevel * 4);

    public bool ShowsPlaceholder => !ShowsSample && Session.Segments.Count == 0 && Partials.IsEmpty;
    public string Placeholder => PlaceholderText();
    public bool ShowsTerms => Settings.ShowTerms && VisibleTerms.Count > 0;
    public bool ShowsSummary => Settings.ShowSummary && !Summary.IsEmpty;
    public string SummaryTitle => Session.IsSummarizing ? "要約（更新中…）" : "要約";
    public bool ShowsExplanation => Session.IsExplaining || Session.Explanation is not null;
    public string ExplanationTitle => Session.IsExplaining ? "直前の説明（作成中…）" : "直前の説明";
    public bool ShowsHints => !Session.IsRunning || IsInteractive || IsPreviewing;
    public string HintText => Hints;

    public double SmallFont => Settings.FontSize - 3;
    public double TinyFont => Settings.FontSize - 4;
    public double DetailFont => Settings.FontSize - 2;

    private ImmutableDictionary<Speaker, string> Partials => ShowsSample ? SampleContent.Partials : Session.Partials;
    private ImmutableList<Term> VisibleTerms => ShowsSample ? SampleContent.Terms : Session.Terms;

    public void RefreshClock()
    {
        Notify(nameof(Elapsed));
        Notify(nameof(RecordingDetail));
    }

    internal static string FormatElapsed(DateTime since)
    {
        var elapsed = DateTime.Now - since;
        return $"{(int)elapsed.TotalHours:00}:{elapsed.Minutes:00}:{elapsed.Seconds:00}";
    }

    private string PlaceholderText()
    {
        if (!Session.IsRunning) return "Ctrl+Alt+S で開始";
        return Session.IsRecordOnly ? "録音のみ（文字起こしなし・外部送信なし）" : "聞き取り中…";
    }

    /// <summary>Levels arrive ten times a second, so they refresh only their own bar instead of every binding.</summary>
    private void OnSessionChanged(object? sender, PropertyChangedEventArgs change)
    {
        switch (change.PropertyName)
        {
            case nameof(SessionController.MicLevel):
                Notify(nameof(MicBar));
                break;
            case nameof(SessionController.SystemLevel):
                Notify(nameof(SystemBar));
                break;
            case nameof(SessionController.Partials):
                NotifySegments();
                break;
            default:
                Notify("");
                break;
        }
    }

    private void NotifySegments()
    {
        Notify(nameof(ThemPartial));
        Notify(nameof(MePartial));
        Notify(nameof(ShowsPlaceholder));
    }
}
