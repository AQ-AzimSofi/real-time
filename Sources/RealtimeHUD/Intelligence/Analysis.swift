import Foundation
import Translation

struct Term: Codable, Hashable, Identifiable {
    let term: String
    let reading: String?
    let meaning: String
    var id: String { term }
}

struct SegmentAnalysis: Decodable {
    let en: String?
    let terms: [Term]?
}

struct MeetingSummary: Codable, Equatable {
    let points: [String]
    let todos: [String]

    static let empty = MeetingSummary(points: [], todos: [])
}

protocol SegmentAnalyzer {
    func analyze(_ segment: String, context: [String], knownTerms: [String]) async throws -> SegmentAnalysis
}

private enum Shapes {
    static let term = JSONShape.object([("term", .string), ("reading", .string), ("meaning", .string)])
    static let analysis = JSONShape.object([("en", .string), ("terms", .array(term))])
    static let termsOnly = JSONShape.object([("terms", .array(term))])
    static let summary = JSONShape.object([("points", .array(.string)), ("todos", .array(.string))])
    static let explanation = JSONShape.object([("points", .array(.string))])
}

private enum Prompts {
    static let termRules = """
    "terms": up to 3 items worth looking up for a non-native listener: business jargon, acronyms, \
    company/product names, set phrases, uncommon kanji words or keigo idioms. Skip everyday words and \
    anything in KNOWN_TERMS. Each item is {"term": original Japanese, "reading": hiragana or null, \
    "meaning": short English explanation, max 12 words}. Use [] when nothing qualifies.
    """

    static let analyze = """
    You assist a non-native Japanese speaker in a live work meeting. You get one transcribed Japanese \
    utterance (it may contain speech-recognition errors) plus a few earlier utterances for context.
    Reply with only a JSON object: {"en": string, "terms": array}.
    "en": a natural, concise English translation of the NEW utterance only. Fix obvious recognition errors \
    using context. If it is already English, return it as is.
    \(termRules)
    """

    static let termsOnly = """
    You assist a non-native Japanese speaker in a live work meeting. You get one transcribed Japanese utterance.
    Reply with only a JSON object: {"terms": array}.
    \(termRules)
    """

    static let explain = """
    A non-native listener in a live Japanese work meeting did not follow the last part of the conversation.
    You get the running meeting summary, earlier lines for context, and the LAST LINES they missed
    (自分 = the user, 相手 = other participants; speech recognition may contain errors).
    Explain only the LAST LINES, using the rest as background.
    Return only a JSON object {"points": [string]} in plain, simple English, at most 3 points, max 25 words each:
    1. what was just said, in plain words;
    2. what it means for the user: a question to answer, a request, or a decision (skip if none);
    3. any word or reference that is easy to miss, explained (skip if none).
    Write statements, not questions. Use only names, days and numbers that appear in the lines.
    """

    static let summary = """
    You keep a running summary of a live Japanese work meeting for a non-native listener.
    You get the previous summary (JSON) and the newest transcript lines (自分 = the user, 相手 = other participants).
    Return only an updated JSON object {"points": [string], "todos": [string]} in English:
    "points": at most 5 short bullets covering the whole meeting so far, newest topic last, max 18 words each.
    "todos": decisions, requests or action items, especially ones for the user, with who/when if stated. Max 4.
    Keep earlier points unless they were superseded. Do not invent facts.
    """
}

private func analysisPrompt(_ segment: String, context: [String], knownTerms: [String]) -> String {
    """
    CONTEXT (earlier):
    \(context.suffix(4).joined(separator: "\n"))

    KNOWN_TERMS: \(knownTerms.suffix(60).joined(separator: ", "))

    NEW:
    \(segment)
    """
}

struct GeminiSegmentAnalyzer: SegmentAnalyzer {
    let model: TextModel

    func analyze(_ segment: String, context: [String], knownTerms: [String]) async throws -> SegmentAnalysis {
        let prompt = analysisPrompt(segment, context: context, knownTerms: knownTerms)
        let raw = try await model.generateJSON(system: Prompts.analyze, prompt: prompt, shape: Shapes.analysis)
        return try decodeModelJSON(SegmentAnalysis.self, from: raw)
    }
}

