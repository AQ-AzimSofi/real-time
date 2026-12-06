import AppKit
import SwiftUI

/// Borderless HUD pinned to the top-left corner: above other windows and full-screen apps, on every Space,
/// excluded from screen sharing, and click-through until edit mode is toggled on.
final class OverlayPanel: NSPanel {
    private let state: OverlayState
    private static let size = NSSize(width: 480, height: 640)

    init(session: SessionController, settings: AppSettings) {
        state = OverlayState()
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
        pinTopLeft()
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.pinTopLeft() }
    }

    override var canBecomeKey: Bool { state.interactive }

    func pinTopLeft() {
        guard let screen = NSScreen.main else { return }
        let visible = screen.visibleFrame
        let origin = NSPoint(x: visible.minX + 12, y: visible.maxY - Self.size.height - 8)
        setFrame(NSRect(origin: origin, size: Self.size), display: true)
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
            return
        }
        orderFrontRegardless()
    }
}
