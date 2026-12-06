import SwiftUI

private enum HUD {
    static let green = Color(red: 0.55, green: 1.0, blue: 0.65)
    static let me = Color(red: 0.55, green: 0.8, blue: 1.0)
    static let english = Color.white.opacity(0.88)
    static let term = Color(red: 1.0, green: 0.8, blue: 0.4)
    static let summary = Color(red: 0.7, green: 0.92, blue: 1.0)
    static let muted = Color.white.opacity(0.5)
}

final class OverlayState: ObservableObject {
    @Published var interactive = false
    @Published var transcriptContentHeight: CGFloat = 0
    @Published var summaryContentHeight: CGFloat = 0
    @Published var previewing = false
    @Published var corner: OverlayCorner = .topLeft
}

struct OverlayView: View {
    @ObservedObject var session: SessionController
    @ObservedObject var settings: AppSettings
    @ObservedObject var state: OverlayState

    private var size: CGFloat { settings.fontSize }

    /// The HUD hugs the corner it is pinned to; the rest of the transparent panel passes clicks through.
    private var panelAlignment: Alignment {
        switch state.corner {
        case .topLeft: return .topLeading
        case .topRight: return .topTrailing
        case .bottomLeft: return .bottomLeading
        case .bottomRight: return .bottomTrailing
        }
    }

