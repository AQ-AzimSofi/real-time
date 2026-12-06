import Testing
@testable import RealtimeHUD

struct ModelJSONTests {
    @Test func decodesPlainJSON() throws {
        let result = try decodeModelJSON(MeetingSummary.self, from: #"{"points":["a"],"todos":["b"]}"#)
        #expect(result == MeetingSummary(points: ["a"], todos: ["b"]))
    }

    @Test func decodesJSONInsideCodeFences() throws {
        let text = "```json\n{\"points\":[\"a\"],\"todos\":[]}\n```"
        #expect(try decodeModelJSON(MeetingSummary.self, from: text).points == ["a"])
    }

    @Test func decodesJSONSurroundedByProse() throws {
        let text = "Here is the summary:\n{\"points\":[\"a\"],\"todos\":[\"b\"]}\nHope that helps."
        #expect(try decodeModelJSON(MeetingSummary.self, from: text).todos == ["b"])
    }

    @Test func decodesNestedObjects() throws {
        let text = #"{"en":"hi","terms":[{"term":"SLA","reading":"エスエルエー","meaning":"service level"}]}"#
        let result = try decodeModelJSON(SegmentAnalysis.self, from: text)
        #expect(result.en == "hi")
        #expect(result.terms?.first?.term == "SLA")
    }

    @Test func throwsEmptyResponseWhenThereIsNoJSON() {
        #expect(throws: ModelError.self) {
            try decodeModelJSON(MeetingSummary.self, from: "no json here")
        }
    }

    @Test func throwsOnInvalidJSON() {
        #expect(throws: (any Error).self) {
            try decodeModelJSON(MeetingSummary.self, from: "{points: [oops}")
        }
    }

    @Test func throwsWhenShapeDoesNotMatch() {
        #expect(throws: (any Error).self) {
            try decodeModelJSON(MeetingSummary.self, from: #"{"other":1}"#)
        }
    }
}
