import AppKit
import Testing
@testable import PasketCore

@Suite(.serialized) @MainActor
struct HistoryPanelFocusTests {
    @Test func outsideClicksDismissEvenWhenHistoryNeverBecameKey() throws {
        let history = panel()
        let preview = panel()
        let other = panel()
        history.addChildWindow(preview, ordered: .above)
        defer { history.removeChildWindow(preview) }
        history.showing = true
        #expect(!history.isKeyWindow)
        var dismissals = 0
        try withExtendedLifetime(HistoryPanelFocus(panel: history, sourceApplication: nil) { dismissals += 1 }) {
            try click(history)
            try click(preview)
            #expect(dismissals == 0)
            try click(other)
            #expect(dismissals == 1)
            #expect(other.clicks == 1)
        }

        try click(other)
        #expect(dismissals == 1)
    }

    @Test func keyLossAndOutsideClicksRespectSheetsAndHiddenHistory() throws {
        let history = panel()
        let other = panel()
        var dismissals = 0
        func resign(_ window: NSWindow) {
            NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
        }

        try withExtendedLifetime(HistoryPanelFocus(panel: history, sourceApplication: nil) { dismissals += 1 }) {
            resign(history)
            try click(other)
            history.showing = true
            resign(other)
            history.testSheet = other
            resign(history)
            try click(other)
            #expect(dismissals == 0)
            history.testSheet = nil
            resign(history)
            #expect(dismissals == 1)
        }
    }

    private func panel() -> FocusPanel {
        _ = NSApplication.shared
        return FocusPanel(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
                          styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    }

    private func click(_ window: NSWindow) throws {
        let event = try #require(NSEvent.mouseEvent(
            with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
        NSApp.sendEvent(event)
    }
}

// Exercise the AppKit monitor without ordering windows onscreen or taking focus.
private final class FocusPanel: NSPanel {
    var showing = false
    var testSheet: NSWindow?
    var clicks = 0
    override var isVisible: Bool { showing }
    override var attachedSheet: NSWindow? { testSheet }
    override func sendEvent(_ event: NSEvent) { clicks += 1 }
}
