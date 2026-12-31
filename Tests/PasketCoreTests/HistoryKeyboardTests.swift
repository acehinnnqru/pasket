import AppKit
import Carbon.HIToolbox
import Testing
@testable import PasketCore

@MainActor
struct HistoryKeyboardTests {
    @Test func controlUAndDPageOnlyInNormalMode() throws {
        for (code, key, command) in [(kVK_ANSI_U, "u", HistoryCommand.halfPageUp),
                                     (kVK_ANSI_D, "d", HistoryCommand.halfPageDown)] {
            let input = try event(code, key, .control)
            #expect(HistoryKeyboardMode.normal.command(for: input) == command)
            #expect(command.repeats)
            #expect(HistoryKeyboardMode.standard.command(for: input) == nil)
            #expect(HistoryKeyboardMode.insert.command(for: input) == nil)
            for flags: NSEvent.ModifierFlags in [[], .option, .command, [.control, .shift], [.control, .option]] {
                #expect(HistoryKeyboardMode.normal.command(for: try event(code, key, flags)) == nil)
            }
        }
    }

    @Test func configuredShortcutsTakePriorityOverPaging() throws {
        let suite = "HistoryKeyboardTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let shortcuts = GlobalShortcutManager(defaults: defaults)
        #expect(shortcuts.activeHistoryKeymap(queueActive: false).hint(.halfPageDown) == "⌃D")
        let down = try #require(GlobalShortcut.from(event(kVK_ANSI_D, "d", .control)))
        let up = try #require(GlobalShortcut.from(event(kVK_ANSI_U, "u", .control)))
        #expect(shortcuts.setSettingsShortcut(down))
        #expect(shortcuts.setPasteNextShortcut(up))
        #expect(shortcuts.activeHistoryKeymap(queueActive: false).hint(.halfPageDown) == nil)
        #expect(shortcuts.activeHistoryKeymap(queueActive: false).hint(.halfPageUp) == "⌃U")
        #expect(shortcuts.activeHistoryKeymap(queueActive: true).hint(.halfPageUp) == nil)
    }

    @Test func vimModeIsOptInAndOnlyThePreferencePersists() throws {
        let suite = "HistoryKeyboardTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let shortcuts = GlobalShortcutManager(defaults: defaults)
        #expect(!shortcuts.vimModeEnabled)
        let first = UUID()
        #expect(HistoryKeyboardMode(enabled: false, presentation: first, editing: nil) == .standard)
        shortcuts.vimModeEnabled = true
        let saved = GlobalShortcutManager(defaults: defaults)
        #expect(saved.vimModeEnabled)
        #expect(HistoryKeyboardMode(enabled: saved.vimModeEnabled, presentation: first, editing: nil) == .normal)
        #expect(HistoryKeyboardMode(enabled: true, presentation: first, editing: first) == .insert)
        #expect(HistoryKeyboardMode(enabled: true, presentation: UUID(), editing: first) == .normal)
        saved.vimModeEnabled = false
        #expect(!GlobalShortcutManager(defaults: defaults).vimModeEnabled)
    }

