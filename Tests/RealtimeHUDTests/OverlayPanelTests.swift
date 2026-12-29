import AppKit
import Testing
@testable import RealtimeHUD

/// Visibility is copied to a local before each check: a failed `#expect(panel.isVisible)` dumps the panel, API key included.
@MainActor
struct OverlayPanelTests {
    @Test func hiddenOverlayAppearsWhenSessionStarts() async throws {
        _ = NSApplication.shared
        let session = SessionController(settings: .shared)
        let panel = OverlayPanel(session: session, settings: .shared)
        defer { panel.orderOut(nil) }
        let wasVisible = panel.isVisible
        try #require(!wasVisible)

        session.loadDemo()
        try await Task.sleep(for: .milliseconds(200))

        let isVisible = panel.isVisible
        #expect(isVisible)
    }

    @Test func overlayStaysHiddenWhileIdle() async throws {
        _ = NSApplication.shared
        let panel = OverlayPanel(session: SessionController(settings: .shared), settings: .shared)
        try await Task.sleep(for: .milliseconds(200))

        let isVisible = panel.isVisible
        #expect(!isVisible)
    }
}
