import AppKit
import Testing
@testable import PasketCore

@MainActor
struct HistoryManagementTests {
    private func withStore(_ items: [ClipboardItem],
                           test: (ClipboardStore, URL) async throws -> Void) async throws {
        let name = "ManagementTests.\(UUID())"
        let directory = URL.temporaryDirectory.appending(path: name)
        let defaults = try #require(UserDefaults(suiteName: name))
        let pasteboard = NSPasteboard.withUniqueName()
        let store = ClipboardStore(directory: directory, pasteboard: pasteboard,
                                   filterPreferences: ClipboardFilterPreferences(defaults: defaults),
                                   statisticsDefaults: defaults, captureFilters: ClipboardCaptureFilters(defaults: defaults))
        defer {
            store.stop()
            pasteboard.releaseGlobally()
            defaults.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: directory)
        }
        try await ClipboardPersistence(directory: directory).save(ClipboardHistory(items: items))
        await store.start()
        await store.flush()
        try await test(store, directory)
    }

    @Test func timelinePreservesOrderThroughSearchExpansionAndPaging() async throws {
        let now = Date.now
        let entries = (0..<121).map { index in
            // The literal phrase ranks above the split token match, even when older.
            let text = index.isMultiple(of: 2) ? "blue \(index) moon" : "blue moon \(index)"
            return ClipboardItem.text(text, source: .unknown, at: now.addingTimeInterval(-Double(index * 1000)))
        }
        let initials = ClipboardItem.text("Bread List Under Eggs Mint Oranges Olives Nuts", source: .unknown,
                                         at: now.addingTimeInterval(10))
        try await withStore([initials] + entries) { store, _ in
            store.query = "blue moon"
            await store.flush()
            #expect(store.historyReferences.first?.id == entries[1].id)
            store.toggleMarks([entries[1].id, entries[3].id])
            store.usesTimelineOrder = true
            await store.flush()
            #expect(store.historyReferences.map(\.id) == entries.map(\.id))
            #expect(store.markedIDs == [entries[1].id, entries[3].id])
            await store.loadHistory(in: 107..<112)
            #expect(store.items.suffix(21).map(\.id) == entries.suffix(21).map(\.id))
            await store.loadBroaderMatches()
            #expect(store.historyReferences.map(\.id) == ([initials] + entries).map(\.id))
            #expect(store.selectedID == entries[1].id)
            store.usesTimelineOrder = false
            await store.flush()
            #expect(store.historyReferences.first?.id == entries[1].id)
            #expect(store.historyReferences.last?.id == initials.id)
            #expect(store.markedIDs == [entries[1].id, entries[3].id])
            #expect(store.query == "blue moon")
        }
    }

    @Test func managementSelectionAndDeletionAreIndependentOfPanelFilters() async throws {
        let now = Date.now
        let notes = ClipboardSource(name: "Notes", bundleIdentifier: "example.notes")
        let browser = ClipboardSource(name: "Safari", bundleIdentifier: "example.safari")
        let entries = (0..<120).map { index in
            ClipboardItem.text("Draft \(index)", source: notes, at: now.addingTimeInterval(-Double(index)))
        }
        let other = ClipboardItem.text("Keep this", source: browser, at: now)
        let older = ClipboardItem.text("Older Draft", source: notes, at: now.addingTimeInterval(-86400 * 10))
        try await withStore([other] + entries + [older]) { store, directory in
            let database = try ClipboardDatabase(url: directory.appending(path: "history.sqlite"))
            let schema = try database.integer("PRAGMA schema_version")
            let version = try database.integer("PRAGMA user_version")
            store.query = "Keep"
            store.sourceFilter = .bundle("example.safari")
            await store.flush()
            store.toggleMarks([other.id])
            let management = HistoryManagement(store: store)
            management.period = .week
            management.filter = .text
            management.source = .bundle("example.notes")
            management.query = "Draft"
            await management.reload(management.request(at: .now))
            #expect(management.references.map(\.id) == entries.map(\.id))
            #expect(management.summaries.count == 50)
            await management.load(100..<150)
            #expect(management.summaries.count == 70)
            management.select(entries[49].id, toggle: true)
            management.select(entries[102].id, extend: true)
            #expect(management.checked == Set(entries[49...102].map(\.id)))
            await management.delete(management.checked)
            await store.flush()
            #expect(management.error == nil)
            await management.reload(management.request(at: .now))
            #expect(management.references.count == 66)
            #expect(management.checked.isEmpty)
            #expect(store.totalCount == 68)
            #expect(store.query == "Keep")
            #expect(store.sourceFilter == .bundle("example.safari"))
            #expect(store.markedIDs == [other.id])
            #expect(store.selectedID == other.id)
            #expect(store.matchingCount == 1)
            management.toggleAll()
            management.query = "nonexistent"
            await management.reload(management.request(at: .now))
            #expect(management.checked.isEmpty)
            #expect(try database.integer("PRAGMA schema_version") == schema)
            #expect(try database.integer("PRAGMA user_version") == version)
        }
    }

    @Test func managementExportsOriginalGIFAndKeepsPanelPreviewSeparate() async throws {
        try await withStore([]) { store, directory in
            let persistence = ClipboardPersistence(directory: directory)
            let data = try ClipboardTests.animatedGIF()
            let item = try await persistence.importImage(data, source: .unknown, at: .now)
            try await persistence.save(ClipboardHistory(items: [item]))
            let management = HistoryManagement(store: store)
            management.filter = .images
            await management.reload(management.request(at: .now))
            #expect(management.references.first?.id == item.id)
            #expect(try await store.managementImage(item, thumbnail: false) != nil)
            #expect(store.previewID == nil)
            management.toggleAll()
            let exported = await management.export(Array(management.checked), to: directory)
            let folder = try #require(exported)
            let image = folder.appending(path: item.id.uuidString + ".gif")
            #expect(try Data(contentsOf: image) == data)
            let manifest = try String(contentsOf: folder.appending(path: "history.json"), encoding: .utf8)
            #expect(manifest.contains(image.lastPathComponent))
            #expect(store.selectedIDs.isEmpty)
        }
    }

    @Test func exportUsesFullTextAndMasksConcealedItemsWithoutExposingBookmarks() async throws {
        let text = ClipboardItem.text(String(repeating: "line of notes ", count: 100), source: .unknown, at: .now)
        var secret = ClipboardItem.text("private password 423!", source: .unknown, at: .now)
        secret.isConcealed = true
        var file = ClipboardItem.text("file", source: .unknown, at: .now)
        file.kind = .file
        file.files = [ClipboardFile(path: "/example/file.txt", name: "file.txt", bookmark: Data([1, 2, 3]))]
        try await withStore([text, secret, file]) { store, directory in
            let folder = try await store.exportHistory([text.id, secret.id, file.id], to: directory)
            let json = try Data(contentsOf: folder.appending(path: "history.json"))
            let entries = try #require(JSONSerialization.jsonObject(with: json) as? [[String: Any]])
            #expect(entries.count == 3)
            #expect(entries[0]["text"] as? String == text.content)
            #expect(entries[1]["text"] as? String == secret.passwordMask)
            #expect(entries[2]["files"] as? [String] == ["/example/file.txt"])
            let string = String(decoding: json, as: UTF8.self)
            #expect(!string.contains(secret.content))
            #expect(!string.contains("fingerprint"))
            #expect(!string.contains("bookmark"))
            let before = try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
            await #expect(throws: CocoaError.self) {
                try await store.exportHistory([text.id, UUID()], to: directory)
            }
            #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted() == before)
        }
    }
}
