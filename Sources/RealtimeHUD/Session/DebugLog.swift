import AVFoundation
import Foundation

/// Plain-text diagnostics in ~/Documents/RealtimeHUD/debug.log: statuses, errors and per-source audio levels.
enum DebugLog {
    static let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("RealtimeHUD/debug.log")
    private static let queue = DispatchQueue(label: "realtimehud.debug-log")
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    static func write(_ message: String) {
        let line = "\(formatter.string(from: Date())) \(message)\n"
        queue.async {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard let handle = try? FileHandle(forWritingTo: url) else {
                try? Data(line.utf8).write(to: url)
                return
            }
            defer { try? handle.close() }
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
        }
    }
}

/// Counts buffers and peak level per source and reports every 5 s, so "no transcript" can be told apart from "no audio".
final class AudioMeter {
    private let name: String
    private let lock = NSLock()
    private var buffers = 0
    private var peak: Float = 0
    private var lastReport = Date()
    var onLevel: ((Float) -> Void)?

    init(name: String) {
        self.name = name
    }

    func record(_ buffer: AVAudioPCMBuffer) {
        guard let samples = buffer.floatChannelData?[0] else { return }
        let count = Int(buffer.frameLength)
        let level = (0..<count).reduce(Float(0)) { max($0, abs(samples[$1])) }
        onLevel?(level)
        let report: String? = lock.withLock {
            buffers += 1
            peak = max(peak, level)
            guard Date().timeIntervalSince(lastReport) >= 5 else { return nil }
            let line = "audio \(name): \(buffers) buffers, peak \(String(format: "%.3f", peak))"
            buffers = 0
            peak = 0
            lastReport = Date()
            return line
        }
        guard let report else { return }
        DebugLog.write(report)
    }
}
