import AppKit
import AVFoundation
import Foundation
import SwiftUI

/// Headless check of the pipeline without capture permissions:
/// `RealtimeHUD --test <audio file> [--engine gemini|apple]` streams the file through transcription, translation and summary.
enum TestHarness {
    static func run(arguments: [String]) {
        guard let fileIndex = arguments.firstIndex(of: "--test"), arguments.count > fileIndex + 1 else {
            print("usage: RealtimeHUD --test <audio file> [--engine gemini|apple]")
            exit(2)
        }
        let path = arguments[fileIndex + 1]
        let engine = arguments.firstIndex(of: "--engine")
            .flatMap { Engine(rawValue: arguments[$0 + 1]) } ?? .gemini

        Task { @MainActor in
            do {
                try await execute(path: path, engine: engine)
                exit(0)
            } catch {
                print("FAILED: \(error.localizedDescription)")
                exit(1)
            }
        }
        RunLoop.main.run()
    }

    /// `RealtimeHUD --snapshot <out.png> [--lines N] [--preview]` renders the overlay with demo content in an offscreen window,
    /// since the live panel is hidden from screen capture. A real window is needed for ScrollView to draw.
    @MainActor
    static func snapshot(to path: String, extraLines: Int, preview: Bool) {
        let session = SessionController(settings: AppSettings.shared)
        let state = OverlayState()
        state.previewing = preview
        if !preview { session.loadDemo(extraLines: extraLines) }
        let view = OverlayView(session: session, settings: AppSettings.shared, state: state)
            .frame(width: 480, height: 560, alignment: .topLeading)
            .background(Color(red: 0.93, green: 0.94, blue: 0.96))
        let hosting = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(x: -3000, y: 0, width: 480, height: 560), styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = hosting
        window.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { exit(1) }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        exit(0)
    }

    /// `RealtimeHUD --explain [--engine gemini|apple]` runs the "explain the last minute" prompt on the sample meeting.
    @MainActor
    static func explainSample(engine: Engine) {
        let model: TextModel = engine == .gemini
            ? GeminiTextModel(apiKey: AppSettings.shared.apiKey, model: AppSettings.shared.textModel)
            : AppleOnDeviceModel()
        let summarizer = Summarizer(model: model, maxInputCharacters: engine == .gemini ? 12_000 : 1_800)
        let lines = SampleContent.segments.map { "\($0.speaker.label): \($0.japanese)" }
        Task { @MainActor in
            let started = Date()
            do {
                let result = try await summarizer.explain(
                    summary: SampleContent.summary, earlierLines: Array(lines.dropLast(2)), lastLines: Array(lines.suffix(2))
                )
                print(String(format: "%@ explain (%.1fs):", engine.rawValue, Date().timeIntervalSince(started)))
                result.points.forEach { print("  • \($0)") }
                exit(0)
            } catch {
                print("FAILED: \(error.localizedDescription)")
                exit(1)
            }
        }
        RunLoop.main.run()
    }

    @MainActor
    private static func execute(path: String, engine: Engine) async throws {
        let settings = AppSettings.shared
        let apiKey = ProcessInfo.processInfo.environment["GEMINI_API_KEY"] ?? settings.apiKey
        let transcriber: Transcriber
        let analyzer: SegmentAnalyzer
        let summarizer: Summarizer?
        switch engine {
        case .gemini:
            transcriber = GeminiLiveTranscriber(config: .init(
                apiKey: apiKey, model: settings.liveModel, languageCodes: ["ja-JP"], vocabulary: settings.vocabularyTerms
            ))
            let model = GeminiTextModel(apiKey: apiKey, model: settings.textModel)
            analyzer = GeminiSegmentAnalyzer(model: model)
            summarizer = Summarizer(model: model, maxInputCharacters: 12_000)
        case .apple:
            transcriber = AppleSpeechTranscriber(vocabulary: settings.vocabularyTerms)
            analyzer = AppleSegmentAnalyzer()
            summarizer = AppleOnDeviceModel.isAvailable ? Summarizer(model: AppleOnDeviceModel(), maxInputCharacters: 1_800) : nil
        }

        var finals: [String] = []
        var pendingAnalyses: [Task<Void, Never>] = []
        let started = Date()
        func stamp() -> String { String(format: "%6.2fs", Date().timeIntervalSince(started)) }

        transcriber.onEvent = { event in
            switch event {
            case .partial(let text): print("\(stamp()) partial: \(text)")
            case .status(let text): print("\(stamp()) status : \(text)")
            case .error(let text): print("\(stamp()) error  : \(text)")
            case .final(let text):
                print("\(stamp()) FINAL  : \(text)")
                let context = finals
                finals.append(text)
                pendingAnalyses.append(Task {
                    do {
                        let result = try await analyzer.analyze(text, context: context, knownTerms: [])
                        print("\(stamp())   EN   : \(result.en ?? "-")")
                        for term in result.terms ?? [] {
                            print("\(stamp())   TERM : \(term.term) (\(term.reading ?? "")) - \(term.meaning)")
                        }
                    } catch {
                        print("\(stamp())   analyze error: \(error.localizedDescription)")
                    }
                })
            }
        }

        try await transcriber.start()
        try await stream(fileAt: URL(fileURLWithPath: path), into: transcriber)
        try await Task.sleep(for: .seconds(4))
        await transcriber.stop()
        try await Task.sleep(for: .seconds(3))
        for task in pendingAnalyses { await task.value }

        guard !finals.isEmpty else { throw HarnessError.noFinalTranscript }
        guard let summarizer else { return }
        let summary = try await summarizer.update(previous: .empty, newLines: finals.map { "相手: \($0)" })
        print("SUMMARY:")
        summary.points.forEach { print("  • \($0)") }
        summary.todos.forEach { print("  → \($0)") }
    }

    enum HarnessError: LocalizedError {
        case noFinalTranscript

        var errorDescription: String? { "No FINAL transcript arrived" }
    }

    /// Feeds the file in 100 ms chunks at real-time pace, like live capture would.
    private static func stream(fileAt url: URL, into transcriber: Transcriber) async throws {
        let file = try AVAudioFile(forReading: url)
        let resampler = Resampler()
        let chunkFrames = AVAudioFrameCount(file.processingFormat.sampleRate / 10)
        while file.framePosition < file.length {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: chunkFrames) else { return }
            try file.read(into: buffer, frameCount: chunkFrames)
            guard let converted = resampler.convert(buffer) else { continue }
            transcriber.append(converted)
            try await Task.sleep(for: .milliseconds(100))
        }
        let silence = AVAudioPCMBuffer(pcmFormat: speechFormat, frameCapacity: 16_000)!
        silence.frameLength = 16_000
        for _ in 0..<2 {
            transcriber.append(silence)
            try await Task.sleep(for: .seconds(1))
        }
    }
}
