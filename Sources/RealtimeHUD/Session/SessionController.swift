import AppKit
import AVFoundation
import Foundation

struct Segment: Identifiable, Equatable {
    let id = UUID()
    let speaker: Speaker
    let time: Date
    let japanese: String
    var english: String?
}

enum FragmentJoining {
    static let maxLength = 120

    static func shouldFlush(_ joined: String) -> Bool {
        let endsSentence = joined.last.map { "。？！?!".contains($0) } ?? false
        return endsSentence || joined.count > maxLength
    }
}

enum EchoDetection {
    static let threshold = 0.6

    static func isEcho(_ text: String, of others: String) -> Bool {
        let mine = bigrams(text)
        guard !mine.isEmpty, !others.isEmpty else { return false }
        let shared = mine.intersection(bigrams(others)).count
        return Double(shared) / Double(mine.count) >= threshold
    }

    static func bigrams(_ text: String) -> Set<String> {
        let characters = Array(text.filter { !$0.isWhitespace && !$0.isPunctuation })
        guard characters.count > 1 else { return [] }
        return Set((0..<characters.count - 1).map { String(characters[$0...$0 + 1]) })
    }
}

@MainActor
final class SessionController: ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var segments: [Segment] = []
    @Published private(set) var partials: [Speaker: String] = [:]
    @Published private(set) var terms: [Term] = []
    @Published private(set) var summary = MeetingSummary.empty
    @Published private(set) var status = "Idle" {
        didSet { DebugLog.write("status: \(status)") }
    }
    @Published private(set) var levels: [Speaker: Float] = [:]
    @Published private(set) var startedAt: Date?

    private let settings: AppSettings
    private var transcribers: [Speaker: Transcriber] = [:]
    private var mic: MicCapture?
    private var system: SystemAudioCapture?
    private var analyzer: SegmentAnalyzer?
    private var summarizer: Summarizer?
    private var summaryTask: Task<Void, Never>?
    private var summarizedCount = 0
    private var log: TranscriptLog?
    private var pendingText: [Speaker: String] = [:]
    private var flushTasks: [Speaker: Task<Void, Never>] = [:]
    private let recordingTap = RecordingTap()
    private var recordingWatch: Task<Void, Never>?
    @Published private(set) var recordingStartedAt: Date?
    @Published private(set) var recordingBytes: Int64 = 0
    @Published private(set) var recordingStalled = false
    @Published private(set) var explanation: Explanation?
    @Published private(set) var explaining = false
    @Published private(set) var summarizing = false
    private var clearCount = 0

    init(settings: AppSettings) {
        self.settings = settings
    }

    func toggle() {
        Task { isRunning ? await stop() : await start() }
    }

    func start() async {
        guard !isRunning else { return }
        reset()
        isRunning = true
        startedAt = Date()
        status = "Starting (\(settings.engine.label), mic: \(settings.captureMic), system: \(settings.captureSystem))"
        log = TranscriptLog(startedAt: startedAt!, engine: settings.engine.label)
        configureIntelligence()

        let problems = await startSources()
        guard !transcribers.isEmpty else {
            status = "Error: \(problems.isEmpty ? SessionError.noSource.localizedDescription : problems.joined(separator: " / "))"
            await stop(keepStatus: true)
            return
        }
        if settings.saveAudio { startRecording() }
        let notes = problems + (summarizer == nil ? ["summary off: Apple Intelligence disabled"] : [])
        status = notes.isEmpty ? "Listening" : "Listening. \(notes.joined(separator: " / "))"
        startSummaryLoop()
    }

    /// Each source starts independently: a denied permission on one must not take down the other.
    private func startSources() async -> [String] {
        var problems: [String] = []
        if settings.captureMic {
            do { try await startMic() } catch { problems.append(error.localizedDescription) }
        }
        if settings.captureSystem {
            do {
                try await startSystemAudio()
            } catch {
                problems.append(error.localizedDescription)
                guard case SessionError.systemAudio = error else { return problems }
                PrivacySettings.openScreenRecording()
            }
        }
        return problems
    }

    func stop(keepStatus: Bool = false) async {
        guard isRunning else { return }
        isRunning = false
        summaryTask?.cancel()
        mic?.stop()
        mic = nil
        await system?.stop()
        system = nil
        for transcriber in transcribers.values { await transcriber.stop() }
        transcribers.removeAll()
        [Speaker.them, .me].forEach(flushPending)
        partials.removeAll()
        levels.removeAll()
        let recordingResult = isRecording ? await stopRecording() : nil
        await refreshSummary()
        log?.finish(summary: summary)
        guard !keepStatus else { return }
        status = recordingResult ?? "Stopped. Transcript saved to \(log?.url.lastPathComponent ?? "-")"
    }

    var logURL: URL? { log?.url }

    /// ⌃⌥C: the whole session file, including lines cleared from the screen. While a session runs,
    /// the summary is not in the file yet, so the current one is appended.
    func transcriptForClipboard() -> String? {
        guard let contents = log?.contents else { return nil }
        guard isRunning, let summaryText = TranscriptLog.summaryMarkdown(summary, title: "Summary (so far)") else {
            return contents
        }
        return contents + summaryText
    }

    /// Sample content for checking the overlay layout (`--demo`).
    func loadDemo(extraLines: Int = 0) {
        startedAt = Date().addingTimeInterval(-754)
        isRunning = true
        status = "Listening"
        segments = SampleContent.segments + (0..<extraLines).map { index in
            Segment(speaker: index % 2 == 0 ? .them : .me, time: Date(), japanese: "追加の発言その\(index + 1)です。議題の確認をお願いします。", english: nil)
        }
        partials = SampleContent.partials
        recordingStartedAt = Date().addingTimeInterval(-95)
        recordingBytes = 6_100_000
        terms = SampleContent.terms
        summary = SampleContent.summary
    }

    // MARK: - Setup

    private func reset() {
        segments.removeAll()
        partials.removeAll()
        terms.removeAll()
        summary = .empty
        explanation = nil
        summarizedCount = 0
    }

    private func configureIntelligence() {
        switch settings.engine {
        case .gemini:
            let model = GeminiTextModel(apiKey: settings.apiKey, model: settings.textModel)
            analyzer = GeminiSegmentAnalyzer(model: model)
            summarizer = Summarizer(model: model, maxInputCharacters: 12_000)
        case .apple:
            analyzer = AppleSegmentAnalyzer()
            summarizer = AppleOnDeviceModel.isAvailable
                ? Summarizer(model: AppleOnDeviceModel(), maxInputCharacters: 1_800)
                : nil
        }
    }

    private func makeTranscriber(for speaker: Speaker) -> Transcriber {
        let transcriber: Transcriber
        switch settings.engine {
        case .gemini:
            transcriber = GeminiLiveTranscriber(config: .init(
                apiKey: settings.apiKey,
                model: settings.liveModel,
                languageCodes: ["ja-JP"],
                vocabulary: settings.vocabularyTerms
            ))
        case .apple:
            transcriber = AppleSpeechTranscriber(vocabulary: settings.vocabularyTerms)
        }
        transcriber.onEvent = { [weak self] event in
            self?.handle(event, from: speaker)
        }
        return transcriber
    }

    private func startMic() async throws {
        guard await MicCapture.requestPermission() else { throw SessionError.micDenied }
        let transcriber = makeTranscriber(for: .me)
        try await transcriber.start()
        transcribers[.me] = transcriber
        let capture = MicCapture()
        capture.onRestart = { [weak self] message in
            Task { @MainActor in self?.status = message }
        }
        let meter = makeMeter(for: .me)
        let tap = recordingTap
        try capture.start(echoCancellation: settings.echoCancellation) { buffer in
            meter.record(buffer)
            tap.write(buffer, from: .me)
            transcriber.append(buffer)
        }
        mic = capture
    }

    private func startSystemAudio() async throws {
        let transcriber = makeTranscriber(for: .them)
        try await transcriber.start()
        let capture = SystemAudioCapture()
        capture.onRestart = { [weak self] message in
            Task { @MainActor in self?.status = message }
        }
        capture.onError = { [weak self] error in
            Task { @MainActor in self?.status = "System audio stopped: \(error.localizedDescription)" }
        }
        do {
            let meter = makeMeter(for: .them)
            let tap = recordingTap
            try await capture.start { buffer in
                meter.record(buffer)
                tap.write(buffer, from: .them)
                transcriber.append(buffer)
            }
        } catch {
            await transcriber.stop()
            throw SessionError.systemAudio(error.localizedDescription)
        }
        transcribers[.them] = transcriber
        system = capture
    }

    // MARK: - Recording

    var isRecording: Bool { recordingStartedAt != nil }

    func announce(_ message: String) {
        status = message
    }

    /// ⌃⌥R: starts a recording at any moment (starting a session first if needed) or stops the current one.
    func toggleRecording() async {
        if isRecording {
            status = await stopRecording()
            return
        }
        if !isRunning { await start() }
        guard isRunning, !isRecording else { return }
        startRecording()
    }

    private func startRecording() {
        do {
            let recording = try MeetingRecording(directory: TranscriptLog.directory)
            recordingTap.current = recording
            recordingStartedAt = recording.startedAt
            recordingBytes = 0
            recordingStalled = false
            log?.note("● 録音開始")
            DebugLog.write("recording started: \(recording.folder.lastPathComponent)")
            watchRecording(recording)
        } catch {
            status = "Recording could not start: \(error.localizedDescription)"
        }
    }

    /// Polls the bytes on disk every second. If they stop growing for 3 s the badge turns into a warning.
    private func watchRecording(_ recording: MeetingRecording) {
        recordingWatch?.cancel()
        recordingWatch = Task { [weak self] in
            var lastBytes: Int64 = -1
            var unchangedSeconds = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                let bytes = recording.totalBytes
                unchangedSeconds = bytes == lastBytes ? unchangedSeconds + 1 : 0
                lastBytes = bytes
                self?.recordingBytes = bytes
                self?.recordingStalled = unchangedSeconds >= 3
            }
        }
    }

    /// Returns a status line describing where the recording went.
    private func stopRecording() async -> String {
        guard let recording = recordingTap.current else { return status }
        recordingTap.current = nil
        recordingWatch?.cancel()
        recordingStartedAt = nil
        recordingStalled = false
        status = "Saving recording…"
        do {
            let url = try await recording.finish()
            log?.note("■ 録音停止: \(url.lastPathComponent)")
            DebugLog.write("recording saved: \(url.lastPathComponent)")
            return "Recording saved: \(url.lastPathComponent)"
        } catch {
            DebugLog.write("recording finalize failed: \(error.localizedDescription)")
            return "Recording kept as raw audio in \(recording.folder.lastPathComponent): \(error.localizedDescription)"
        }
    }

    /// Empties the overlay only. The transcript file keeps everything, and the next summary starts from here.
    func clearScreen() {
        segments.removeAll()
        terms.removeAll()
        summary = .empty
        explanation = nil
        summarizedCount = 0
        clearCount += 1
    }

    private func makeMeter(for speaker: Speaker) -> AudioMeter {
        let meter = AudioMeter(name: speaker.rawValue)
        meter.onLevel = { [weak self] level in
            Task { @MainActor in self?.levels[speaker] = level }
        }
        return meter
    }

    // MARK: - Events

    private func handle(_ event: TranscriptEvent, from speaker: Speaker) {
        guard isRunning else { return }
        switch event {
        case .partial(let text):
            partials[speaker] = (pendingText[speaker] ?? "") + text
        case .final(let text):
            DebugLog.write("final \(speaker.rawValue): \(text)")
            collectFinal(text.trimmingCharacters(in: .whitespacesAndNewlines), speaker: speaker)
        case .status(let message):
            status = message
        case .error(let message):
            status = message
        }
    }

    /// Gemini finalizes on short pauses, often mid-sentence. Fragments are joined until the sentence ends
    /// or the speaker is quiet for 2 s, so translation sees whole sentences.
    private func collectFinal(_ text: String, speaker: Speaker) {
        guard !text.isEmpty else { return }
        let joined = (pendingText[speaker] ?? "") + text
        pendingText[speaker] = joined
        partials[speaker] = joined
        flushTasks[speaker]?.cancel()

        if FragmentJoining.shouldFlush(joined) {
            flushPending(speaker)
            return
        }
        flushTasks[speaker] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.flushPending(speaker)
        }
    }

    private func flushPending(_ speaker: Speaker) {
        flushTasks[speaker]?.cancel()
        flushTasks[speaker] = nil
        guard let text = pendingText.removeValue(forKey: speaker) else { return }
        partials[speaker] = nil
        appendSegment(text, speaker: speaker)
    }

    private func appendSegment(_ text: String, speaker: Speaker) {
        guard !text.isEmpty else { return }
        if speaker == .me && isEchoOfOthers(text) {
            DebugLog.write("dropped mic echo: \(text)")
            return
        }
        let segment = Segment(speaker: speaker, time: Date(), japanese: text)
        let context = segments.suffix(4).map { "\($0.speaker.label): \($0.japanese)" }
        segments.append(segment)
        analyze(segment, context: context)
    }

    /// Without headphones the mic hears the speakers, so 自分 repeats 相手. A mic line whose character pairs
    /// mostly appear in what 相手 said during the last 15 s is treated as that echo.
    private func isEchoOfOthers(_ text: String) -> Bool {
        let cutoff = Date().addingTimeInterval(-15)
        let recent = segments.filter { $0.speaker == .them && $0.time >= cutoff }.map(\.japanese)
        let others = (recent + [pendingText[.them], partials[.them]].compactMap { $0 }).joined()
        return EchoDetection.isEcho(text, of: others)
    }

    private func analyze(_ segment: Segment, context: [String]) {
        guard let analyzer, settings.showTranslation || settings.showTerms else {
            log?.append(segment)
            return
        }
        let known = terms.map(\.term)
        Task {
            do {
                let result = try await analyzer.analyze(segment.japanese, context: context, knownTerms: known)
                apply(result, to: segment.id)
            } catch {
                status = "Translate: \(error.localizedDescription)"
                log?.append(segment)
            }
        }
    }

    private func apply(_ analysis: SegmentAnalysis, to id: UUID) {
        guard let index = segments.firstIndex(where: { $0.id == id }) else { return }
        segments[index].english = analysis.en
        log?.append(segments[index])
        let known = Set(terms.map(\.term))
        let fresh = (analysis.terms ?? []).filter { !known.contains($0.term) }
        terms.insert(contentsOf: fresh, at: 0)
    }

    // MARK: - Summary

    private func startSummaryLoop() {
        guard summarizer != nil else { return }
        summaryTask = Task { [weak self] in
            while !Task.isCancelled {
                let interval = self?.settings.summaryIntervalSeconds ?? 60
                try? await Task.sleep(for: .seconds(max(15, interval)))
                guard !Task.isCancelled else { return }
                await self?.refreshSummary()
            }
        }
    }

    /// ⌃⌥Y: summarizes now instead of waiting for the next interval.
    func summarizeNow() async {
        guard summarizer != nil else {
            status = "要約 unavailable: \(settings.engine == .apple ? "turn on Apple Intelligence" : "no Gemini key")"
            return
        }
        guard segments.count > summarizedCount else {
            status = "要約 is up to date"
            return
        }
        await refreshSummary()
    }

    /// ⌃⌥E: explains roughly the last minute, with the 要約 and earlier lines as background.
    func explainRecent() async {
        guard let summarizer else {
            status = "説明 unavailable: \(settings.engine == .apple ? "turn on Apple Intelligence" : "no Gemini key")"
            return
        }
        let cutoff = Date().addingTimeInterval(-60)
        let lines = segments.map { "\($0.speaker.label): \($0.japanese)" }
        let recentCount = max(segments.filter { $0.time >= cutoff }.count, min(3, segments.count))
        let pending = [Speaker.them, .me].compactMap { speaker in partials[speaker].map { "\(speaker.label): \($0)" } }
        let last = Array(lines.suffix(recentCount)) + pending
        guard !last.isEmpty else {
            status = "Nothing to explain yet"
            return
        }
        guard !explaining else { return }
        explaining = true
        defer { explaining = false }
        let earlier = Array(lines.dropLast(recentCount).suffix(40))
        let clearCountAtRequest = clearCount
        do {
            let result = try await summarizer.explain(summary: summary, earlierLines: earlier, lastLines: last)
            guard clearCount == clearCountAtRequest else { return }
            explanation = result
            log?.note("説明: " + result.points.joined(separator: " / "))
        } catch {
            status = "説明: \(error.localizedDescription)"
        }
    }

    private func refreshSummary() async {
        guard let summarizer, segments.count > summarizedCount, !summarizing else { return }
        summarizing = true
        defer { summarizing = false }
        let fresh = segments[summarizedCount...].map { "\($0.speaker.label): \($0.japanese)" }
        let target = segments.count
        let clearCountAtRequest = clearCount
        do {
            let updated = try await summarizer.update(previous: summary, newLines: Array(fresh))
            guard clearCount == clearCountAtRequest else { return }
            summary = updated
            summarizedCount = target
        } catch {
            status = "Summary: \(error.localizedDescription)"
        }
    }
}

enum PrivacySettings {
    static func openScreenRecording() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") else { return }
        NSWorkspace.shared.open(url)
    }
}

enum SessionError: LocalizedError {
    case noSource
    case micDenied
    case systemAudio(String)

    var errorDescription: String? {
        switch self {
        case .noSource: return "Turn on the microphone or system audio in Settings"
        case .micDenied: return "Microphone access denied (System Settings > Privacy & Security > Microphone)"
        case .systemAudio: return "相手 off: allow Realtime HUD in Screen & System Audio Recording, then restart"
        }
    }
}