    @Test func normalCommandsRespectModifiersAndRepeatOnlyForMovement() throws {
        let cases: [(Int, String, HistoryCommand)] = [
            (kVK_ANSI_I, "i", .insert), (kVK_ANSI_J, "j", .down), (kVK_ANSI_K, "k", .up),
            (kVK_ANSI_F, "f", .filter), (kVK_ANSI_R, "r", .resetFilter), (kVK_ANSI_O, "o", .options),
            (kVK_ANSI_M, "m", .more), (kVK_ANSI_C, "c", .collection), (kVK_ANSI_B, "b", .broaderMatches),
            (kVK_ANSI_N, "n", .pasteNext), (kVK_ANSI_X, "x", .cancelQueue), (kVK_ANSI_V, "v", .visual),
            (kVK_ANSI_A, "a", .noticeAction), (kVK_ANSI_T, "t", .dismissNotice),
            (kVK_Return, "\r", .paste), (kVK_ANSI_KeypadEnter, "\u{3}", .paste), (kVK_Escape, "\u{1B}", .escape)
        ]
        for (code, key, command) in cases {
            let input = try event(code, key)
            #expect(HistoryKeyboardMode.normal.command(for: input) == command)
            #expect(HistoryKeyboardMode.standard.command(for: input) == nil)
            #expect(HistoryKeyboardMode.insert.command(for: input) == (command == .escape ? .escape : nil))
            #expect(HistoryKeyboardMode.visual.command(for: input) == (command == .escape ? .escape : nil))
            #expect(command.repeats == (command == .up || command == .down))
            for flags: NSEvent.ModifierFlags in [.command, .option, .control, .shift] {
                let expected: HistoryCommand? = command == .visual && flags == .shift ? .inspect : nil
                #expect(HistoryKeyboardMode.normal.command(for: try event(code, key, flags)) == expected)
            }
        }
        #expect(HistoryKeyboardMode.normal.command(for: try event(kVK_ANSI_D, "d")) == nil)
        #expect(HistoryKeyboardMode.normal.command(for: try event(kVK_Delete, "\u{7f}")) == nil)
        #expect(HistoryKeyboardMode.normal.command(for: try event(kVK_ANSI_D, "D", .shift)) == .delete)
        #expect(!HistoryCommand.delete.repeats)
    }

    @Test func visualModeKeepsPreviouslyAssignedPreviewAndShiftVKeys() throws {
        let swapped = HistoryKeymap(saved: ["inspect": "i", "insert": "v"])
        #expect(swapped[.inspect] == "i")
        #expect(swapped[.insert] == "v")
        #expect(swapped[.visual] == "⇧V")
        let shifted = HistoryKeymap(saved: ["down": "⇧V", "up": "z"])
        #expect(shifted[.down] == "⇧V")
        #expect(shifted[.up] == "z")
        #expect(shifted[.inspect] == "v")
        #expect(shifted[.visual] == "⌃V")
        #expect(HistoryKeymap(saved: shifted.overrides) == shifted)
        var custom = HistoryKeymap()
        try custom.assign("s", to: .visual)
        #expect(HistoryKeyboardMode.normal.command(for: try event(kVK_ANSI_S, "s"), using: custom) == .visual)
        #expect(HistoryVisualCommand(event: try event(kVK_ANSI_S, "s"), using: custom) == .cancel)
    }

    @Test func visualKeysNeverTriggerRowActionsOrPaste() throws {
        let map = HistoryKeymap()
        for (code, text) in [(kVK_Return, "\r"), (kVK_ANSI_KeypadEnter, "\u{3}"), (kVK_ANSI_1, "1")] {
            let input = try event(code, text)
            #expect(HistoryVisualCommand(event: input, using: map) == nil)
            #expect(HistoryKeyboardMode.visual.rowTarget(for: input, visibleIDs: [UUID()]) == nil)
        }
        #expect(HistoryVisualCommand(event: try event(kVK_ANSI_Y, "y"), using: map) == .copy)
        #expect(HistoryVisualCommand(event: try event(kVK_ANSI_C, "c", .command), using: map) == .copy)
        #expect(HistoryVisualCommand(event: try event(kVK_Escape, "\u{1b}"), using: map) == .cancel)
        #expect(HistoryVisualCommand(event: try event(kVK_ANSI_V, "v"), using: map) == .cancel)
        #expect(HistoryVisualCommand(event: try event(kVK_ANSI_J, "j"), using: map) == .down)
        #expect(HistoryVisualCommand(event: try event(kVK_RightArrow, "\u{f703}"), using: map) == .right)
        #expect(HistoryVisualCommand(event: try event(kVK_ANSI_4, "$", .shift), using: map) == .lineEnd)
    }

