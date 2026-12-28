import AppKit
import Carbon.HIToolbox
import Observation

@MainActor @Observable
final class ClipboardPasteController {
    struct Target {
        let processIdentifier: pid_t
        let isActive: () -> Bool
        let isTerminated: () -> Bool
        let canRestoreFocus: () -> Bool

        var canPrepareForPaste: Bool { !isTerminated() && (isActive() || canRestoreFocus()) }

        init(application: NSRunningApplication, canRestoreFocus: @escaping () -> Bool = { false }) {
            processIdentifier = application.processIdentifier
            isActive = { application.isActive }
            isTerminated = { application.isTerminated }
            self.canRestoreFocus = canRestoreFocus
        }

        init(processIdentifier: pid_t, isActive: @escaping () -> Bool,
             isTerminated: @escaping () -> Bool, canRestoreFocus: @escaping () -> Bool = { false }) {
            self.processIdentifier = processIdentifier
            self.isActive = isActive
            self.isTerminated = isTerminated
            self.canRestoreFocus = canRestoreFocus
        }
    }

    private(set) var errorMessage: String? {
        didSet {
            toasts.show(needsPermission ? nil : errorMessage, source: .paste,
                        title: "Item Copied", style: .information)
        }
    }
    private(set) var needsPermission = false
    let toasts: PasketToastCenter
    let systemAccess: SystemAccessController
    @ObservationIgnored private var requestID = UUID()
    @ObservationIgnored private let hasAccess: () -> Bool
    @ObservationIgnored private let inputReleased: (UInt32?) -> Bool
    @ObservationIgnored private let hasKeyWindow: @MainActor () -> Bool
    @ObservationIgnored private let clipboardChangeCount: () -> Int
    @ObservationIgnored private let postPaste: (pid_t, GlobalShortcut) -> Bool
    @ObservationIgnored private let wait: () async throws -> Void

    init(toasts: PasketToastCenter? = nil,
         systemAccess: SystemAccessController? = nil,
         hasAccess: @escaping () -> Bool = { CGPreflightPostEventAccess() },
         inputReleased: @escaping (UInt32?) -> Bool = ClipboardPasteController.inputIsReleased,
         hasKeyWindow: @escaping @MainActor () -> Bool = { NSApp?.keyWindow != nil },
         clipboardChangeCount: @escaping () -> Int = { NSPasteboard.general.changeCount },
         postPaste: @escaping (pid_t, GlobalShortcut) -> Bool = ClipboardPasteController.postPasteEvent,
         wait: @escaping () async throws -> Void = { try await Task.sleep(for: .milliseconds(20)) }) {
        self.toasts = toasts ?? PasketToastCenter()
        self.systemAccess = systemAccess ?? SystemAccessController()
        self.hasAccess = hasAccess
        self.inputReleased = inputReleased
        self.hasKeyWindow = hasKeyWindow
        self.clipboardChangeCount = clipboardChangeCount
        self.postPaste = postPaste
        self.wait = wait
    }

    func cancel() { requestID = UUID() }

    func prepareForPresentation() {
        cancel()
        errorMessage = nil
        needsPermission = false
        systemAccess.dismiss(.accessibility)
    }

    @discardableResult
    func paste(to target: Target?, invocationKeyCode: UInt32? = nil,
               expectedChangeCount: Int? = nil, dismiss: () -> Void) async -> Bool {
        guard !Task.isCancelled else { return false }
        if let expectedChangeCount, clipboardChangeCount() != expectedChangeCount { return false }
        prepareForPresentation()
        guard let target, target.canPrepareForPaste else {
            errorMessage = "Item copied. Open history from the app where you want to paste, or use that app's Paste command."
            return false
        }
        guard hasAccess() else {
            needsPermission = true
            errorMessage = "Item copied. Allow Pasket in System Settings > Privacy & Security > Accessibility to paste automatically. You can also press Escape, then use the app's Paste command."
            systemAccess.present(.accessibility)
            return false
        }

        let changeCount = clipboardChangeCount()
        guard expectedChangeCount == nil || expectedChangeCount == changeCount else { return false }
        let request = UUID()
        requestID = request
        for _ in 0..<50 {
            do { try await wait() } catch { return false }
            guard !Task.isCancelled, requestID == request,
                  target.canPrepareForPaste,
                  clipboardChangeCount() == changeCount else { return false }
            guard inputReleased(invocationKeyCode) else { continue }
            guard hasAccess() else { return false }
            // Keep held Return repeats in the panel, then give AppKit time to release key focus.
            dismiss()
            requestID = request
            // The destination can stay active while our nonactivating panel owns the keyboard.
            // Give the editor one polling interval after focus returns to restore its responder.
            var focusRestored = target.isActive() && !hasKeyWindow()
            for _ in 0..<50 {
                do { try await wait() } catch { return false }
                guard !Task.isCancelled, requestID == request, target.canPrepareForPaste,
                      clipboardChangeCount() == changeCount, hasAccess(),
                      inputReleased(invocationKeyCode) else { return false }
                let ready = target.isActive() && !hasKeyWindow()
                if focusRestored && ready { return postPaste(target.processIdentifier, .defaultPaste) }
                focusRestored = ready
            }
            return false
        }
        return false
    }

    func openAccessibilitySettings() {
        _ = CGRequestPostEventAccess()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    nonisolated private static func inputIsReleased(invocationKeyCode: UInt32?) -> Bool {
        let flags = CGEventSource.flagsState(.hidSystemState)
        guard flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift]).isEmpty else {
            return false
        }
        return !CGEventSource.keyState(.hidSystemState, key: CGKeyCode(kVK_Return))
            && !CGEventSource.keyState(.hidSystemState, key: CGKeyCode(kVK_ANSI_KeypadEnter))
            && (invocationKeyCode.map { !CGEventSource.keyState(.hidSystemState, key: CGKeyCode($0)) } ?? true)
    }

    nonisolated static func makePasteEvents(for shortcut: GlobalShortcut) -> [CGEvent]? {
        guard shortcut.eventFlags == .maskCommand, let key = CGKeyCode(exactly: shortcut.keyCode),
              let source = CGEventSource(stateID: .privateState),
              let commandDown = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Command), keyDown: true),
              let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false),
              let commandUp = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Command), keyDown: false) else {
            return nil
        }
        // Some apps track Command via flagsChanged, others inspect the flags on V.
        // Build the whole sequence before posting so a failure can't leave Command down.
        let held = shortcut.eventFlags.union(CGEventFlags(rawValue: UInt64(NX_DEVICELCMDKEYMASK)))
        commandDown.flags = held
        down.flags = held
        up.flags = held
        commandUp.flags = []
        return [commandDown, down, up, commandUp]
    }

    nonisolated private static func postPasteEvent(to processIdentifier: pid_t, shortcut: GlobalShortcut) -> Bool {
        guard let events = makePasteEvents(for: shortcut) else { return false }
        // Address the original process so a concurrent app switch cannot receive this paste.
        for event in events { event.postToPid(processIdentifier) }
        return true
    }
}
