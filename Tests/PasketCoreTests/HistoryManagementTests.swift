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

    @Test func overlappingPageLoadsSurviveCancellationAndRespectRevisions() async {
        let references = (0..<115).map { _ in ClipboardHistoryReference(id: UUID(), copiedAt: .now) }
        let pages = HistoryPages()
        var requests: [Range<Int>] = []
        let revision = UUID()
        @MainActor func load(_ range: Range<Int>, revision: UUID) async {
            await pages.load(range, references: references, revision: revision, isLoaded: { _ in false }) { page in
                requests.append(page.indices)
                #expect(!Task.isCancelled)
            }
        }
        let first = Task.immediate { await load(55..<65, revision: revision) }
        first.cancel()
        let duplicate = Task.immediate { await load(70..<80, revision: revision) }
        let newer = Task.immediate { await load(90..<160, revision: UUID()) }
        #expect(pages.isLoading)
        await first.value
        await duplicate.value
        await newer.value
        await pages.flush()
        #expect(!pages.isLoading)
        #expect(requests == [50..<100, 50..<100, 100..<115])
    }

    @Test func thumbnailReadsCoalesceAndEvictionProtectsTheFocusedItem() async {
        let cache = HistoryThumbnails(capacity: 2)
        var first = ClipboardItem.text("first", source: .unknown, at: .now)
        let second = ClipboardItem.text("second", source: .unknown, at: .now)
        let third = ClipboardItem.text("third", source: .unknown, at: .now)
        let entry = cache.entry(for: first, keeping: nil)
        let image = NSImage(size: NSSize(width: 20, height: 10))
        var reads = 0
        let request = Task.immediate { await cache.load(entry) { reads += 1; return image } }
        await cache.load(entry) { reads += 1; return image }
        await request.value
        await cache.load(entry) { reads += 1; return image }
        #expect(reads == 1)
        #expect(cache[first.id] === image)
        await cache.load(cache.entry(for: second, keeping: first.id)) { image }
        await cache.load(cache.entry(for: third, keeping: first.id)) { image }
        #expect(cache[first.id] === image)
        #expect(cache[second.id] == nil)
        #expect(cache[third.id] === image)
        first.copiedAt.addTimeInterval(1)
        #expect(cache.entry(for: first, keeping: nil) !== entry)
        #expect(cache[first.id] == nil)
        let pending = cache.entry(for: second, keeping: nil)
        let stale = Task.immediate { await cache.load(pending) { image } }
        cache.remove(second.id)
        await stale.value
        #expect(pending.image == nil)
        #expect(cache[second.id] == nil)
    }

    @Test func managementLoadsOnlyTheTargetPageAndRetriesFailures() async throws {
        let now = Date.now
        let entries = (0..<211).map {
            ClipboardItem.text("Note \($0)", source: .unknown, at: now.addingTimeInterval(-Double($0)))
        }
        try await withStore(entries) { store, directory in
            let management = HistoryManagement(store: store)
            await management.reload(management.request(at: .now))
            let database = try ClipboardDatabase(url: directory.appending(path: "history.sqlite"))
            let id = entries[158].id
            try database.execute("UPDATE items SET summary = ? WHERE id = ?",
                                 [.blob(Data("invalid".utf8)), .text(id.uuidString)])
            await management.load(155..<156)
            #expect(management.failedHistoryIDs == Set(entries[150..<200].map(\.id)))
            #expect(management.summaries.count == 50)
            try database.execute("UPDATE items SET summary = ? WHERE id = ?",
                                 [.blob(try JSONEncoder().encode(entries[158])), .text(id.uuidString)])
            management.error = nil
            await management.retry(id)
            #expect(management.failedHistoryIDs.isEmpty)
            #expect(management.summaries.count == 100)
            #expect(management.summaries[id]?.title == entries[158].title)
            management.select(entries[49].id, toggle: true)
            management.select(id, extend: true)
            management.move(1)
            #expect(management.focus == entries[159].id)
            #expect(management.checked == Set(entries[49...158].map(\.id)))
            #expect(management.rowState(for: id).marked)
            #expect(!management.rowState(for: id).focused)
            #expect(management.rowState(for: entries[159].id).focused)
            #expect(!management.rowState(for: entries[159].id).marked)
            #expect(store.items.count == 50)
            #expect(store.selectedID == entries[0].id)
            #expect(store.storageError == nil)
        }
    }

    @Test func timelinePreservesOrderThroughSearchExpansionAndPaging() async throws {
        let now = Date.now
        let entries = (0..<121).map { index in
            // Alternate split tokens and literal phrases across page boundaries.
            let text = index.isMultiple(of: 2) ? "blue \(index) moon" : "blue moon \(index)"
            return ClipboardItem.text(text, source: .unknown, at: now.addingTimeInterval(-Double(index * 1000)))
        }
        let initials = ClipboardItem.text("Bread List Under Eggs Mint Oranges Olives Nuts", source: .unknown,
                                         at: now.addingTimeInterval(10))
        try await withStore([initials] + entries) { store, _ in
            store.query = "blue moon"
            await store.flush()
            #expect(store.historyReferences.map(\.id) == entries.map(\.id))
            store.toggleMarks([entries[1].id, entries[3].id])
            #expect(store.markedIDs == [entries[1].id, entries[3].id])
            await store.loadHistory(in: 107..<112)
            #expect(store.items.suffix(21).map(\.id) == entries.suffix(21).map(\.id))
            await store.loadBroaderMatches()
            #expect(store.historyReferences.map(\.id) == ([initials] + entries).map(\.id))
            #expect(store.selectedID == entries[1].id)
            #expect(store.markedIDs == [entries[1].id, entries[3].id])
            #expect(store.query == "blue moon")
        }
    }

    @Test func managementTimestampJumpKeepsChecksAndOnlyClearsItsOwnSearch() async throws {
        let now = Date.now
        let entries = (0..<120).map {
            ClipboardItem.text("Draft \($0)", source: .unknown, at: now.addingTimeInterval(-Double($0)))
        }
        try await withStore(entries) { store, _ in
            store.query = "Draft 2"
            await store.flush()
            let management = HistoryManagement(store: store)
            management.query = "Draft 11"
            management.period = .week
            await management.reload(management.request(at: .now))
            management.toggleGroup([entries[11].id])
            management.viewport.offset = 123.5
            management.jumpToTime(of: entries[115].id)
            #expect(management.timelineJumpID == nil)
            await management.reload(management.request(at: .now))
            #expect(management.resultQuery.isEmpty && management.query.isEmpty)
            #expect(management.references.count == entries.count)
            #expect(management.period == .week)
            #expect(management.focus == entries[115].id)
            #expect(management.timelineJumpID == entries[115].id)
            #expect(management.checked == [entries[11].id])
            management.move(1)
            #expect(management.canReturnToSearch)
            management.returnToSearch()
            await management.reload(management.request(at: .now))
            #expect(management.query == "Draft 11")
            #expect(management.restoredSearchOffset == 123.5)
            #expect(management.focus == entries[11].id)
            #expect(management.checked == [entries[11].id])
            #expect(!management.canReturnToSearch)
            management.jumpToTime(of: entries[115].id)
            management.period = .all
            #expect(!management.canReturnToSearch)
            #expect(store.query == "Draft 2")
            #expect(store.selectedID == entries[2].id)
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
            #expect(try await store.historyImage(item, thumbnail: false) != nil)
            let entry = management.thumbnails.entry(for: item, keeping: management.focus)
            await management.loadThumbnail(for: item, entry: entry)
            #expect(entry.image != nil)
            #expect(management.thumbnails.entry(for: item, keeping: nil) === entry)
            #expect(store.thumbnails[item.id] == nil)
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
