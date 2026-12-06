import Foundation
import Testing
@testable import RealtimeHUD

struct TranscriptLogTests {
    private func makeLog() throws -> (log: TranscriptLog, text: () throws -> String) {
        let directory = try TestSupport.temporaryDirectory()
        let log = TranscriptLog(startedAt: Date(timeIntervalSince1970: 1_700_000_000), engine: "Test engine", directory: directory)
        return (log, { try String(contentsOf: log.url, encoding: .utf8) })
    }

    @Test func writesHeaderWithEngine() throws {
        let (log, text) = try makeLog()
        #expect(log.url.deletingLastPathComponent().lastPathComponent.hasPrefix("RealtimeHUDTests-"))
        #expect(log.url.pathExtension == "md")
        let content = try text()
        #expect(content.hasPrefix("# Meeting "))
        #expect(content.contains("Engine: Test engine"))
        #expect(content.contains("## Transcript"))
    }

    @Test func appendsSegmentWithSpeakerLabelAndTranslation() throws {
        let (log, text) = try makeLog()
        log.append(Segment(speaker: .them, time: Date(), japanese: "確認します", english: "I will check"))
        log.append(Segment(speaker: .me, time: Date(), japanese: "お願いします", english: nil))

        let content = try text()
        #expect(content.contains("] 相手: 確認します\n  > I will check\n"))
        #expect(content.contains("] 自分: お願いします\n"))
    }

    @Test func finishAppendsSummaryAndTodos() throws {
        let (log, text) = try makeLog()
        log.finish(summary: MeetingSummary(points: ["決定A"], todos: ["資料送付"]))

        let content = try text()
        #expect(content.contains("## Summary\n\n- 決定A\n"))
        #expect(content.contains("## TODO\n\n- [ ] 資料送付\n"))
    }

    @Test func finishWithEmptySummaryWritesNothing() throws {
        let (log, text) = try makeLog()
        let before = try text()
        log.finish(summary: .empty)
        #expect(try text() == before)
    }

    @Test func contentsReturnsWholeFileIncludingNotes() throws {
        let (log, text) = try makeLog()
        log.append(Segment(speaker: .them, time: Date(), japanese: "一行目", english: nil))
        log.note("● 録音開始")
        #expect(log.contents == (try text()))
        #expect(log.contents?.contains("● 録音開始") == true)
    }

    @Test func summaryMarkdownUsesGivenTitle() {
        let markdown = TranscriptLog.summaryMarkdown(MeetingSummary(points: ["決定A"], todos: []), title: "Summary (so far)")
        #expect(markdown?.contains("## Summary (so far)\n\n- 決定A\n") == true)
        #expect(TranscriptLog.summaryMarkdown(.empty) == nil)
    }
}
