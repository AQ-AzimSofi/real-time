import AVFoundation

/// Streams PCM to the Gemini Live API (`gemini-3.5-transcribe-live`) over a raw WebSocket.
/// A transcription session lasts at most 10 minutes, so the connection is rotated every 9 minutes:
/// the new socket takes over the audio while the old one is told the stream ended and drains its last result.
final class GeminiLiveTranscriber: Transcriber {
    struct Config {
        let apiKey: String
        let model: String
        let languageCodes: [String]
        let vocabulary: [String]
    }

    private final class Connection {
        let task: URLSessionWebSocketTask
        var ready = false
        var closed = false
        init(task: URLSessionWebSocketTask) { self.task = task }
    }

    var onEvent: ((TranscriptEvent) -> Void)?

    private let config: Config
    private let queue = DispatchQueue(label: "realtimehud.gemini-live")
    private let session = URLSession(configuration: .default)
    private let chunkBytes = 1_600
    private let backlogLimitBytes = 32_000 * 30
    private let rotationInterval: TimeInterval = 9 * 60

    private var current: Connection?
    private var pending = Data()
    private var backlog: [Data] = []
    private var running = false
    private var rotationWork: DispatchWorkItem?

    init(config: Config) {
        self.config = config
    }

    func start() async throws {
        guard !config.apiKey.isEmpty else { throw TranscriberError.missingAPIKey }
        queue.sync {
            running = true
            openConnection()
        }
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        let data = buffer.int16LittleEndianData
        queue.async { [self] in
            guard running else { return }
            pending.append(data)
            while pending.count >= chunkBytes {
                let chunk = pending.prefix(chunkBytes)
                pending.removeFirst(chunkBytes)
                send(chunk: Data(chunk))
            }
        }
    }

    func stop() async {
        queue.sync {
            running = false
            rotationWork?.cancel()
            guard let connection = current else { return }
            finish(connection)
            current = nil
        }
    }

    // MARK: - Connection lifecycle (always on `queue`)

    private func openConnection() {
        var components = URLComponents(string: "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent")!
        components.queryItems = [URLQueryItem(name: "key", value: config.apiKey)]
        let task = session.webSocketTask(with: components.url!)
        task.maximumMessageSize = 16 * 1024 * 1024
        let connection = Connection(task: task)
        current = connection
        task.resume()
        sendJSON(setupMessage(), on: connection)
        receive(on: connection)
        scheduleRotation()
    }

    private func setupMessage() -> [String: Any] {
        var transcription: [String: Any] = [
            "languageCodes": config.languageCodes,
            "mode": "VERBATIM",
        ]
        if !config.vocabulary.isEmpty {
            transcription["customVocabulary"] = Array(config.vocabulary.prefix(100))
        }
        return [
            "setup": [
                "model": "models/\(config.model)",
                "generationConfig": ["responseModalities": ["TEXT"]],
                "inputAudioTranscription": transcription,
                "realtimeInputConfig": [
                    "automaticActivityDetection": [
                        "startOfSpeechSensitivity": "START_SENSITIVITY_HIGH",
                        "prefixPaddingMs": 20,
                    ]
                ],
            ]
        ]
    }

