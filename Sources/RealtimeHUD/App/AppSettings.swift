import Foundation
import Security

enum OverlayCorner: String, CaseIterable, Identifiable {
    case topLeft, topRight, bottomLeft, bottomRight

    var id: String { rawValue }

    var label: String {
        switch self {
        case .topLeft: return "Top left"
        case .topRight: return "Top right"
        case .bottomLeft: return "Bottom left"
        case .bottomRight: return "Bottom right"
        }
    }

    var isTop: Bool { self == .topLeft || self == .topRight }
    var isLeft: Bool { self == .topLeft || self == .bottomLeft }
}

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
    @Published var showTranslation: Bool { didSet { store(showTranslation, "showTranslation") } }
    @Published var showTerms: Bool { didSet { store(showTerms, "showTerms") } }
    @Published var showSummary: Bool { didSet { store(showSummary, "showSummary") } }
    @Published var transcriptHeight: Double { didSet { store(transcriptHeight, "transcriptHeight") } }
    @Published var overlayOpacity: Double { didSet { store(overlayOpacity, "overlayOpacity") } }
    /// "builtin" or a screen's localized name.
    @Published var overlayScreen: String { didSet { store(overlayScreen, "overlayScreen") } }
    @Published var overlayCorner: OverlayCorner { didSet { store(overlayCorner.rawValue, "overlayCorner") } }
    @Published var summaryHeight: Double { didSet { store(summaryHeight, "summaryHeight") } }
    @Published var saveAudio: Bool { didSet { store(saveAudio, "saveAudio") } }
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
        showTranslation = defaults.object(forKey: "showTranslation") as? Bool ?? false
        showTerms = defaults.object(forKey: "showTerms") as? Bool ?? false
        showSummary = defaults.object(forKey: "showSummary") as? Bool ?? true
        transcriptHeight = defaults.object(forKey: "transcriptHeight") as? Double ?? 180
        overlayOpacity = defaults.object(forKey: "overlayOpacity") as? Double ?? 1
        overlayScreen = defaults.string(forKey: "overlayScreen") ?? "builtin"
        overlayCorner = OverlayCorner(rawValue: defaults.string(forKey: "overlayCorner") ?? "") ?? .topLeft
        summaryHeight = defaults.object(forKey: "summaryHeight") as? Double ?? 120
        saveAudio = defaults.object(forKey: "saveAudio") as? Bool ?? false
        fontSize = defaults.object(forKey: "fontSize") as? Double ?? 14
        backgroundOpacity = defaults.object(forKey: "backgroundOpacity") as? Double ?? 0.72
        let resolved = Self.resolveAPIKey()
        apiKey = resolved?.key ?? ""
        apiKeySource = resolved?.source
    }

    /// Where the key came from, shown in Settings. nil means it was never set.
    let apiKeySource: String?

    /// Order: process environment, then the first `.env` found, then the Keychain (key typed in Settings).
    private static func resolveAPIKey() -> (key: String, source: String)? {
        if let key = ProcessInfo.processInfo.environment["GEMINI_API_KEY"], !key.isEmpty {
            return (key, "environment variable GEMINI_API_KEY")
        }
        for url in EnvFile.candidates {
            guard let key = EnvFile.value("GEMINI_API_KEY", in: url) else { continue }
            return (key, url.path)
        }
        guard let key = Keychain.load(account: "gemini-api-key") else { return nil }
        return (key, "Keychain")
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

enum EnvFile {
    /// The repo root when running the app from `build/`, the working directory for `swift run`, then a per-user config folder.
    static var candidates: [URL] {
        let repoRoot = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
        let workingDirectory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let config = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/realtime-hud")
        return [repoRoot, workingDirectory, config].map { $0.appendingPathComponent(".env") }
    }

    static func value(_ name: String, in url: URL) -> String? {
        guard let contents = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let line = contents
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.hasPrefix("\(name)=") || $0.hasPrefix("export \(name)=") }
        guard let line, let equals = line.firstIndex(of: "=") else { return nil }
        let value = line[line.index(after: equals)...]
            .trimmingCharacters(in: .whitespaces)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        return value.isEmpty ? nil : value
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
