import AppKit
import Carbon.HIToolbox
import Testing
@testable import PasketCore

@MainActor
struct HistoryModeShortcutTests {
    private let compact = GlobalShortcut(keyCode: UInt32(kVK_ANSI_C), modifiers: UInt32(controlKey), keyLabel: "C")
    private let full = GlobalShortcut(keyCode: UInt32(kVK_ANSI_F), modifiers: UInt32(controlKey), keyLabel: "F")

    @Test func registersOnlyOneHistoryShortcutAndRestoresAfterRecording() throws {
        let suite = "HistoryModeTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let original = GlobalShortcut.suggestedHistory
        defaults.set(try JSONEncoder().encode(original), forKey: "globalInvocationShortcut")
        defaults.set(try JSONEncoder().encode(compact), forKey: "showCompactShortcut")
        defaults.set(try JSONEncoder().encode(full), forKey: "showFullShortcut")
        var active: [UInt32: GlobalShortcut] = [:]
        var queueID: UInt32 = 0
        var invocations = 0
        var queueCount = 0
        let manager = GlobalShortcutManager(defaults: defaults, queueRegistration: { _, id in
            queueID = id
            return noErr
        }, historyRegistration: { shortcut, id in
            active[id] = shortcut
            return noErr
        }, historyUnregistration: { id in active[id] = nil })
        manager.onInvoke = { invocations += 1 }
        manager.onPasteNext = { queueCount += 1 }
        #expect(manager.setPasteNextShortcut(.defaultPaste))
        #expect(manager.setPasteQueueActive(true))
        #expect(manager.shortcut == original)
        manager.beginRecording()
        manager.cancelRecording()
        #expect(Array(active.values) == [original])
        let reserved = manager.reservedHistoryKeys(queueActive: false)
        #expect(reserved[original.displayName] == "Show Clipboard History")
        #expect(reserved[compact.displayName] == nil)
        #expect(reserved[full.displayName] == nil)
        let obsoleteID = try #require(active.keys.first)
        manager.beginRecording()
        #expect(active.isEmpty)
        manager.stageShortcut(full)
        #expect(manager.saveRecording())
        #expect(Array(active.values) == [full])
        #expect(!manager.handleHotKey(id: obsoleteID, pressed: true))
        let id = try #require(active.keys.first)
        #expect(manager.handleHotKey(id: id, pressed: true))
        #expect(manager.handleHotKey(id: id, pressed: true))
        #expect(manager.handleHotKey(id: id, pressed: false))
        #expect(invocations == 1)
        #expect(queueCount == 0)
        #expect(manager.handleHotKey(id: queueID, pressed: true))
        #expect(queueCount == 1)
        let staleQueueID = queueID
        manager.setRecordingHistoryKey(true)
        #expect(active.isEmpty)
        #expect(!manager.handleHotKey(id: staleQueueID, pressed: true))
        manager.setRecordingHistoryKey(false)
        #expect(Array(active.values) == [full])
        #expect(staleQueueID != queueID)
        let restored = GlobalShortcutManager(defaults: defaults)
        #expect(restored.shortcut == full)
        #expect(restored.setDeletionShortcut(compact))
        manager.stop()
        #expect(active.isEmpty)
    }