    @Test func visualSelectionKeepsWholeCharactersAndCanMoveEitherEnd() {
        let selection = HistoryVisualSelection(text: "1👩🏽‍💻你好e\u{301}2")
        #expect(selection.selectedText == "1")
        selection.apply(.left)
        selection.apply(.right)
        #expect(selection.selectedText == "1👩🏽‍💻")
        selection.apply(.restart)
        selection.apply(.right)
        selection.apply(.right)
        #expect(selection.selectedText == "👩🏽‍💻你好")
        selection.apply(.swapEnds)
        selection.apply(.right)
        #expect(selection.selectedText == "你好")
        selection.apply(.swapEnds)
        selection.apply(.right)
        #expect(selection.selectedText == "你好e\u{301}")
        selection.apply(.restart)
        selection.apply(.left)
        #expect(selection.selectedText == "好e\u{301}")
        selection.apply(.selectAll)
        selection.apply(.right)
        #expect(selection.selectedText == "1👩🏽‍💻你好e\u{301}2")
    }

    @Test func visualSelectionMovesAcrossLinesAndBackWithoutSplittingNewlines() {
        let selection = HistoryVisualSelection(text: "abc\r\ndef\nghi")
        selection.view.frame = CGRect(x: 0, y: 0, width: 300, height: 200)
        selection.apply(.down)
        #expect(selection.selectedText == "abc\r\nd")
        selection.apply(.restart)
        selection.apply(.lineEnd)
        #expect(selection.selectedText == "def")
        selection.apply(.lineStart)
        selection.apply(.left)
        #expect(selection.selectedText == "\r\nd")
        selection.apply(.right)
        selection.apply(.up)
        #expect(selection.selectedText == "abc\r\nd")
    }

    @Test func visualSelectionCanStartAtANativeTextSelectionAndFollowSoftWraps() {
        let text = String(repeating: "abc ", count: 24)
        let selection = HistoryVisualSelection(text: text)
        selection.view.frame = CGRect(x: 0, y: 0, width: 100, height: 200)
        selection.view.setSelectedRange(NSRange(location: 4, length: 2))
        selection.apply(.right)
        #expect(selection.selectedText == "abc")
        selection.apply(.lineStart)
        selection.apply(.restart)
        selection.apply(.down)
        #expect(selection.selectedText.count > 4)
        #expect(selection.selectedText.count < text.count)
        selection.apply(.up)
        #expect(selection.selectedText == "a")
    }

    @Test func onlyPlainVisibleNumbersSelectInNormalMode() throws {
        let ids = (0..<3).map { _ in UUID() }
        let key = try event(kVK_ANSI_2, "2")
        #expect(HistoryKeyboardMode.normal.rowTarget(for: key, visibleIDs: ids) == ids[1])
        #expect(HistoryKeyboardMode.insert.rowTarget(for: key, visibleIDs: ids) == nil)
        #expect(HistoryKeyboardMode.standard.rowTarget(for: key, visibleIDs: ids) == nil)
        for flags: NSEvent.ModifierFlags in [.option, .control, .shift, .command] {
            let modified = try event(kVK_ANSI_2, "2", flags)
            #expect(HistoryKeyboardMode.normal.rowTarget(for: modified, visibleIDs: ids) == nil)
        }
        #expect(HistoryKeyboardMode.normal.rowTarget(for: try event(kVK_ANSI_0, "0"), visibleIDs: ids) == nil)
        #expect(HistoryKeyboardMode.normal.rowTarget(for: try event(kVK_ANSI_4, "4"), visibleIDs: ids) == nil)
    }

    @Test func changingSearchToFSwapsTheFilterOnlyAfterSaving() throws {
        let suite = "HistoryKeymap.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let shortcuts = GlobalShortcutManager(defaults: defaults)
        var draft = shortcuts.historyKeymap
        let other = try draft.assign("f", to: .insert)
        #expect(other == .filter)
        #expect(draft[.filter] == "i")
        #expect(shortcuts.historyKeymap[.filter] == "f")
        #expect(GlobalShortcutManager(defaults: defaults).historyKeymap[.insert] == "i")
        shortcuts.saveHistoryKeymap(draft)
        shortcuts.vimModeEnabled = false
        let map = GlobalShortcutManager(defaults: defaults).historyKeymap
        #expect(map == draft)
        let f = try event(kVK_ANSI_F, "f")
        let i = try event(kVK_ANSI_I, "i")
        #expect(HistoryKeyboardMode.normal.command(for: f, using: map) == .insert)
        #expect(HistoryKeyboardMode.normal.command(for: i, using: map) == .filter)
        #expect(HistoryKeyboardMode.insert.command(for: f, using: map) == nil)
        #expect(HistoryKeyboardMode.standard.command(for: i, using: map) == nil)
        try draft.assign(HistoryCommand.insert.defaultKey, to: .insert)
        #expect(draft.overrides.isEmpty)
        shortcuts.saveHistoryKeymap(draft)
        #expect(GlobalShortcutManager(defaults: defaults).historyKeymap == HistoryKeymap())
    }

