import AppKit
import Carbon.HIToolbox
import Observation

nonisolated struct GlobalShortcut: Codable, Equatable, Sendable {
    let keyCode: UInt32
    let modifiers: UInt32
    let keyLabel: String

    static let suggestedHistory = GlobalShortcut(
        keyCode: UInt32(kVK_ANSI_V),
        modifiers: UInt32(cmdKey | shiftKey),
        keyLabel: "V"
    )

    static let defaultSettings = GlobalShortcut(
        keyCode: UInt32(kVK_ANSI_Comma),
        modifiers: UInt32(cmdKey),
        keyLabel: ","
    )

    static let defaultPin = GlobalShortcut(keyCode: UInt32(kVK_ANSI_P), modifiers: UInt32(optionKey), keyLabel: "P")
    static let defaultPaste = GlobalShortcut(keyCode: UInt32(kVK_ANSI_V), modifiers: UInt32(cmdKey), keyLabel: "V")

    var eventFlags: CGEventFlags {
        var flags: CGEventFlags = []
        if modifiers & UInt32(cmdKey) != 0 { flags.insert(.maskCommand) }
        if modifiers & UInt32(controlKey) != 0 { flags.insert(.maskControl) }
        if modifiers & UInt32(optionKey) != 0 { flags.insert(.maskAlternate) }
        if modifiers & UInt32(shiftKey) != 0 { flags.insert(.maskShift) }
        return flags
    }

    var displayName: String {
        var result = ""
        if modifiers & UInt32(controlKey) != 0 { result += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { result += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { result += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { result += "⌘" }
        return result + keyLabel
    }

    func matches(_ event: NSEvent) -> Bool {
        guard let candidate = Self.from(event) else { return false }
        return hasSameKeys(as: candidate)
    }

    func hasSameKeys(as other: GlobalShortcut) -> Bool {
        keyCode == other.keyCode && modifiers == other.modifiers
    }

    static func from(_ event: NSEvent) -> GlobalShortcut? {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard !flags.intersection([.command, .control, .option]).isEmpty else { return nil }

        let specialKeys: [Int: String] = [
            kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥",
            kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
            kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
            kVK_Home: "Home", kVK_End: "End", kVK_PageUp: "Page Up", kVK_PageDown: "Page Down",
            kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4",
            kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8",
            kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12"
        ]
        let label: String
        if let special = specialKeys[Int(event.keyCode)] {
            label = special
        } else if let characters = event.charactersIgnoringModifiers,
                  !characters.isEmpty,
                  !characters.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
            label = characters.uppercased()
        } else {
            return nil
        }

        var modifiers: UInt32 = 0
        if flags.contains(.control) { modifiers |= UInt32(controlKey) }
        if flags.contains(.option) { modifiers |= UInt32(optionKey) }
        if flags.contains(.shift) { modifiers |= UInt32(shiftKey) }
        if flags.contains(.command) { modifiers |= UInt32(cmdKey) }
        return GlobalShortcut(keyCode: UInt32(event.keyCode), modifiers: modifiers, keyLabel: label)
    }
}

@MainActor @Observable
final class GlobalShortcutManager {
    // Raw values are the existing preferences keys. Load in this order so older
    // bindings take precedence over the Open Settings and Pin defaults.
    enum RecordingAction: String, CaseIterable {
        case showHistory = "globalInvocationShortcut"
        case showCompact = "showCompactShortcut"
        case showFull = "showFullShortcut"
        case deleteSelectedItem = "deleteSelectedItemShortcut"
        case openSettings = "openSettingsShortcut"
        case pasteNext = "pasteNextShortcut"
        case pin = "pinShortcut"

        var title: String {
            switch self {
            case .showHistory: "Show Clipboard History"
            case .showCompact: "Show Compact"
            case .showFull: "Show Full"
            case .openSettings: "Open Settings"
            case .pin: "Pin"
            case .deleteSelectedItem: "Delete Selected Item"
            case .pasteNext: "Paste Next"
            }
        }

        var defaultShortcut: GlobalShortcut? {
            switch self {
            case .openSettings: .defaultSettings
            case .pin: .defaultPin
            case .showHistory, .showCompact, .showFull, .deleteSelectedItem, .pasteNext: nil
            }
        }
    }

    // The first binding follows the preference. Direct bindings never change it.
    private static let historyBindings: [(action: RecordingAction, mode: HistoryPanelMode?)] = [
        (.showHistory, nil), (.showCompact, .compact), (.showFull, .full)
    ]

    private var bindings: [RecordingAction: GlobalShortcut] = [:]
    var shortcut: GlobalShortcut? { bindings[.showHistory] }
    var compactShortcut: GlobalShortcut? { bindings[.showCompact] }
    var fullShortcut: GlobalShortcut? { bindings[.showFull] }
    var deletionShortcut: GlobalShortcut? { bindings[.deleteSelectedItem] }
    var settingsShortcut: GlobalShortcut? { bindings[.openSettings] }
    var pinShortcut: GlobalShortcut? { bindings[.pin] }
    var pasteNextShortcut: GlobalShortcut? { bindings[.pasteNext] }
    var hasHistoryShortcut: Bool { Self.historyBindings.contains { bindings[$0.action] != nil } }

    func shortcut(for action: RecordingAction) -> GlobalShortcut? { bindings[action] }

    private func conflictingAction(for candidate: GlobalShortcut?, excluding action: RecordingAction) -> RecordingAction? {
        guard let candidate else { return nil }
        return bindings.first { $0.key != action && $0.value.hasSameKeys(as: candidate) }?.key
    }

    var vimModeEnabled: Bool {
        didSet { defaults.set(vimModeEnabled, forKey: Self.vimModeKey) }
    }
    private(set) var historyKeymap: HistoryKeymap
    private var recordingHistoryKey = false
    private(set) var errorMessage: String?
    private(set) var isRecording = false
    private(set) var recordingAction: RecordingAction = .showHistory
    private(set) var pendingShortcut: GlobalShortcut?
    private(set) var isClearingShortcut = false
    private(set) var isConfiguringPasteQueue = false
    var canSaveRecording: Bool { pendingShortcut != nil || isClearingShortcut }
    var recordingConflict: RecordingAction? {
        conflictingAction(for: pendingShortcut, excluding: recordingAction)
    }
    var onInvoke: ((HistoryPanelMode?) -> Void)?
    var onPasteNext: (() -> Void)?

    private struct HistoryRegistration {
        let id: UInt32
        let hotKey: EventHotKeyRef?
    }
    @ObservationIgnored private var historyRegistrations: [RecordingAction: HistoryRegistration] = [:]
    @ObservationIgnored private let historyRegistration: ((GlobalShortcut, UInt32) -> OSStatus)?
    @ObservationIgnored private let historyUnregistration: ((UInt32) -> Void)?
    @ObservationIgnored private var pasteNextHotKey: EventHotKeyRef?
    @ObservationIgnored private var activePasteNextID: UInt32 = 0
    @ObservationIgnored private var registeredPasteNextShortcut: GlobalShortcut?
    @ObservationIgnored private let queueRegistration: ((GlobalShortcut, UInt32) -> OSStatus)?
    @ObservationIgnored private let queueUnregistration: (() -> Void)?
    @ObservationIgnored private var pasteQueueIsActive = false
    @ObservationIgnored private var pasteQueueIsSuspended = false
    @ObservationIgnored private var pressedIDs: Set<UInt32> = []
    @ObservationIgnored private var handler: EventHandlerRef?
    @ObservationIgnored private var nextID: UInt32 = 1
    @ObservationIgnored private let defaults: UserDefaults
    private static let vimModeKey = "historyVimModeEnabled"
    private static let historyKeymapKey = "historyVimKeymap"
    private static let signature: OSType = 0x50534B54

    init(defaults: UserDefaults = .standard,
         queueRegistration: ((GlobalShortcut, UInt32) -> OSStatus)? = nil,
         queueUnregistration: (() -> Void)? = nil,
         historyRegistration: ((GlobalShortcut, UInt32) -> OSStatus)? = nil,
         historyUnregistration: ((UInt32) -> Void)? = nil) {
        self.defaults = defaults
        self.historyRegistration = historyRegistration
        self.historyUnregistration = historyUnregistration
        vimModeEnabled = defaults.bool(forKey: Self.vimModeKey)
        historyKeymap = HistoryKeymap(saved: defaults.dictionary(forKey: Self.historyKeymapKey) as? [String: String] ?? [:])
        self.queueRegistration = queueRegistration
        self.queueUnregistration = queueUnregistration
        for action in RecordingAction.allCases {
            let saved: GlobalShortcut?
            if let data = defaults.data(forKey: action.rawValue) {
                saved = (try? JSONDecoder().decode(GlobalShortcut.self, from: data)) ?? action.defaultShortcut
            } else {
                // A stored false means the user explicitly cleared the default.
                saved = defaults.object(forKey: action.rawValue) == nil ? action.defaultShortcut : nil
            }
            if let saved, conflictingAction(for: saved, excluding: action) == nil {
                bindings[action] = saved
            }
        }
    }

    func start() {
        guard handler == nil else { return }
        var eventTypes = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
        ]
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                var identifier = EventHotKeyID()
                let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &identifier)
                guard status == noErr else { return status }
                return MainActor.assumeIsolated {
                    let manager = Unmanaged<GlobalShortcutManager>.fromOpaque(context).takeUnretainedValue()
                    guard identifier.signature == GlobalShortcutManager.signature,
                          !manager.isRecording else { return OSStatus(eventNotHandledErr) }
                    return manager.handleHotKey(id: identifier.id, pressed: GetEventKind(event) == UInt32(kEventHotKeyPressed))
                        ? noErr : OSStatus(eventNotHandledErr)
                }
            },
            2,
            &eventTypes,
            Unmanaged.passUnretained(self).toOpaque(),
            &handler
        )
        guard status == noErr else {
            errorMessage = "Could not start global shortcuts (status \(status)). Relaunch Pasket to try again."
            return
        }
        restoreRegistration()
    }

    func stop() {
        unregisterHistoryShortcuts()
        unregisterPasteNext()
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }

    @discardableResult
    func handleHotKey(id: UInt32, pressed: Bool) -> Bool {
        guard !isRecording, !recordingHistoryKey, id != 0 else { return false }
        let binding = Self.historyBindings.first { historyRegistrations[$0.action]?.id == id }
        guard binding != nil || id == activePasteNextID else { return false }
        if !pressed { pressedIDs.remove(id); return true }
        guard pressedIDs.insert(id).inserted else { return true }
        if let binding { onInvoke?(binding.mode) } else { onPasteNext?() }
        return true
    }

    func saveHistoryKeymap(_ draft: HistoryKeymap) {
        historyKeymap = draft
        if draft.overrides.isEmpty { defaults.removeObject(forKey: Self.historyKeymapKey) }
        else { defaults.set(draft.overrides, forKey: Self.historyKeymapKey) }
    }

    // Let the editor see a registered shortcut and report its owner without invoking it.
    func setRecordingHistoryKey(_ recording: Bool) {
        guard recordingHistoryKey != recording else { return }
        recordingHistoryKey = recording
        if recording {
            unregisterHistoryShortcuts()
            unregisterPasteNext()
        } else if !isRecording {
            restoreRegistration()
        }
    }

    func beginRecording(_ action: RecordingAction = .showHistory) {
        unregisterHistoryShortcuts()
        unregisterPasteNext()
        errorMessage = nil
        pendingShortcut = nil
        isClearingShortcut = false
        recordingAction = action
        isConfiguringPasteQueue = false
        isRecording = true
    }

    func beginPasteQueueSetup() {
        beginRecording(.pasteNext)
        isConfiguringPasteQueue = true
    }

    func record(_ event: NSEvent) {
        guard isRecording, !event.isARepeat else { return }
        if event.keyCode == UInt16(kVK_Escape) {
            cancelRecording()
            return
        }
        guard let candidate = GlobalShortcut.from(event) else {
            pendingShortcut = nil
            isClearingShortcut = false
            errorMessage = "Include Command, Control, or Option with another key."
            return
        }
        stageShortcut(candidate)
    }

    func stageShortcut(_ candidate: GlobalShortcut?) {
        guard isRecording else { return }
        pendingShortcut = candidate
        isClearingShortcut = candidate == nil
        errorMessage = nil
    }

    @discardableResult
    func saveRecording(overriding owner: RecordingAction? = nil) -> Bool {
        guard isRecording, canSaveRecording, !isConfiguringPasteQueue || pendingShortcut != nil else { return false }
        guard assign(pendingShortcut, to: recordingAction, overriding: owner) else { return false }
        finishRecording()
        return true
    }

    func cancelRecording() {
        guard isRecording else { return }
        finishRecording()
    }

    private func finishRecording() {
        isRecording = false
        pendingShortcut = nil
        isClearingShortcut = false
        isConfiguringPasteQueue = false
        errorMessage = nil
        restoreRegistration()
    }

    private func restoreRegistration() {
        guard !isRecording, !recordingHistoryKey else { return }
        if handler != nil || historyRegistration != nil {
            for binding in Self.historyBindings {
                if let shortcut = bindings[binding.action] {
                    _ = registerHistoryShortcut(shortcut, for: binding.action)
                }
            }
        }
        if handler != nil || queueRegistration != nil, pasteQueueIsActive, !pasteQueueIsSuspended,
           let pasteNextShortcut {
            _ = registerPasteNext(pasteNextShortcut)
        }
    }

    @discardableResult
    func setDeletionShortcut(_ candidate: GlobalShortcut?) -> Bool {
        assign(candidate, to: .deleteSelectedItem)
    }

    @discardableResult
    func setSettingsShortcut(_ candidate: GlobalShortcut?) -> Bool {
        assign(candidate, to: .openSettings)
    }

    @discardableResult
    func setPinShortcut(_ candidate: GlobalShortcut?) -> Bool {
        assign(candidate, to: .pin)
    }

    @discardableResult
    func setPasteNextShortcut(_ candidate: GlobalShortcut?) -> Bool {
        assign(candidate, to: .pasteNext)
    }

    private func assign(_ candidate: GlobalShortcut?, to action: RecordingAction,
                        overriding owner: RecordingAction? = nil) -> Bool {
        // Only displace the action the user saw in the recording dialog.
        let conflict = conflictingAction(for: candidate, excluding: action)
        guard conflict == owner else {
            if let conflict {
                errorMessage = "\(action.title) conflicts with \(conflict.title). Choose another combination."
            }
            return false
        }

        // Recording releases all hot keys. Check registration before changing
        // either binding so a failed attempt can be retried or cancelled.
        if let candidate {
            switch action {
            case .showHistory, .showCompact, .showFull:
                guard registerHistoryShortcut(candidate, for: action) else { return false }
            case .pasteNext:
                if pasteQueueIsActive && !pasteQueueIsSuspended {
                    guard registerPasteNext(candidate) else { return false }
                } else if isConfiguringPasteQueue && !pasteQueueIsActive {
                    guard registerPasteNext(candidate) else { return false }
                    unregisterPasteNext()
                }
            case .openSettings, .pin, .deleteSelectedItem:
                break
            }
        }

        if let owner { store(nil, for: owner) }
        store(candidate, for: action)
        errorMessage = nil
        return true
    }

    private func store(_ shortcut: GlobalShortcut?, for action: RecordingAction) {
        if action == .pasteNext && shortcut == nil { unregisterPasteNext() }
        bindings[action] = shortcut
        if let shortcut, let data = try? JSONEncoder().encode(shortcut) {
            defaults.set(data, forKey: action.rawValue)
        } else if action.defaultShortcut != nil {
            defaults.set(false, forKey: action.rawValue)
        } else {
            defaults.removeObject(forKey: action.rawValue)
        }
    }

    @discardableResult
    func setPasteQueueActive(_ active: Bool) -> Bool {
        pasteQueueIsActive = active
        if !active { unregisterPasteNext(); return true }
        guard !isRecording, !recordingHistoryKey, !pasteQueueIsSuspended, let pasteNextShortcut else { return true }
        return registerPasteNext(pasteNextShortcut)
    }

    func suspendPasteQueueShortcut() {
        pasteQueueIsSuspended = true
        unregisterPasteNext()
    }

    @discardableResult
    func resumePasteQueueShortcut() -> Bool {
        pasteQueueIsSuspended = false
        guard pasteQueueIsActive, !isRecording, !recordingHistoryKey, let pasteNextShortcut else { return true }
        return registerPasteNext(pasteNextShortcut)
    }

    private func registerPasteNext(_ candidate: GlobalShortcut) -> Bool {
        guard handler != nil || queueRegistration != nil else {
            errorMessage = "Global shortcuts are unavailable. Relaunch Pasket to try again."
            return false
        }
        if registeredPasteNextShortcut?.hasSameKeys(as: candidate) == true { return true }
        var replacement: EventHotKeyRef?
        let identifier = EventHotKeyID(signature: Self.signature, id: nextID)
        nextID &+= 1
        let status: OSStatus
        if let queueRegistration { status = queueRegistration(candidate, identifier.id) }
        else {
            status = RegisterEventHotKey(candidate.keyCode, candidate.modifiers, identifier,
                                         GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &replacement)
        }
        guard status == noErr, queueRegistration != nil || replacement != nil else {
            errorMessage = "Paste Next could not be registered. It may already be in use (status \(status)). Choose another combination."
            return false
        }
        unregisterPasteNext()
        pasteNextHotKey = replacement
        registeredPasteNextShortcut = candidate
        activePasteNextID = identifier.id
        return true
    }

    private func registerHistoryShortcut(_ candidate: GlobalShortcut, for action: RecordingAction) -> Bool {
        guard handler != nil || historyRegistration != nil else {
            errorMessage = "Global shortcuts are unavailable. Relaunch Pasket to try again."
            return false
        }
        // Recording unregisters all keys. The confirmed action may already have been
        // registered successfully when the remaining shortcuts are restored.
        if historyRegistrations[action] != nil { return true }
        let identifier = EventHotKeyID(signature: Self.signature, id: nextID)
        nextID &+= 1
        var hotKey: EventHotKeyRef?
        let status: OSStatus
        if let historyRegistration {
            status = historyRegistration(candidate, identifier.id)
        } else {
            status = RegisterEventHotKey(candidate.keyCode, candidate.modifiers, identifier,
                                         GetApplicationEventTarget(), 0, &hotKey)
        }
        guard status == noErr, historyRegistration != nil || hotKey != nil else {
            errorMessage = "\(action.title) could not be registered. It may already be in use (status \(status)). Choose another combination."
            return false
        }
        historyRegistrations[action] = HistoryRegistration(id: identifier.id, hotKey: hotKey)
        return true
    }

    private func unregisterHistoryShortcuts() {
        for registration in historyRegistrations.values {
            if let hotKey = registration.hotKey { UnregisterEventHotKey(hotKey) }
            historyUnregistration?(registration.id)
            pressedIDs.remove(registration.id)
        }
        historyRegistrations.removeAll()
    }

    private func unregisterPasteNext() {
        if registeredPasteNextShortcut != nil { queueUnregistration?() }
        if let pasteNextHotKey { UnregisterEventHotKey(pasteNextHotKey) }
        pasteNextHotKey = nil
        registeredPasteNextShortcut = nil
        pressedIDs.remove(activePasteNextID)
        activePasteNextID = 0
    }
}
