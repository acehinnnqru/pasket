import AppKit

// A nonactivating panel can remain visible without ever becoming key. Watch
// outside clicks and app switches for the lifetime of one history presentation.
@MainActor
final class HistoryPanelFocus: NSObject {
    private let panel: NSPanel
    private let sourceApplication: NSRunningApplication?
    private let onFocusLoss: () -> Void
    private var globalMonitor: Any?
    private var localMonitor: Any?

    init(panel: NSPanel, sourceApplication: NSRunningApplication?, onFocusLoss: @escaping () -> Void) {
        self.panel = panel
        self.sourceApplication = sourceApplication
        self.onFocusLoss = onFocusLoss
        super.init()

        NotificationCenter.default.addObserver(
            self, selector: #selector(panelResignedKey(_:)), name: NSWindow.didResignKeyNotification, object: panel
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(applicationActivated(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil
        )
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in
            self?.focusLost()
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: clicks) { [weak self] event in
            if let window = event.window, window !== panel, window.parent !== panel {
                self?.focusLost()
            }
            return event
        }
    }

    isolated deinit {
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
    }

    @objc private func panelResignedKey(_ notification: Notification) {
        focusLost()
    }

    @objc private func applicationActivated(_ notification: Notification) {
        // A delayed activation of the editor that opened history isn't an app switch.
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.isActive, app != .current, app != sourceApplication else { return }
        focusLost()
    }

    private func focusLost() {
        guard panel.isVisible, panel.attachedSheet == nil else { return }
        onFocusLoss()
    }
}