    @Test func customMovementAndMenuKeysRespectTheirContexts() throws {
        var map = HistoryKeymap()
        try map.assign("⌃J", to: .down)
        try map.assign("⇧K", to: .up)
        try map.assign("/", to: .insert)
        try map.assign("z", to: .settings)
        let down = try event(kVK_ANSI_J, "j", .control)
        let up = try event(kVK_ANSI_K, "K", .shift)
        #expect(HistoryKeyboardMode.normal.command(for: down, using: map) == .down)
        #expect(HistoryKeyboardMode.normal.command(for: up, using: map) == .up)
        #expect(HistoryKeyboardMode.normal.command(for: try event(kVK_ANSI_Slash, "/"), using: map) == .insert)
        #expect(HistoryKeyboardMode.normal.command(for: try event(kVK_ANSI_J, "j"), using: map) == nil)
        #expect(HistoryKeyboardMode.normal.command(for: try event(kVK_ANSI_Z, "z"), using: map) == nil)
        #expect(map.hint(.settings) == "z")
        #expect(map[.broaderMatches] == map[.background])
        let original = map
        #expect(throws: HistoryKeymap.EditError.self) { try map.assign("b", to: .down) }
        #expect(throws: HistoryKeymap.EditError.self) { try map.assign("3", to: .more) }
        #expect(throws: HistoryKeymap.EditError.self) { try map.assign("h", to: .escape) }
        #expect(throws: HistoryKeymap.EditError.self) { try map.assign("⇧", to: .up) }
        #expect(map == original)
        #expect(HistoryKeymap(saved: map.overrides) == map)
    }

    @Test func filterShortcutsAreLocalAndRespectMovementBindings() throws {
        var map = HistoryKeymap()
        let shortcuts = HistoryFilterShortcut.all
        #expect(shortcuts.first { $0.key(in: map) == "a" } == .apps)
        #expect(shortcuts.first { $0.key(in: map) == "t" } == .types)
        #expect(HistoryKeyboardMode.normal.command(for: try event(kVK_ANSI_A, "a")) == .noticeAction)
        #expect(HistoryKeyboardMode.normal.command(for: try event(kVK_ANSI_T, "t")) == .dismissNotice)

        try map.assign("⌃1–9", to: .numbers)
        for (index, filter) in ClipboardFilter.allCases.enumerated() {
            #expect(shortcuts.first { $0.key(in: map) == String(index + 1) } == .select(filter))
        }
        try map.assign("a", to: .down)
        #expect(map.hint(.down) == "a")
        #expect(HistoryFilterShortcut.apps.key(in: map) == nil)
        map.reserved = ["t"]
        #expect(HistoryFilterShortcut.types.key(in: map) == nil)
    }

    @Test func vimFilterMovementWrapsWithinEachColumn() {
        let apps = [
            HistoryFacets.Source(id: .bundle("com.apple.Notes"), name: "Notes", count: 3),
            HistoryFacets.Source(id: .name("Editor"), name: "Editor", count: 1)
        ]
        func move(_ choice: HistoryFilterChoice, _ offset: Int) -> HistoryFilterChoice {
            choice.moved(by: offset, sources: apps, withinColumn: true)
        }
        #expect(move(.app(nil), 1) == .app(apps[0].id))
        #expect(move(.app(apps[0].id), 1) == .app(apps[1].id))
        #expect(move(.app(apps[1].id), 1) == .app(nil))
        #expect(move(.app(nil), -1) == .app(apps[1].id))
        #expect(move(.type(.all), -1) == .type(.emails))
        #expect(move(.type(.emails), 1) == .type(.all))
        #expect(HistoryFilterChoice.app(nil).moved(by: -1, sources: [], withinColumn: true) == .app(nil))

        // Standard arrow navigation still traverses the full menu.
        #expect(HistoryFilterChoice.type(.emails).moved(by: 1, sources: apps, withinColumn: false) == .app(nil))
        #expect(HistoryFilterChoice.app(nil).moved(by: -1, sources: apps, withinColumn: false) == .type(.emails))
    }