    /// Sample text stands in only while Settings is open and nothing real has been transcribed yet.
    private var showsSample: Bool {
        state.previewing && session.segments.isEmpty && session.partials.isEmpty
    }
    private var segments: [Segment] { showsSample ? SampleContent.segments : session.segments }
    private var partials: [Speaker: String] { showsSample ? SampleContent.partials : session.partials }
    private var terms: [Term] { showsSample ? SampleContent.terms : session.terms }
    private var summary: MeetingSummary { showsSample ? SampleContent.summary : session.summary }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            transcript
            if settings.showTerms && !terms.isEmpty { termsSection }
            if session.explaining || session.explanation != nil { explanationSection }
            if session.summarizing && summary.points.isEmpty { pendingNote("要約中…") }
            if settings.showSummary && (!summary.points.isEmpty || !summary.todos.isEmpty) { summarySection }
            if !session.isRunning || state.interactive || state.previewing { shortcutHints }
        }
        .padding(12)
        .frame(width: 460, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(Color.black.opacity(settings.backgroundOpacity))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(state.interactive ? HUD.green.opacity(0.8) : Color.white.opacity(0.08), lineWidth: 1)
        )
        .opacity(settings.overlayOpacity)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: panelAlignment)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(session.isRunning ? Color.red : HUD.muted)
                .frame(width: 7, height: 7)
            Text(session.isRunning ? "LIVE" : "IDLE")
                .font(.system(size: size - 3, weight: .bold, design: .monospaced))
                .foregroundStyle(session.isRunning ? HUD.green : HUD.muted)
            if let startedAt = session.startedAt, session.isRunning {
                TimelineView(.periodic(from: startedAt, by: 1)) { context in
                    Text(elapsed(from: startedAt, to: context.date))
                        .font(.system(size: size - 3, design: .monospaced))
                        .foregroundStyle(HUD.muted)
                }
            }
            if session.isRecording { recordingBadge }
            if session.isRunning {
                ForEach([Speaker.me, .them], id: \.self) { speaker in
                    levelBar(speaker)
                }
            }
            if showsSample {
                Text("プレビュー")
                    .font(.system(size: size - 4, weight: .bold))
                    .foregroundStyle(HUD.term)
            }
            Text(session.status)
                .font(.system(size: size - 4))
                .foregroundStyle(HUD.muted)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
            if state.interactive {
                Text("⌃⌥Space で固定")
                    .font(.system(size: size - 4))
                    .foregroundStyle(HUD.green)
            }
        }
    }

    /// Elapsed time plus the bytes actually on disk; turns into a warning if the file stops growing.
    private var recordingBadge: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let blink = Int(context.date.timeIntervalSinceReferenceDate * 2) % 2 == 0
            HStack(spacing: 4) {
                Circle()
                    .fill(Color.red.opacity(blink ? 1 : 0.35))
                    .frame(width: 8, height: 8)
                Text(session.recordingStalled ? "REC 停止中?" : "REC")
                    .font(.system(size: size - 3, weight: .heavy, design: .monospaced))
                Text(elapsed(from: session.recordingStartedAt ?? context.date, to: context.date))
                    .font(.system(size: size - 3, design: .monospaced))
                Text(String(format: "%.1fMB", Double(session.recordingBytes) / 1_048_576))
                    .font(.system(size: size - 4, design: .monospaced))
            }
            .foregroundStyle(session.recordingStalled ? Color.orange : Color.red)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color.red.opacity(0.18)))
        }
    }

    /// Shows whether each source is actually delivering sound, so silence is not mistaken for a transcription failure.
    private func levelBar(_ speaker: Speaker) -> some View {
        let level = CGFloat(min(1, (session.levels[speaker] ?? 0) * 4))
        return HStack(spacing: 2) {
            Text(speaker.label)
                .font(.system(size: size - 6))
                .foregroundStyle(HUD.muted)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.12)).frame(width: 24, height: 4)
                Capsule().fill(speaker == .me ? HUD.me : HUD.green).frame(width: 24 * level, height: 4)
            }
        }
    }

    @ViewBuilder
    /// Grows with content up to the configured height, then scrolls and stays pinned to the newest line.
    /// Older lines can be scrolled back to in edit mode (⌃⌥Space).
    private var transcript: some View {
        ScrollView {
            segmentList(segments)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { state.transcriptContentHeight = $0 }
        }
        .scrollIndicators(state.interactive ? .automatic : .hidden)
        .defaultScrollAnchor(.bottom)
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        .frame(height: min(max(state.transcriptContentHeight, 1), settings.transcriptHeight))
    }

    private func segmentList(_ segments: [Segment]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(segments) { segment in
                segmentRow(segment).id(segment.id)
            }
            ForEach([Speaker.them, .me], id: \.self) { speaker in
                if let partial = partials[speaker], !partial.isEmpty {
                    row(speaker: speaker, japanese: partial, english: nil, isPartial: true)
                }
            }
            if segments.isEmpty && partials.isEmpty {
                Text(session.isRunning ? "聞き取り中…" : "⌃⌥S で開始")
                    .font(.system(size: size))
                    .foregroundStyle(HUD.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func segmentRow(_ segment: Segment) -> some View {
        row(speaker: segment.speaker, japanese: segment.japanese, english: segment.english, isPartial: false)
    }

    private func row(speaker: Speaker, japanese: String, english: String?, isPartial: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(speaker.label)
                .font(.system(size: size - 4, weight: .semibold))
                .foregroundStyle(speaker == .me ? HUD.me : HUD.green)
                .frame(width: 28, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(japanese)
                    .font(.system(size: size, weight: .medium))
                    .foregroundStyle(HUD.green.opacity(isPartial ? 0.75 : 1))
                    .fixedSize(horizontal: false, vertical: true)
                if let english, settings.showTranslation {
                    Text(english)
                        .font(.system(size: size - 2))
                        .foregroundStyle(HUD.english)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var termsSection: some View {
        VStack(alignment: .leading, spacing: 3) {
            sectionTitle("用語")
            ForEach(Array(terms.prefix(state.interactive ? 20 : 3))) { term in
                Text("\(Text(term.term).bold())\(term.reading.map { "（\($0)）" } ?? "")\(Text(" — \(term.meaning)").foregroundColor(HUD.english))")
                    .font(.system(size: size - 2))
                    .foregroundStyle(HUD.term)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
    }

    /// Shown only when idle, in edit mode or while Settings is open, so it never takes space during a meeting.
    private var shortcutHints: some View {
        Text("⌃⌥S 開始/停止　⌃⌥R 録音　⌃⌥E 直前の説明　⌃⌥Y 要約　⌃⌥C コピー　⌃⌥K クリア\n⌃⌥H 隠す　⌃⌥, 設定　⌃⌥Space 操作　終了: メニューバー > Quit")
            .font(.system(size: size - 5))
            .foregroundStyle(HUD.muted)
            .padding(.top, 2)
    }

    private var explanationSection: some View {
        VStack(alignment: .leading, spacing: 3) {
            sectionTitle(session.explaining ? "直前の説明（作成中…）" : explanationTitle)
            ForEach(session.explanation?.points ?? [], id: \.self) { point in
                Text("• \(point)")
                    .font(.system(size: size - 1, weight: .medium))
                    .foregroundStyle(Color.white)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.08)))
    }

    /// The on-device model gets about half of these wrong in testing, so its answers are marked as rough.
    private var explanationTitle: String {
        settings.engine == .apple ? "直前の説明（端末内AI・参考程度）" : "直前の説明"
    }

    private func pendingNote(_ text: String) -> some View {
        Text(text)
            .font(.system(size: size - 3))
            .foregroundStyle(HUD.muted)
    }

    private var summarySection: some View {
        VStack(alignment: .leading, spacing: 3) {
            sectionTitle(session.summarizing ? "要約（更新中…）" : "要約")
            ScrollView {
                summaryList
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { state.summaryContentHeight = $0 }
            }
            .scrollIndicators(state.interactive ? .automatic : .hidden)
            .frame(height: min(max(state.summaryContentHeight, 1), settings.summaryHeight))
        }
    }

    private var summaryList: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(summary.points, id: \.self) { point in
                Text("• \(point)")
                    .font(.system(size: size - 2))
                    .foregroundStyle(HUD.summary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(summary.todos, id: \.self) { todo in
                Text("→ \(todo)")
                    .font(.system(size: size - 2, weight: .semibold))
                    .foregroundStyle(HUD.term)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: size - 5, weight: .bold))
            .foregroundStyle(HUD.muted)
            .padding(.top, 2)
    }

    private func elapsed(from start: Date, to now: Date) -> String {
        let seconds = Int(now.timeIntervalSince(start))
        return String(format: "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }
}
