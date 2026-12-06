import Foundation

/// Example meeting lines shown in the overlay while Settings is open, so each setting can be judged in place.
enum SampleContent {
    static let segments = [
        Segment(speaker: .them, time: Date(), japanese: "お疲れ様です。来週のリリースについてですが、稟議がまだ通っていないので、検収は木曜日にずらしたいと思います。", english: "Thanks for your work. About next week's release: the ringi approval hasn't gone through yet, so I'd like to move acceptance testing to Thursday."),
        Segment(speaker: .me, time: Date(), japanese: "承知しました。PRのレビューは水曜日までに対応します。", english: "Understood. I'll finish the PR review by Wednesday."),
        Segment(speaker: .them, time: Date(), japanese: "それと、SLAの件は先方とすり合わせが必要です。", english: "Also, we need to align with the client on the SLA."),
        Segment(speaker: .me, time: Date(), japanese: "了解です。先方には私から連絡しておきます。", english: "Got it. I'll contact the client myself."),
        Segment(speaker: .them, time: Date(), japanese: "ありがとうございます。資料は金曜日の午前中に共有します。", english: "Thank you. I'll share the materials Friday morning."),
    ]
    static let partials: [Speaker: String] = [.them: "では来週の定例で"]
    static let terms = [
        Term(term: "稟議", reading: "りんぎ", meaning: "Internal approval process for a proposal or spending"),
        Term(term: "検収", reading: "けんしゅう", meaning: "Client acceptance inspection of delivered work"),
        Term(term: "すり合わせ", reading: "すりあわせ", meaning: "Aligning details between parties"),
    ]
    static let summary = MeetingSummary(
        points: ["Release next week blocked on internal approval (ringi)", "Acceptance testing moved to Thursday"],
        todos: ["You: finish PR review by Wednesday", "Align SLA with the client"]
    )
}
