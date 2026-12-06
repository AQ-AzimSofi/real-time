import AVFoundation

/// One recording, built to survive crashes:
/// while recording, each source is appended as raw 16-bit PCM to its own file in a `.recording` folder
/// (raw PCM has no header to finalize, so every byte written is recoverable even after a crash or force quit).
/// When the recording stops, both tracks are mixed into a single AAC `.m4a`, the result is verified,
/// and only then is the raw folder deleted. Leftover folders from a crash are finished on the next launch.
final class MeetingRecording {
    static let sampleRate = 16_000.0
    private static let bytesPerSecond = Int64(sampleRate) * 2
    /// A source that stalls longer than this is padded with silence so both tracks stay aligned in time.
    private static let gapToleranceSeconds = 0.25

    let folder: URL
    let outputURL: URL
    let startedAt: Date

    private let queue = DispatchQueue(label: "realtimehud.recording")
    private var handles: [Speaker: FileHandle] = [:]
    private var bytesWritten: [Speaker: Int64] = [:]
    private var lastSync = Date()

    init(directory: URL, startedAt: Date = Date()) throws {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HHmmss"
        let stamp = formatter.string(from: startedAt)
        self.startedAt = startedAt
        folder = directory.appendingPathComponent("\(stamp).recording", isDirectory: true)
        outputURL = directory.appendingPathComponent("\(stamp)_recording.m4a")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for speaker in [Speaker.me, .them] {
            let url = Self.trackURL(in: folder, speaker: speaker)
            FileManager.default.createFile(atPath: url.path, contents: nil)
            handles[speaker] = try FileHandle(forWritingTo: url)
            bytesWritten[speaker] = 0
        }
    }

    /// Total bytes on disk across tracks; the overlay shows this so a growing number proves audio is being saved.
    var totalBytes: Int64 {
        queue.sync { bytesWritten.values.reduce(0, +) }
    }

    /// Takes 16 kHz mono Float32 buffers. Safe to call from any thread.
    func write(_ buffer: AVAudioPCMBuffer, from speaker: Speaker) {
        let pcm = buffer.int16LittleEndianData
        let arrival = Date()
        queue.async { [self] in
            guard let handle = handles[speaker] else { return }
            let written = bytesWritten[speaker] ?? 0
            let expectedEnd = Int64(arrival.timeIntervalSince(startedAt) * Self.sampleRate) * 2
            let expectedStart = expectedEnd - Int64(pcm.count)
            let gap = expectedStart - written
            let padding = gap > Int64(Self.gapToleranceSeconds * Double(Self.bytesPerSecond)) ? gap & ~1 : 0
            do {
                if padding > 0 { try handle.write(contentsOf: Data(count: Int(padding))) }
                try handle.write(contentsOf: pcm)
                bytesWritten[speaker] = written + padding + Int64(pcm.count)
            } catch {
                DebugLog.write("recording write \(speaker.rawValue): \(error.localizedDescription)")
            }
            guard Date().timeIntervalSince(lastSync) >= 5 else { return }
            lastSync = Date()
            handles.values.forEach { try? $0.synchronize() }
        }
    }

    /// Closes the raw tracks, then mixes and verifies the .m4a. Throws if the output cannot be trusted,
    /// in which case the raw folder is kept.
    func finish() async throws -> URL {
        queue.sync {
            handles.values.forEach {
                try? $0.synchronize()
                try? $0.close()
            }
            handles.removeAll()
        }
        return try await Self.finalize(folder: folder, outputURL: outputURL)
    }

    // MARK: - Finalizing (also used for crash recovery)

    static func finalize(folder: URL, outputURL: URL) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            try mix(folder: folder, into: outputURL)
            try verify(outputURL, againstFolder: folder)
            try FileManager.default.removeItem(at: folder)
            return outputURL
        }.value
    }

    /// Finishes `.recording` folders left behind by a crash. Returns the recovered files.
    /// Only folders created before `launchedAt` are touched, so a recording started by this run is never finalized early.
    static func recoverLeftovers(in directory: URL, createdBefore launchedAt: Date) async -> [URL] {
        let contents = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.creationDateKey])) ?? []
        let leftovers = contents.filter { url in
            guard url.pathExtension == "recording" else { return false }
            let created = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantFuture
            return created < launchedAt
        }
        var recovered: [URL] = []
        for folder in leftovers {
            let stamp = folder.deletingPathExtension().lastPathComponent
            let output = directory.appendingPathComponent("\(stamp)_recording.m4a")
            do {
                recovered.append(try await finalize(folder: folder, outputURL: output))
                DebugLog.write("recovered recording: \(output.lastPathComponent)")
            } catch {
                DebugLog.write("recovery failed for \(folder.lastPathComponent): \(error.localizedDescription)")
            }
        }
        return recovered
    }

    private static func trackURL(in folder: URL, speaker: Speaker) -> URL {
        folder.appendingPathComponent("\(speaker.rawValue).pcm")
    }

    private static func mix(folder: URL, into outputURL: URL) throws {
        let readers = try [Speaker.me, .them].compactMap { speaker -> FileHandle? in
            let url = trackURL(in: folder, speaker: speaker)
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            return try FileHandle(forReadingFrom: url)
        }
        defer { readers.forEach { try? $0.close() } }

        try? FileManager.default.removeItem(at: outputURL)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 48_000,
        ]
        let output = try AVAudioFile(forWriting: outputURL, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        defer { output.close() }

        let chunkFrames = 16_000
        while true {
            let chunks = try readers.map { try $0.read(upToCount: chunkFrames * 2) ?? Data() }
            let frames = chunks.map { $0.count / 2 }.max() ?? 0
            guard frames > 0 else { break }
            guard let buffer = AVAudioPCMBuffer(pcmFormat: speechFormat, frameCapacity: AVAudioFrameCount(frames)),
                  let samples = buffer.floatChannelData?[0] else { throw RecordingError.bufferAllocation }
            buffer.frameLength = AVAudioFrameCount(frames)
            for index in 0..<frames { samples[index] = 0 }
            for chunk in chunks {
                chunk.withUnsafeBytes { raw in
                    let values = raw.bindMemory(to: Int16.self)
                    for index in 0..<values.count {
                        samples[index] += Float(Int16(littleEndian: values[index])) / Float(Int16.max)
                    }
                }
            }
            for index in 0..<frames { samples[index] = max(-1, min(1, samples[index])) }
            try output.write(from: buffer)
        }
    }

    /// The mixed file must open and be as long as the longest raw track (within half a second).
    private static func verify(_ url: URL, againstFolder folder: URL) throws {
        let longestBytes = [Speaker.me, .them]
            .compactMap { try? FileManager.default.attributesOfItem(atPath: trackURL(in: folder, speaker: $0).path)[.size] as? Int64 }
            .max() ?? 0
        let expected = Double(longestBytes) / Double(bytesPerSecond)
        let file = try AVAudioFile(forReading: url)
        let actual = Double(file.length) / file.fileFormat.sampleRate
        guard abs(actual - expected) <= 0.5 else {
            throw RecordingError.verificationFailed(expected: expected, actual: actual)
        }
    }

    enum RecordingError: LocalizedError {
        case bufferAllocation
        case verificationFailed(expected: Double, actual: Double)

        var errorDescription: String? {
            switch self {
            case .bufferAllocation:
                return "Could not allocate an audio buffer while mixing"
            case .verificationFailed(let expected, let actual):
                return String(format: "Mixed file is %.1fs but the raw audio is %.1fs; raw files kept", actual, expected)
            }
        }
    }
}