    private func scheduleRotation() {
        rotationWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.rotate() }
        rotationWork = work
        queue.asyncAfter(deadline: .now() + rotationInterval, execute: work)
    }

    private func rotate() {
        guard running else { return }
        let old = current
        openConnection()
        guard let old else { return }
        finish(old)
    }

    /// Ends the stream so the server flushes the final transcript, then closes after a grace period.
    private func finish(_ connection: Connection) {
        sendJSON(["realtimeInput": ["audioStreamEnd": true]], on: connection)
        queue.asyncAfter(deadline: .now() + 3) {
            connection.closed = true
            connection.task.cancel(with: .normalClosure, reason: nil)
        }
    }

    private func reconnectAfterFailure(_ connection: Connection, reason: String) {
        guard running, connection === current, !connection.closed else { return }
        connection.closed = true
        connection.task.cancel()
        guard !Self.isFatal(reason) else {
            running = false
            emit(.error("Gemini: \(reason)"))
            return
        }
        emit(.status("Reconnecting: \(reason)"))
        queue.asyncAfter(deadline: .now() + 1) { [self] in
            guard running, current === connection else { return }
            openConnection()
        }
    }

    /// Auth and config errors will fail the same way on every retry, so they stop the stream instead.
    private static func isFatal(_ reason: String) -> Bool {
        let lowered = reason.lowercased()
        return ["api key", "permission", "not found", "invalid argument", "unsupported"].contains { lowered.contains($0) }
    }

    // MARK: - Sending

    private func send(chunk: Data) {
        guard let connection = current, connection.ready else {
            backlog.append(chunk)
            trimBacklog()
            return
        }
        sendAudio(chunk, on: connection)
    }

    private func sendAudio(_ chunk: Data, on connection: Connection) {
        let message: [String: Any] = [
            "realtimeInput": [
                "audio": ["data": chunk.base64EncodedString(), "mimeType": "audio/pcm;rate=16000"]
            ]
        ]
        sendJSON(message, on: connection)
    }

    private func trimBacklog() {
        let total = backlog.reduce(0) { $0 + $1.count }
        guard total > backlogLimitBytes, !backlog.isEmpty else { return }
        backlog.removeFirst()
    }

    private func flushBacklog(on connection: Connection) {
        let chunks = backlog
        backlog.removeAll()
        chunks.forEach { sendAudio($0, on: connection) }
    }

    private func sendJSON(_ object: [String: Any], on connection: Connection) {
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let text = String(data: data, encoding: .utf8) else { return }
        connection.task.send(.string(text)) { [weak self] error in
            guard let error, let self else { return }
            self.queue.async { self.reconnectAfterFailure(connection, reason: error.localizedDescription) }
        }
    }

    // MARK: - Receiving

    private func receive(on connection: Connection) {
        connection.task.receive { [weak self] result in
            guard let self else { return }
            self.queue.async {
                switch result {
                case .failure(let error):
                    let detail = connection.task.closeReason.flatMap { String(data: $0, encoding: .utf8) }
                    self.reconnectAfterFailure(connection, reason: detail ?? error.localizedDescription)
                case .success(let message):
                    self.handle(message, on: connection)
                    guard !connection.closed else { return }
                    self.receive(on: connection)
                }
            }
        }
    }

    private func handle(_ message: URLSessionWebSocketTask.Message, on connection: Connection) {
        let data: Data
        switch message {
        case .string(let text): data = Data(text.utf8)
        case .data(let raw): data = raw
        @unknown default: return
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }

        if json["setupComplete"] != nil {
            connection.ready = true
            emit(.status("Gemini connected"))
            guard connection === current else { return }
            flushBacklog(on: connection)
            return
        }
        if json["goAway"] != nil, connection === current {
            rotate()
            return
        }
        guard let content = json["serverContent"] as? [String: Any] else { return }
        if let interim = content["interimInputTranscription"] as? [String: Any],
           let text = interim["text"] as? String {
            emit(.partial(text))
        }
        if let final = content["inputTranscription"] as? [String: Any],
           let text = final["text"] as? String,
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            emit(.final(text))
        }
    }

    private func emit(_ event: TranscriptEvent) {
        let handler = onEvent
        DispatchQueue.main.async { handler?(event) }
    }
}

enum TranscriberError: LocalizedError {
    case missingAPIKey
    case unsupportedLocale
    case noAudioFormat

    var errorDescription: String? {
        switch self {
        case .missingAPIKey: return "Gemini API key is not set (menu bar > Settings)"
        case .unsupportedLocale: return "Japanese speech model is not available on this Mac"
        case .noAudioFormat: return "No compatible audio format for the speech model"
        }
    }
}
