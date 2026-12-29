import AppKit
import Carbon.HIToolbox
import Testing
@testable import PasketCore

@MainActor
struct HistoryModeShortcutTests {
    private let compact = GlobalShortcut(keyCode: UInt32(kVK_ANSI_C), modifiers: UInt32(controlKey), keyLabel: "C")
    private let full = GlobalShortcut(keyCode: UInt32(kVK_ANSI_F), modifiers: UInt32(controlKey), keyLabel: "F")

    @Test func routesEachBindingOnceAndRestoresAfterRecording() throws {
        let suite = "HistoryModeTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let original = GlobalShortcut.suggestedHistory
        defaults.set(try JSONEncoder().encode(original), forKey: "globalInvocationShortcut")
        var active: [UInt32: GlobalShortcut] = [:]
        var queueID: UInt32 = 0
        var invocations: [HistoryPanelMode?] = []
        var queueCount = 0
        let manager = GlobalShortcutManager(defaults: defaults, queueRegistration: { _, id in
            queueID = id
            return noErr
        }, historyRegistration: { shortcut, id in
            active[id] = shortcut
            return noErr
        }, historyUnregistration: { id in active[id] = nil })
        manager.onInvoke = { invocations.append($0) }
        manager.onPasteNext = { queueCount += 1 }
        #expect(manager.setPasteNextShortcut(.defaultPaste))
        #expect(manager.setPasteQueueActive(true))
        #expect(manager.shortcut == original)
        #expect(manager.compactShortcut == nil)
        #expect(manager.fullShortcut == nil)
        manager.beginRecording(.showCompact)
        manager.stageShortcut(compact)
        #expect(manager.saveRecording())
        let obsoleteIDs = Array(active.keys)
        #expect(obsoleteIDs.count == 2)
        manager.beginRecording(.showFull)
        #expect(active.isEmpty)
        manager.stageShortcut(full)
        #expect(manager.saveRecording())
        #expect(active.count == 3)
        for id in obsoleteIDs { #expect(!manager.handleHotKey(id: id, pressed: true)) }
        for key in [original, compact, full] {
            let id = try #require(active.first { $0.value == key }?.key)
            #expect(manager.handleHotKey(id: id, pressed: true))
            #expect(manager.handleHotKey(id: id, pressed: true))
            #expect(manager.handleHotKey(id: id, pressed: false))
        }
        #expect(invocations == [nil, .compact, .full])
        #expect(queueCount == 0)
        #expect(manager.handleHotKey(id: queueID, pressed: true))
        #expect(queueCount == 1)
        let staleQueueID = queueID
        manager.setRecordingHistoryKey(true)
        #expect(active.isEmpty)
        #expect(!manager.handleHotKey(id: staleQueueID, pressed: true))
        manager.setRecordingHistoryKey(false)
        #expect(active.count == 3)
        #expect(staleQueueID != queueID)
        let restored = GlobalShortcutManager(defaults: defaults)
        #expect(restored.shortcut == original)
        #expect(restored.compactShortcut == compact)
        #expect(restored.fullShortcut == full)
        #expect(restored.reservedHistoryKeys(queueActive: false)[compact.displayName] == "Show Compact")
        #expect(restored.reservedHistoryKeys(queueActive: false)[full.displayName] == "Show Full")
        manager.stop()
        #expect(active.isEmpty)
    }

    @Test func conflictsAreSymmetricAndClearingOnePreservesTheOthers() throws {
        let suite = "HistoryModeTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let manager = GlobalShortcutManager(defaults: defaults, historyRegistration: { _, _ in noErr })
        manager.beginRecording(.showCompact)
        manager.stageShortcut(compact)
        #expect(manager.saveRecording())
        #expect(manager.shortcut == nil)
        #expect(manager.hasHistoryShortcut)
        let alias = GlobalShortcut(keyCode: compact.keyCode, modifiers: compact.modifiers, keyLabel: "Other")
        #expect(!manager.setSettingsShortcut(alias))
        #expect(!manager.setDeletionShortcut(alias))
        #expect(!manager.setPinShortcut(alias))
        #expect(!manager.setPasteNextShortcut(alias))
        for action in [GlobalShortcutManager.RecordingAction.showFull, .showHistory] {
            manager.beginRecording(action)
            manager.stageShortcut(alias)
            #expect(!manager.saveRecording())
            #expect(manager.isRecording)
            #expect(manager.errorMessage?.contains("Show Compact") == true)
            manager.cancelRecording()
        }
        manager.beginRecording(.showFull)
        for reserved in [GlobalShortcut.defaultPin, .defaultSettings] {
            manager.stageShortcut(reserved)
            #expect(!manager.saveRecording())
        }
        manager.stageShortcut(full)
        #expect(manager.saveRecording())
        manager.beginRecording(.showCompact)
        manager.stageShortcut(nil)
        manager.cancelRecording()
        #expect(manager.compactShortcut == compact)
        manager.beginRecording(.showCompact)
        manager.stageShortcut(nil)
        #expect(manager.saveRecording())
        let restored = GlobalShortcutManager(defaults: defaults)
        #expect(restored.hasHistoryShortcut)
        #expect(restored.compactShortcut == nil)
        #expect(restored.fullShortcut == full)
        #expect(restored.setDeletionShortcut(compact))
        #expect(!restored.setPinShortcut(full))
    }

    @Test func overrideMovesOnlyTheConflictingHistoryShortcutAndRoutesItToCompact() throws {
        let suite = "HistoryModeTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let original = GlobalShortcut.suggestedHistory
        defaults.set(try JSONEncoder().encode(original), forKey: "globalInvocationShortcut")
        defaults.set(try JSONEncoder().encode(compact), forKey: "showCompactShortcut")
        defaults.set(try JSONEncoder().encode(full), forKey: "showFullShortcut")
        var active: [UInt32: GlobalShortcut] = [:]
        let manager = GlobalShortcutManager(defaults: defaults, historyRegistration: { shortcut, id in
            active[id] = shortcut
            return noErr
        }, historyUnregistration: { active[$0] = nil })
        var invocations: [HistoryPanelMode?] = []
        manager.onInvoke = { invocations.append($0) }

        manager.beginRecording(.showCompact)
        manager.stageShortcut(original)
        #expect(manager.recordingConflict == .showHistory)
        #expect(!manager.saveRecording())
        #expect(manager.shortcut == original)
        #expect(manager.compactShortcut == compact)
        #expect(active.isEmpty)
        #expect(manager.saveRecording(overriding: .showHistory))
        #expect(manager.recordingConflict == nil)
        #expect(active.count == 2)
        let id = try #require(active.first { $0.value == original }?.key)
        #expect(manager.handleHotKey(id: id, pressed: true))
        #expect(invocations == [.compact])
        let restored = GlobalShortcutManager(defaults: defaults)
        #expect(restored.shortcut == nil)
        #expect(restored.compactShortcut == original)
        #expect(restored.fullShortcut == full)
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
        manager.beginRecording(.showCompact)
        manager.stageShortcut(compact)
        #expect(manager.saveRecording())
        manager.beginRecording(.showCompact)
        manager.stageShortcut(full)
        #expect(!manager.saveRecording())
        #expect(active == nil)
        #expect(manager.pendingShortcut == full)
        #expect(manager.errorMessage?.contains("Show Compact") == true)
        #expect(manager.recordingConflict == nil)
        manager.stageShortcut(.defaultPin)
        #expect(manager.recordingConflict == .pin)
        #expect(!manager.saveRecording(overriding: .pin))
        #expect(manager.pendingShortcut == .defaultPin)
        #expect(manager.pinShortcut == .defaultPin)
        let restored = GlobalShortcutManager(defaults: defaults)
        #expect(restored.pinShortcut == .defaultPin)
        #expect(restored.compactShortcut == compact)
        manager.cancelRecording()
        #expect(active == compact)
    }
}
