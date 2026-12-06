import AVFoundation
import Speech

/// On-device Japanese transcription with macOS 26 SpeechAnalyzer. Audio never leaves the Mac.
final class AppleSpeechTranscriber: Transcriber {
    var onEvent: ((TranscriptEvent) -> Void)?

    private let locale: Locale
    private let vocabulary: [String]
    private var analyzer: SpeechAnalyzer?
    private var inputContinuation: AsyncStream<AnalyzerInput>.Continuation?
    private var resultsTask: Task<Void, Never>?
    private var resampler: Resampler?
    private let lock = NSLock()

    init(locale: Locale = Locale(identifier: "ja-JP"), vocabulary: [String]) {
        self.locale = locale
        self.vocabulary = vocabulary
    }

    func start() async throws {
        guard let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else {
            throw TranscriberError.unsupportedLocale
        }
        let transcriber = SpeechTranscriber(
            locale: supported,
            transcriptionOptions: [],
            reportingOptions: [.volatileResults, .fastResults],
            attributeOptions: []
        )
        try await installAssetsIfNeeded(for: transcriber)

        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw TranscriberError.noAudioFormat
        }
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        if !vocabulary.isEmpty {
            let context = AnalysisContext()
            context.contextualStrings[.general] = vocabulary
            try? await analyzer.setContext(context)
        }
        try await analyzer.prepareToAnalyze(in: format)

        lock.withLock {
            resampler = format == speechFormat ? nil : Resampler(target: format)
            inputContinuation = continuation
        }
        self.analyzer = analyzer

        resultsTask = Task { [weak self] in
            do {
                for try await result in transcriber.results {
                    let text = String(result.text.characters)
                    self?.emit(result.isFinal ? .final(text) : .partial(text))
                }
            } catch {
                self?.emit(.error("Speech: \(error.localizedDescription)"))
            }
        }
        try await analyzer.start(inputSequence: stream)
        emit(.status("On-device speech ready"))
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.withLock {
            guard let continuation = inputContinuation else { return }
            guard let converted = resampler.map({ $0.convert(buffer) }) ?? buffer else { return }
            continuation.yield(AnalyzerInput(buffer: converted))
        }
    }

    func stop() async {
        lock.withLock {
            inputContinuation?.finish()
            inputContinuation = nil
        }
        try? await analyzer?.finalizeAndFinishThroughEndOfInput()
        resultsTask?.cancel()
        analyzer = nil
    }

    private func installAssetsIfNeeded(for transcriber: SpeechTranscriber) async throws {
        guard let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) else { return }
        emit(.status("Downloading Japanese speech model..."))
        try await request.downloadAndInstall()
    }

    private func emit(_ event: TranscriptEvent) {
        let handler = onEvent
        DispatchQueue.main.async { handler?(event) }
    }
}
