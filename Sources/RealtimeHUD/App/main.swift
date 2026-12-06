import AppKit
import Carbon.HIToolbox
import ServiceManagement
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let settings = AppSettings.shared
    private lazy var session = SessionController(settings: settings)
    private var overlay: OverlayPanel?
    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?
    private let hotKeys = HotKeys()
    private var startItem: NSMenuItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let panel = OverlayPanel(session: session, settings: settings)
        panel.orderFrontRegardless()
        if CommandLine.arguments.contains("--demo") {
            session.loadDemo()
            panel.sharingType = .readOnly
        }
        overlay = panel

        setUpStatusItem()
        setUpEditMenu()
        hotKeys.register(keyCode: kVK_ANSI_S) { [weak self] in self?.toggleSession() }
        hotKeys.register(keyCode: kVK_Space) { [weak self] in self?.overlay?.toggleInteractive() }
        hotKeys.register(keyCode: kVK_ANSI_H) { [weak self] in self?.overlay?.toggleVisible() }
        hotKeys.register(keyCode: kVK_ANSI_Comma) { [weak self] in self?.toggleSettings() }
        hotKeys.register(keyCode: kVK_ANSI_K) { [weak self] in self?.clearScreen() }
        hotKeys.register(keyCode: kVK_ANSI_R) { [weak self] in self?.toggleRecording() }
        hotKeys.register(keyCode: kVK_ANSI_E) { [weak self] in self?.explainRecent() }
        hotKeys.register(keyCode: kVK_ANSI_Y) { [weak self] in self?.summarizeNow() }
        hotKeys.register(keyCode: kVK_ANSI_C) { [weak self] in self?.copyTranscript() }
        recoverCrashedRecordings()

        if CommandLine.arguments.contains("--autostart") { toggleSession() }
        if settings.engine == .gemini && settings.apiKey.isEmpty && !CommandLine.arguments.contains("--demo") { openSettings() }
    }

    /// Quitting waits for the session to stop so audio files are finalized and the summary is written.
    /// Blocking the main thread here would deadlock, because stopping runs on the main actor.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard session.isRunning else { return .terminateNow }
        Task {
            await session.stop()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    private func setUpStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "captions.bubble", accessibilityDescription: "Realtime HUD")
        let menu = NSMenu()
        let start = NSMenuItem(title: "Start (⌃⌥S)", action: #selector(toggleSession), keyEquivalent: "")
        menu.addItem(start)
        menu.addItem(NSMenuItem(title: "Edit overlay (⌃⌥Space)", action: #selector(toggleInteractive), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Show / hide overlay (⌃⌥H)", action: #selector(toggleOverlay), keyEquivalent: ""))
        menu.addItem(.separator())
        for engine in Engine.allCases {
            let engineItem = NSMenuItem(title: engine.label, action: #selector(selectEngine(_:)), keyEquivalent: "")
            engineItem.representedObject = engine.rawValue
            engineItem.state = settings.engine == engine ? .on : .off
            menu.addItem(engineItem)
        }
        menu.addItem(.separator())
        let login = NSMenuItem(title: "Launch at login", action: #selector(toggleLaunchAtLogin(_:)), keyEquivalent: "")
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(NSMenuItem(title: "Start / stop recording (⌃⌥R)", action: #selector(toggleRecording), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Explain the last minute (⌃⌥E)", action: #selector(explainRecent), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Summarize now (⌃⌥Y)", action: #selector(summarizeNow), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Copy transcript (⌃⌥C)", action: #selector(copyTranscript), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Clear screen (⌃⌥K)", action: #selector(clearScreen), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Open current transcript", action: #selector(openCurrentTranscript), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Open transcripts folder", action: #selector(openTranscripts), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Settings… (⌃⌥,)", action: #selector(openSettings), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        menu.items.forEach { $0.target = $0.action == #selector(NSApplication.terminate(_:)) ? nil : self }
        item.menu = menu
        statusItem = item
        startItem = start
    }

    /// Menu-bar-only apps have no main menu by default, so ⌘V/⌘C/⌘A never reach text fields without this.
    private func setUpEditMenu() {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let editItem = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        editItem.submenu = edit
        let main = NSMenu()
        main.addItem(NSMenuItem(title: "Realtime HUD", action: nil, keyEquivalent: ""))
        main.addItem(editItem)
        NSApp.mainMenu = main
    }

    @objc private func toggleSession() {
        session.toggle()
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            startItem?.title = session.isRunning ? "Stop (⌃⌥S)" : "Start (⌃⌥S)"
            statusItem?.button?.image = NSImage(
                systemSymbolName: session.isRunning ? "captions.bubble.fill" : "captions.bubble",
                accessibilityDescription: "Realtime HUD"
            )
        }
    }

    /// Switching while a session runs restarts it so the new engine takes effect immediately.
    @objc private func selectEngine(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let engine = Engine(rawValue: raw) else { return }
        settings.engine = engine
        sender.menu?.items.forEach { item in
            guard let value = item.representedObject as? String else { return }
            item.state = value == raw ? .on : .off
        }
        guard session.isRunning else { return }
        Task {
            await session.stop()
            await session.start()
        }
    }

    @objc private func toggleLaunchAtLogin(_ sender: NSMenuItem) {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled {
                try service.unregister()
            } else {
                try service.register()
            }
        } catch {
            DebugLog.write("launch at login: \(error.localizedDescription)")
        }
        sender.state = service.status == .enabled ? .on : .off
    }

    @objc private func toggleInteractive() {
        overlay?.toggleInteractive()
    }

    @objc private func toggleOverlay() {
        overlay?.toggleVisible()
    }

    @objc private func copyTranscript() {
        guard let text = session.transcriptForClipboard() else {
            session.announce("Nothing to copy yet")
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        let lines = text.split(whereSeparator: \.isNewline).filter { $0.hasPrefix("- [") }.count
        session.announce("Copied transcript to clipboard (\(lines) lines)")
    }

    @objc private func explainRecent() {
        Task { await session.explainRecent() }
    }

    @objc private func summarizeNow() {
        Task { await session.summarizeNow() }
    }

    @objc private func toggleRecording() {
        Task { await session.toggleRecording() }
    }

    private func recoverCrashedRecordings() {
        let launchedAt = Date()
        Task {
            let recovered = await MeetingRecording.recoverLeftovers(in: TranscriptLog.directory, createdBefore: launchedAt)
            guard !recovered.isEmpty else { return }
            session.announce("Recovered \(recovered.count) unfinished recording(s): \(recovered.map(\.lastPathComponent).joined(separator: ", "))")
        }
    }

    @objc private func clearScreen() {
        session.clearScreen()
    }

    @objc private func openCurrentTranscript() {
        guard let url = session.logURL else {
            openTranscripts()
            return
        }
        NSWorkspace.shared.open(url)
    }

    @objc private func openTranscripts() {
        let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("RealtimeHUD", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }

    /// The hotkey closes the window when it is already in front, so one shortcut opens and dismisses it.
    private func toggleSettings() {
        if let window = settingsWindow, window.isVisible, window.isKeyWindow {
            window.close()
            return
        }
        openSettings()
    }

    @objc private func openSettings() {
        if settingsWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(settings: settings, pack: TranslationPackState())))
            window.title = "Realtime HUD Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.level = .floating
            window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            window.delegate = self
            settingsWindow = window
        }
        NSApp.activate()
        placeBesideOverlay(settingsWindow)
        settingsWindow?.makeKeyAndOrderFront(nil)
        overlay?.setPreview(true)
    }

    /// Opens Settings to the right of the HUD so the preview in the top-left corner stays visible.
    private func placeBesideOverlay(_ window: NSWindow?) {
        guard let window, let screen = overlay?.targetScreen else { return }
        let visible = screen.visibleFrame
        let onLeft = settings.overlayCorner.isLeft
        let x = onLeft ? min(visible.minX + 520, visible.maxX - window.frame.width) : max(visible.minX, visible.maxX - 520 - window.frame.width)
        window.setFrameTopLeftPoint(NSPoint(x: x, y: visible.maxY - 8))
    }

    func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) === settingsWindow else { return }
        overlay?.setPreview(false)
    }
}

if let index = CommandLine.arguments.firstIndex(of: "--snapshot"), CommandLine.arguments.count > index + 1 {
    let lines = CommandLine.arguments.firstIndex(of: "--lines").flatMap { Int(CommandLine.arguments[$0 + 1]) } ?? 0
    _ = NSApplication.shared
    MainActor.assumeIsolated { TestHarness.snapshot(to: CommandLine.arguments[index + 1], extraLines: lines, preview: CommandLine.arguments.contains("--preview")) }
} else if CommandLine.arguments.contains("--explain") {
    let engine = CommandLine.arguments.firstIndex(of: "--engine").flatMap { Engine(rawValue: CommandLine.arguments[$0 + 1]) } ?? .gemini
    MainActor.assumeIsolated { TestHarness.explainSample(engine: engine) }
} else if CommandLine.arguments.contains("--test") {
    TestHarness.run(arguments: CommandLine.arguments)
} else {
    let app = NSApplication.shared
    let delegate = MainActor.assumeIsolated { AppDelegate() }
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