    @Test(arguments: [false, true])
    func fallsBackToDirectShortcutUntilExplicitlyCleared(hasFull: Bool) throws {
        let suite = "HistoryModeTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(try JSONEncoder().encode(compact), forKey: "showCompactShortcut")
        if hasFull { defaults.set(try JSONEncoder().encode(full), forKey: "showFullShortcut") }
        let manager = GlobalShortcutManager(defaults: defaults, historyRegistration: { _, _ in noErr })
        let expected = hasFull ? full : compact
        #expect(manager.hasHistoryShortcut)
        #expect(manager.shortcut == expected)
        let alias = GlobalShortcut(keyCode: expected.keyCode, modifiers: expected.modifiers, keyLabel: "Other")
        #expect(!manager.setSettingsShortcut(alias))
        #expect(!manager.setDeletionShortcut(alias))
        #expect(!manager.setPinShortcut(alias))
        #expect(!manager.setPasteNextShortcut(alias))
        manager.beginRecording()
        for reserved in [GlobalShortcut.defaultPin, .defaultSettings] {
            manager.stageShortcut(reserved)
            #expect(!manager.saveRecording())
        }
        manager.stageShortcut(nil)
        manager.cancelRecording()
        #expect(GlobalShortcutManager(defaults: defaults).shortcut == expected)
        manager.beginRecording()
        manager.stageShortcut(nil)
        #expect(manager.saveRecording())
        let restored = GlobalShortcutManager(defaults: defaults)
        #expect(!restored.hasHistoryShortcut)
        #expect(restored.shortcut == nil)
        #expect(restored.setDeletionShortcut(compact))
        #expect(restored.setPinShortcut(full))
    }

    @Test func overridingImportedHistoryShortcutDoesNotRestoreLegacyBindings() throws {
        let suite = "HistoryModeTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(try JSONEncoder().encode(compact), forKey: "showCompactShortcut")
        defaults.set(try JSONEncoder().encode(full), forKey: "showFullShortcut")
        var active: GlobalShortcut?
        let manager = GlobalShortcutManager(defaults: defaults, historyRegistration: { candidate, _ in
            active = candidate
            return noErr
        }, historyUnregistration: { _ in active = nil })
        manager.beginRecording(.deleteSelectedItem)
        manager.stageShortcut(full)
        #expect(manager.recordingConflict == .showHistory)
        #expect(!manager.saveRecording())
        #expect(manager.shortcut == full)
        #expect(manager.saveRecording(overriding: .showHistory))
        #expect(manager.shortcut == nil)
        #expect(active == nil)
        let restored = GlobalShortcutManager(defaults: defaults)
        #expect(restored.shortcut == nil)
        #expect(restored.deletionShortcut == full)
        #expect(restored.setPinShortcut(compact))

        manager.beginRecording(.showHistory)
        manager.stageShortcut(full)
        #expect(manager.recordingConflict == .deleteSelectedItem)
        #expect(manager.saveRecording(overriding: .deleteSelectedItem))
        #expect(active == full)
        #expect(manager.deletionShortcut == nil)
        #expect(GlobalShortcutManager(defaults: defaults).shortcut == full)
    }

    @Test func rejectedRegistrationKeepsTheSavedCombinationAndRecoversOnCancel() throws {
        let suite = "HistoryModeTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var active: GlobalShortcut?
        let manager = GlobalShortcutManager(defaults: defaults, historyRegistration: { candidate, _ in
            if candidate != compact { return OSStatus(eventHotKeyExistsErr) }
            active = candidate
            return noErr
        }, historyUnregistration: { _ in active = nil })
        manager.beginRecording(.showHistory)
        manager.stageShortcut(compact)
        #expect(manager.saveRecording())
        manager.beginRecording(.showHistory)
        manager.stageShortcut(full)
        #expect(!manager.saveRecording())
        #expect(active == nil)
        #expect(manager.pendingShortcut == full)
        #expect(manager.errorMessage?.contains("Show Clipboard History") == true)
        #expect(manager.recordingConflict == nil)
        manager.stageShortcut(.defaultPin)
        #expect(manager.recordingConflict == .pin)
        #expect(!manager.saveRecording(overriding: .pin))
        #expect(manager.pendingShortcut == .defaultPin)
        #expect(manager.pinShortcut == .defaultPin)
        let restored = GlobalShortcutManager(defaults: defaults)
        #expect(restored.pinShortcut == .defaultPin)
        #expect(restored.shortcut == compact)
        manager.cancelRecording()
        #expect(active == compact)
    }
}
