import Foundation

/// Appends every finished segment to a Markdown file so a meeting can be turned into 議事録 later.
final class TranscriptLog {
    let url: URL
    private let timeFormatter: DateFormatter

    static let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("RealtimeHUD", isDirectory: true)

    init(startedAt: Date, engine: String, directory folder: URL = TranscriptLog.directory) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let fileFormatter = DateFormatter()
        fileFormatter.dateFormat = "yyyy-MM-dd_HHmmss"
        url = folder.appendingPathComponent("\(fileFormatter.string(from: startedAt)).md")

        timeFormatter = DateFormatter()
        timeFormatter.dateFormat = "HH:mm:ss"

        let headerFormatter = DateFormatter()
        headerFormatter.dateFormat = "yyyy-MM-dd HH:mm"
        write("# Meeting \(headerFormatter.string(from: startedAt))\n\nEngine: \(engine)\n\n## Transcript\n\n")
    }

    func append(_ segment: Segment) {
        let english = segment.english.map { "\n  > \($0)" } ?? ""
        write("- [\(timeFormatter.string(from: segment.time))] \(segment.speaker.label): \(segment.japanese)\(english)\n")
    }

    func note(_ text: String) {
        write("- [\(timeFormatter.string(from: Date()))] \(text)\n")
    }

    func finish(summary: MeetingSummary) {
        guard !summary.points.isEmpty || !summary.todos.isEmpty else { return }
        let points = summary.points.map { "- \($0)" }.joined(separator: "\n")
        let todos = summary.todos.map { "- [ ] \($0)" }.joined(separator: "\n")
        write("\n## Summary\n\n\(points)\n\n## TODO\n\n\(todos)\n")
    }

    private func write(_ text: String) {
        let data = Data(text.utf8)
        guard let handle = try? FileHandle(forWritingTo: url) else {
            try? data.write(to: url)
            return
        }
        defer { try? handle.close() }
        handle.seekToEndOfFile()
        handle.write(data)
    }
}