/// Translation stays on-device via the Translation framework; terms come from the on-device LLM when Apple Intelligence is available.
final class AppleSegmentAnalyzer: SegmentAnalyzer {
    private let session = TranslationSession(
        installedSource: Locale.Language(identifier: "ja"),
        target: Locale.Language(identifier: "en")
    )
    private let termsModel: TextModel? = AppleOnDeviceModel.isAvailable ? AppleOnDeviceModel() : nil

    func analyze(_ segment: String, context: [String], knownTerms: [String]) async throws -> SegmentAnalysis {
        let english: String?
        do {
            english = try await session.translate(segment).targetText
        } catch {
            throw AnalysisError.translationUnavailable(error.localizedDescription)
        }
        guard let termsModel else { return SegmentAnalysis(en: english, terms: nil) }
        let prompt = analysisPrompt(segment, context: [], knownTerms: knownTerms)
        let raw = try? await termsModel.generateJSON(system: Prompts.termsOnly, prompt: prompt, shape: Shapes.termsOnly)
        let terms = raw.flatMap { try? decodeModelJSON(SegmentAnalysis.self, from: $0) }?.terms
        return SegmentAnalysis(en: english, terms: terms)
    }
}

struct Explanation: Codable, Equatable {
    let points: [String]
}

struct Summarizer {
    let model: TextModel
    let maxInputCharacters: Int

    /// Explains `lastLines` with the running summary and `earlierLines` as background.
    func explain(summary: MeetingSummary, earlierLines: [String], lastLines: [String]) async throws -> Explanation {
        let summaryJSON = (try? JSONEncoder().encode(summary)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        let lastBudget = maxInputCharacters / 3
        let last = String(lastLines.joined(separator: "\n").suffix(lastBudget))
        let earlier = String(earlierLines.joined(separator: "\n").suffix(maxInputCharacters - last.count))
        let prompt = maxInputCharacters < 4_000
            ? "LAST LINES (explain only these):\n\(last)\n\nBACKGROUND SUMMARY:\n\(summaryJSON)"
            : "MEETING SUMMARY:\n\(summaryJSON)\n\nEARLIER LINES:\n\(earlier)\n\nLAST LINES:\n\(last)"
        return try await generateExplanation(prompt: prompt, attemptsLeft: 2)
    }

    /// The on-device model sometimes drops the requested JSON shape, so one retry is made,
    /// and a last malformed answer is still shown as plain lines rather than discarded.
    private func generateExplanation(prompt: String, attemptsLeft: Int) async throws -> Explanation {
        let raw = try await model.generateJSON(system: Prompts.explain, prompt: prompt, shape: Shapes.explanation)
        if let decoded = try? decodeModelJSON(Explanation.self, from: raw), !decoded.points.isEmpty {
            return decoded
        }
        guard attemptsLeft <= 1 else {
            return try await generateExplanation(prompt: prompt, attemptsLeft: attemptsLeft - 1)
        }
        let lines = raw
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " -•*{}[]\",")) }
            .filter { $0.count > 3 && !$0.hasPrefix("points") }
        guard !lines.isEmpty else { throw ModelError.emptyResponse }
        return Explanation(points: Array(lines.prefix(3)))
    }

    func update(previous: MeetingSummary, newLines: [String]) async throws -> MeetingSummary {
        let previousJSON = (try? JSONEncoder().encode(previous)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        let lines = String(newLines.joined(separator: "\n").suffix(maxInputCharacters))
        let prompt = "PREVIOUS SUMMARY:\n\(previousJSON)\n\nNEW LINES:\n\(lines)"
        let raw = try await model.generateJSON(system: Prompts.summary, prompt: prompt, shape: Shapes.summary)
        return try decodeModelJSON(MeetingSummary.self, from: raw)
    }
}

enum AnalysisError: LocalizedError {
    case translationUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .translationUnavailable(let detail):
            return "On-device ja→en translation unavailable. Install Japanese and English in System Settings > General > Language & Region > Translation Languages. (\(detail))"
        }
    }
}
