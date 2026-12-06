import Foundation
import Security

enum Engine: String, CaseIterable, Identifiable {
    case gemini
    case apple

    var id: String { rawValue }

    var label: String {
        switch self {
        case .gemini: return "Gemini (cloud)"
        case .apple: return "Apple (on-device)"
        }
    }
}

final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    @Published var engine: Engine { didSet { store(engine.rawValue, "engine") } }
    @Published var captureMic: Bool { didSet { store(captureMic, "captureMic") } }
    @Published var captureSystem: Bool { didSet { store(captureSystem, "captureSystem") } }
    @Published var echoCancellation: Bool { didSet { store(echoCancellation, "echoCancellation") } }
    @Published var liveModel: String { didSet { store(liveModel, "liveModel") } }
    @Published var textModel: String { didSet { store(textModel, "textModel") } }
    @Published var vocabulary: String { didSet { store(vocabulary, "vocabulary") } }
    @Published var summaryIntervalSeconds: Double { didSet { store(summaryIntervalSeconds, "summaryInterval") } }
    @Published var visibleSegments: Int { didSet { store(visibleSegments, "visibleSegments") } }
    @Published var fontSize: Double { didSet { store(fontSize, "fontSize") } }
    @Published var backgroundOpacity: Double { didSet { store(backgroundOpacity, "backgroundOpacity") } }
    @Published var apiKey: String { didSet { Keychain.save(apiKey, account: "gemini-api-key") } }

    private init() {
        let defaults = UserDefaults.standard
        engine = Engine(rawValue: defaults.string(forKey: "engine") ?? "") ?? .gemini
        captureMic = defaults.object(forKey: "captureMic") as? Bool ?? true
        captureSystem = defaults.object(forKey: "captureSystem") as? Bool ?? true
        echoCancellation = defaults.object(forKey: "echoCancellation") as? Bool ?? false
        liveModel = defaults.string(forKey: "liveModel") ?? "gemini-3.5-transcribe-live"
        textModel = defaults.string(forKey: "textModel") ?? "gemini-3.5-flash-lite"
        vocabulary = defaults.string(forKey: "vocabulary") ?? ""
        summaryIntervalSeconds = defaults.object(forKey: "summaryInterval") as? Double ?? 60
        visibleSegments = defaults.object(forKey: "visibleSegments") as? Int ?? 4
        fontSize = defaults.object(forKey: "fontSize") as? Double ?? 14
        backgroundOpacity = defaults.object(forKey: "backgroundOpacity") as? Double ?? 0.72
        apiKey = Keychain.load(account: "gemini-api-key")
            ?? ProcessInfo.processInfo.environment["GEMINI_API_KEY"]
            ?? ""
    }

    var vocabularyTerms: [String] {
        vocabulary
            .components(separatedBy: CharacterSet(charactersIn: ",、\n"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    private func store(_ value: Any, _ key: String) {
        UserDefaults.standard.set(value, forKey: key)
    }
}

enum Keychain {
    private static let service = "local.realtimehud"

    static func save(_ value: String, account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        guard !value.isEmpty else { return }
        let attributes = query.merging([kSecValueData as String: Data(value.utf8)]) { $1 }
        SecItemAdd(attributes as CFDictionary, nil)
    }

    static func load(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        guard let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
