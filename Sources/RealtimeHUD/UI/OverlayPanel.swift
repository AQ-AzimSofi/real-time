import AppKit
import Combine
import SwiftUI

/// Borderless HUD pinned to a corner of the chosen screen (the built-in display by default): above other windows
/// and full-screen apps, on every Space, excluded from screen sharing, and click-through until edit mode is on.
final class OverlayPanel: NSPanel {
    private let state: OverlayState
    private let settings: AppSettings
    private var subscriptions: Set<AnyCancellable> = []
    private static let size = NSSize(width: 480, height: 640)

    init(session: SessionController, settings: AppSettings) {
        state = OverlayState()
        self.settings = settings
        super.init(
            contentRect: NSRect(origin: .zero, size: Self.size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        sharingType = .none
        ignoresMouseEvents = true
        isMovableByWindowBackground = true
        hidesOnDeactivate = false

        let root = OverlayView(session: session, settings: settings, state: state)
        contentView = NSHostingView(rootView: root)
        pin()
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.pin() }
        settings.$overlayScreen.combineLatest(settings.$overlayCorner)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.pin() }
            .store(in: &subscriptions)
        session.$isRunning
            .removeDuplicates()
            .filter { $0 }
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.show(reason: "session started") }
            .store(in: &subscriptions)
    }

    override var canBecomeKey: Bool { state.interactive }

    /// The chosen screen if connected, else the built-in display, else the primary screen (lid closed).
    var targetScreen: NSScreen? {
        let screens = NSScreen.screens
        let named = screens.first { $0.localizedName == settings.overlayScreen }
        return named ?? screens.first(where: \.isBuiltIn) ?? screens.first
    }

    func pin() {
        guard let screen = targetScreen else { return }
        let visible = screen.visibleFrame
        let corner = settings.overlayCorner
        let x = corner.isLeft ? visible.minX + 12 : visible.maxX - Self.size.width - 12
        let y = corner.isTop ? visible.maxY - Self.size.height - 8 : visible.minY + 8
        state.corner = corner
        setFrame(NSRect(origin: NSPoint(x: x, y: y), size: Self.size), display: true)
    }

    func toggleInteractive() {
        state.interactive.toggle()
        ignoresMouseEvents = !state.interactive
        guard state.interactive else { return }
        makeKeyAndOrderFront(nil)
    }

    func setPreview(_ enabled: Bool) {
        state.previewing = enabled
        guard enabled else { return }
        orderFrontRegardless()
    }

    func toggleVisible() {
        if isVisible {
            orderOut(nil)
            DebugLog.write("overlay hidden: toggled")
            return
        }
        show(reason: "toggled")
    }

    private func show(reason: String) {
        pin()
        orderFrontRegardless()
        DebugLog.write("overlay shown: \(reason)")
    }
}

extension NSScreen {
    var isBuiltIn: Bool {
        guard let number = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
        return CGDisplayIsBuiltin(CGDirectDisplayID(number.uint32Value)) != 0
    }
}
