import Foundation
import FoundationModels

protocol TextModel {
    /// Returns the model's raw text, expected to be a JSON object as instructed by `system`.
    func generateJSON(system: String, prompt: String) async throws -> String
}

struct GeminiTextModel: TextModel {
    let apiKey: String
    let model: String

    func generateJSON(system: String, prompt: String) async throws -> String {
        let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        let body: [String: Any] = [
            "systemInstruction": ["parts": [["text": system]]],
            "contents": [["role": "user", "parts": [["text": prompt]]]],
            "generationConfig": ["responseMimeType": "application/json", "temperature": 0.2],
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            throw ModelError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let candidates = json?["candidates"] as? [[String: Any]]
        let content = candidates?.first?["content"] as? [String: Any]
        let parts = content?["parts"] as? [[String: Any]] ?? []
        let text = parts.compactMap { $0["text"] as? String }.joined()
        guard !text.isEmpty else { throw ModelError.emptyResponse }
        return text
    }
}

struct AppleOnDeviceModel: TextModel {
    static var isAvailable: Bool {
        SystemLanguageModel.default.isAvailable
            && SystemLanguageModel.default.supportsLocale(Locale(identifier: "ja-JP"))
    }

    func generateJSON(system: String, prompt: String) async throws -> String {
        guard Self.isAvailable else { throw ModelError.onDeviceUnavailable }
        let session = LanguageModelSession(instructions: system)
        let response = try await session.respond(to: prompt)
        return response.content
    }
}

enum ModelError: LocalizedError {
    case http(Int, String)
    case emptyResponse
    case onDeviceUnavailable

    var errorDescription: String? {
        switch self {
        case .http(let status, let body): return "Gemini HTTP \(status): \(body.prefix(200))"
        case .emptyResponse: return "Model returned no text"
        case .onDeviceUnavailable: return "Apple Intelligence is off or does not support Japanese on this Mac"
        }
    }
}

/// Pulls the first JSON object out of model text, tolerating code fences or prose around it.
func decodeModelJSON<T: Decodable>(_ type: T.Type, from text: String) throws -> T {
    guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}") else {
        throw ModelError.emptyResponse
    }
    return try JSONDecoder().decode(T.self, from: Data(text[start...end].utf8))
}
