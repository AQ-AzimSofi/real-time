using System.Collections.Immutable;
using RealtimeHud.Audio;
using RealtimeHud.Intelligence;

namespace RealtimeHud.Session;

/// <summary>Example meeting lines shown in the overlay while Settings is open, so each setting can be judged in place.</summary>
public static class SampleContent
{
    public static IReadOnlyList<Segment> Segments { get; } =
    [
        new(Speaker.Them, DateTime.Now, "お疲れ様です。来週のリリースについてですが、稟議がまだ通っていないので、検収は木曜日にずらしたいと思います。", "Thanks for your work. About next week's release: the ringi approval hasn't gone through yet, so I'd like to move acceptance testing to Thursday."),
        new(Speaker.Me, DateTime.Now, "承知しました。PRのレビューは水曜日までに対応します。", "Understood. I'll finish the PR review by Wednesday."),
        new(Speaker.Them, DateTime.Now, "それと、SLAの件は先方とすり合わせが必要です。", "Also, we need to align with the client on the SLA."),
        new(Speaker.Me, DateTime.Now, "了解です。先方には私から連絡しておきます。", "Got it. I'll contact the client myself."),
        new(Speaker.Them, DateTime.Now, "ありがとうございます。資料は金曜日の午前中に共有します。", "Thank you. I'll share the materials Friday morning."),
    ];

    public static ImmutableDictionary<Speaker, string> Partials { get; } =
        ImmutableDictionary<Speaker, string>.Empty.Add(Speaker.Them, "では来週の定例で");

    public static ImmutableList<Term> Terms { get; } =
    [
        new("稟議", "Internal approval process for a proposal or spending", "りんぎ"),
        new("検収", "Client acceptance inspection of delivered work", "けんしゅう"),
        new("すり合わせ", "Aligning details between parties", "すりあわせ"),
    ];

    public static MeetingSummary Summary { get; } = new(
        ["Release next week blocked on internal approval (ringi)", "Acceptance testing moved to Thursday"],
        ["You: finish PR review by Wednesday", "Align SLA with the client"]);
}
