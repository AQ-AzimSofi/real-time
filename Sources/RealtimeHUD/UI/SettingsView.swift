import AppKit
import SwiftUI
import Translation

/// Plain ObservableObject instead of @State: the Command Line Tools toolchain ships without the SwiftUI macro plugin.
final class TranslationPackState: ObservableObject {
    @Published var configuration: TranslationSession.Configuration?
    @Published var status = ""
}

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var pack: TranslationPackState

    var body: some View {
        Form {
            Section("Engine") {
                Picker("Engine", selection: $settings.engine) {
                    ForEach(Engine.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                Text(engineNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if settings.engine == .apple {
                    HStack {
                        Button("Download ja→en translation pack") {
                            pack.configuration = .init(source: .init(identifier: "ja"), target: .init(identifier: "en"))
                        }
                        Text(pack.status).font(.caption)
                    }
                    Text(AppleOnDeviceModel.isAvailable
                         ? "Apple Intelligence: on (terms and summary enabled)"
                         : "Apple Intelligence: off. Turn it on in System Settings > Apple Intelligence & Siri for terms and summary.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .translationTask(pack.configuration) { session in
                do {
                    try await session.prepareTranslation()
                    pack.status = "Installed"
                } catch {
                    pack.status = error.localizedDescription
                }
            }

            Section("Gemini") {
                SecureField("API key", text: $settings.apiKey)
                Text(settings.apiKeySource.map { "Key loaded from \($0)" }
                     ?? "No key found. Put GEMINI_API_KEY=... in the repo's .env or ~/.config/realtime-hud/.env, or paste it here.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("Live transcription model", text: $settings.liveModel)
                TextField("Translate / summary model", text: $settings.textModel)
            }

            Section("Audio sources") {
                Toggle("Microphone (自分)", isOn: $settings.captureMic)
                Toggle("Mac audio output: Zoom / Meet / Teams (相手)", isOn: $settings.captureSystem)
                Toggle("Record automatically when a session starts (⌃⌥R records any time)", isOn: $settings.saveAudio)
                Toggle("Echo cancellation on mic (for speakers without headphones)", isOn: $settings.echoCancellation)
            }

            Section("Vocabulary (names, project and product terms; comma or newline separated)") {
                TextEditor(text: $settings.vocabulary)
                    .font(.body)
                    .frame(height: 70)
            }

            Section("Position") {
                Picker("Screen", selection: $settings.overlayScreen) {
                    Text("Built-in display (recommended)").tag("builtin")
                    ForEach(NSScreen.screens.filter { !$0.isBuiltIn }, id: \.localizedName) { screen in
                        Text(screen.localizedName).tag(screen.localizedName)
                    }
                }
                Picker("Corner", selection: $settings.overlayCorner) {
                    ForEach(OverlayCorner.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                Text("The overlay is always hidden from screen sharing and recordings, whichever screen it is on.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Overlay") {
                Toggle("English translation", isOn: $settings.showTranslation)
                Toggle("用語 (term lookups)", isOn: $settings.showTerms)
                Toggle("要約 (summary)", isOn: $settings.showSummary)
                Slider(value: $settings.transcriptHeight, in: 80...500, step: 20) {
                    Text("Transcript height \(Int(settings.transcriptHeight))")
                }
                Slider(value: $settings.summaryHeight, in: 40...400, step: 20) {
                    Text("Summary height \(Int(settings.summaryHeight))")
                }
                Slider(value: $settings.overlayOpacity, in: 0.3...1) { Text("Overall opacity \(Int(settings.overlayOpacity * 100))%") }
                Slider(value: $settings.fontSize, in: 11...22, step: 1) { Text("Font size \(Int(settings.fontSize))") }
                Slider(value: $settings.backgroundOpacity, in: 0.2...1) { Text("Background \(Int(settings.backgroundOpacity * 100))%") }
                Slider(value: $settings.summaryIntervalSeconds, in: 20...180, step: 10) {
                    Text("Summary every \(Int(settings.summaryIntervalSeconds))s")
                }
            }

            Section("Hotkeys") {
                Text("⌃⌥S  start / stop\n⌃⌥Space  edit mode (click, scroll, select text)\n⌃⌥H  show / hide overlay\n⌃⌥,  open / close this window\n⌃⌥K  clear the screen (the saved transcript keeps everything)\n⌃⌥R  start / stop recording\n⌃⌥E  explain the last minute\n⌃⌥Y  summarize now\n⌃⌥C  copy the whole transcript\nQuit: menu bar icon > Quit")
                    .font(.system(.body, design: .monospaced))
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 680)
    }

    private var engineNote: String {
        switch settings.engine {
        case .gemini:
            return "Audio is streamed to Google. Best accuracy for names and jargon. Billed per use."
        case .apple:
            return "Nothing leaves this Mac. Translation needs the Japanese and English packs in Translation Languages; terms and summary need Apple Intelligence. Applies from the next start."
        }
    }
}