    @Test func controlNumbersFollowVisibleRowsWithoutStealingOtherShortcuts() throws {
        let ids = (0..<5).map { _ in UUID() }
        var map = HistoryKeymap()
        let reserved = ["⌃2": "Open Settings"]
        #expect(throws: HistoryKeymap.EditError.self) {
            try map.assign("⌃1–9", to: .numbers, reservedBy: reserved)
        }
        #expect(map.rowKey(2) == "2")
        try map.assign("⌃1–9", to: .numbers)
        #expect(map.rowKey(2) == "⌃2")
        let ctrl = try event(kVK_ANSI_2, "2", .control)
        let plain = try event(kVK_ANSI_2, "2")
        #expect(HistoryKeyboardMode.normal.rowTarget(for: ctrl, visibleIDs: ids, using: map) == ids[1])
        #expect(HistoryKeyboardMode.normal.rowTarget(for: plain, visibleIDs: ids, using: map) == nil)
        #expect(HistoryKeyboardMode.insert.rowTarget(for: ctrl, visibleIDs: ids, using: map) == nil)
        map.reserved = Set(reserved.keys)
        #expect(map.rowKey(2) == nil)
        #expect(map.rowKey(3) == "⌃3")
        #expect(HistoryKeyboardMode.normal.rowTarget(for: ctrl, visibleIDs: ids, using: map) == nil)
    }

    @Test func reservedAndInvalidPreferencesNeverProduceAmbiguousCommands() throws {
        let saved = HistoryKeymap(saved: ["down": "k", "insert": " ", "old": "q"])
        #expect(saved == HistoryKeymap())
        var draft = HistoryKeymap()
        #expect(throws: HistoryKeymap.EditError.self) {
            try draft.assign("⌃J", to: .insert, reservedBy: ["⌃J": "Pin"])
        }
        #expect(draft == HistoryKeymap())
        try draft.assign("⌃J", to: .insert)
        draft.reserved.insert("⌃J")
        #expect(draft.hint(.insert) == nil)
        let ctrl = try event(kVK_ANSI_J, "j", .control)
        #expect(HistoryKeyboardMode.normal.command(for: ctrl, using: draft) == nil)
    }

    @Test func recordingAKeyPausesHotKeysAndRestoresOnlyActiveRegistrations() throws {
        let suite = "HistoryKeymap.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var registrations: [UInt32] = []
        var releases = 0
        let shortcuts = GlobalShortcutManager(defaults: defaults, queueRegistration: { _, id in
            registrations.append(id)
            return noErr
        }, queueUnregistration: { releases += 1 })
        let next = try #require(GlobalShortcut.from(event(kVK_ANSI_N, "n", .control)))
        #expect(shortcuts.setPasteNextShortcut(next))
        #expect(shortcuts.setPasteQueueActive(true))
        let first = try #require(registrations.first)
        shortcuts.setRecordingHistoryKey(true)
        #expect(releases == 1)
        #expect(!shortcuts.handleHotKey(id: first, pressed: true))
        #expect(shortcuts.resumePasteQueueShortcut())
        #expect(registrations.count == 1)
        shortcuts.setRecordingHistoryKey(false)
        #expect(registrations.count == 2)
        #expect(registrations.last != first)
        shortcuts.setRecordingHistoryKey(true)
        shortcuts.suspendPasteQueueShortcut()
        shortcuts.setRecordingHistoryKey(false)
        #expect(registrations.count == 2)
        #expect(releases == 2)
    }

    private func event(_ code: Int, _ text: String, _ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                      windowNumber: 0, context: nil, characters: text,
                                      charactersIgnoringModifiers: text, isARepeat: false, keyCode: UInt16(code)))
    }
}
