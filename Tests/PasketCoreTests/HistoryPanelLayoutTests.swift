import AppKit
import Testing
@testable import PasketCore

@MainActor
struct HistoryPanelLayoutTests {
    @Test func directModesStayIndependentOfTheDefaultAndFullView() throws {
        let name = "HistoryLayoutTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let preferences = AppearancePreferences(defaults: defaults)
        #expect(preferences.defaultHistoryMode == .full)
        #expect(preferences.fullHistoryView == .timeline)
        #expect(preferences.historyLayout() == .timeline)
        #expect(preferences.historyLayout(for: .compact) == .compact)
        #expect(preferences.compactNearCaret)
        preferences.defaultHistoryMode = .compact
        preferences.compactNearCaret = false
        let saved = AppearancePreferences(defaults: defaults)
        #expect(saved.historyLayout() == .compact)
        #expect(saved.historyLayout(for: .full) == .timeline)
        #expect(!saved.compactNearCaret)
        saved.fullHistoryView = .list
        let reloaded = AppearancePreferences(defaults: defaults)
        #expect(reloaded.historyLayout() == .compact)
        #expect(reloaded.historyLayout(for: .full) == .standard)
        reloaded.defaultHistoryMode = .full
        #expect(reloaded.historyLayout() == .standard)
    }

    @Test(arguments: HistoryPanelLayout.allCases)
    func existingLayoutChoiceIsRespectedUntilChanged(_ layout: HistoryPanelLayout) throws {
        let name = "HistoryLayoutTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(layout.rawValue, forKey: "historyPanelLayout")
        let preferences = AppearancePreferences(defaults: defaults)
        #expect(preferences.historyLayout() == layout)
        #expect(preferences.historyLayout(for: .full) == (layout == .standard ? .standard : .timeline))
        preferences.defaultHistoryMode = .full
        preferences.fullHistoryView = .timeline
        #expect(AppearancePreferences(defaults: defaults).historyLayout() == .timeline)
    }

    @Test func compactClampsToVisibleScreenAndFlipsAtBottom() {
        let screen = CGRect(x: -1440, y: 40, width: 1440, height: 860)
        let top = CGRect(x: -4, y: 829, width: 0, height: 18)
        let bottom = CGRect(x: -1440, y: 50, width: 0, height: 18)
        let below = HistoryPanelLayout.compact.frame(in: screen, near: top)
        let above = HistoryPanelLayout.compact.frame(in: screen, near: bottom)
        #expect(below.maxX == screen.maxX)
        #expect(below.maxY < top.minY)
        #expect(above.minX == screen.minX)
        #expect(above.minY > bottom.maxY)
        for layout in HistoryPanelLayout.allCases {
            #expect(layout.frame(in: screen).midX == screen.midX)
            #expect(layout.frame(in: screen).midY == screen.midY)
        }
    }

    @Test func timelineUsesLocalDaysGapsAndMaximumSpan() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 8, minute: 8)))
        let ages = [0, 60, 120, 180, 240, 300, 301, 362, 422, 480, 481]
        let items = ages.map { ClipboardHistoryReference(id: UUID(), copiedAt: now.addingTimeInterval(-Double($0))) }
        let revision = UUID()
        var cache = ClipboardHistoryLayout.Cache()
        let timeline = cache.layout(for: items, revision: revision, at: now, calendar: calendar,
                                    isSearch: false, style: .timeline)
        let batches = timeline.entries.compactMap { entry -> [UUID]? in
            guard case .batch(_, let ids) = entry.id else { return nil }
            return ids
        }
        #expect(batches.map(\.count) == [6, 1, 3, 1])
        #expect(batches.flatMap { $0 } == items.map(\.id))
        #expect(timeline.batch(containing: items[4].id) == batches.first)
        let days = timeline.entries.filter {
            if case .day = $0.id { return true }
            return false
        }
        #expect(days.count == 2)
        let compact = cache.layout(for: items, revision: revision, at: now, calendar: calendar,
                                   isSearch: false, style: .compact)
        #expect(compact.entries.map(\.id) == items.map { .item($0.id) })
        let normal = cache.layout(for: items, revision: revision, at: now, calendar: calendar, isSearch: false)
        #expect(normal.entries.first?.id == .header(.today))
        let search = ClipboardHistoryLayout(items.reversed(), at: now, query: "a", style: .timeline)
        #expect(search.entries.first?.id == .header(.searchResults))
        #expect(search.entries.count == items.count + 1)
        #expect(search.entries.last?.id == .item(items[0].id))
    }

    @Test func imageStripLoadsBothPagesAndRevealsAnyTile() throws {
        let now = Date.now
        let items = (0..<54).map {
            ClipboardHistoryReference(id: UUID(), copiedAt: now, hasImagePreview: (49...52).contains($0))
        }
        let layout = ClipboardHistoryLayout(items, style: .timeline)
        let strip = try #require(layout.entry(for: items[50].id))
        #expect(strip.id == .images(items[49...51].map(\.id)))
        let visible = layout.visibleEntries(in: strip.y..<strip.maxY, overscan: 0)
        #expect(layout.itemRange(in: visible) == 49..<52)
        #expect(layout.entry(for: items[51].id)?.y == strip.y)
        #expect(layout.batch(containing: items[51].id) == items.map(\.id))
        #expect(layout.entry(for: items[52].id)?.id == .images([items[52].id]))
        #expect(layout.scrollOffset(revealing: items[51].id, in: 0..<400) == strip.maxY - 400)
    }

    @Test func imageFilesCountInBothTypeFiltersButOnlyOncePerApp() {
        var facets = HistoryFacets()
        facets.add(kind: .file, hasImagePreview: true, source: .unknown, count: 3)
        facets.add(kind: .file, hasImagePreview: false, source: .unknown, count: 2)
        facets.add(kind: .image, hasImagePreview: true, source: .unknown, count: 1)
        #expect(facets.counts[.images] == 4)
        #expect(facets.counts[.files] == 5)
        #expect(facets.counts[.all] == 6)
        #expect(facets.sources.map(\.count) == [6])
    }

    @Test func sourceAndGroupSelectionUseAllPagesWithoutChangingStorage() async throws {
        let name = "HistorySourceTests.\(UUID())"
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
        let now = Date.now
        let entries = (0..<130).map { index in
            let app = ClipboardSource(name: index == 2 ? "Renamed" : "Notes", bundleIdentifier: index.isMultiple(of: 2) ? "example.notes" : nil)
            return ClipboardItem.text("Draft \(index)", source: app, at: now.addingTimeInterval(-Double(index)))
        }
        let expected = entries.filter { $0.source.bundleIdentifier != nil }.map(\.id)
        let persistence = ClipboardPersistence(directory: directory)
        try await persistence.save(ClipboardHistory(items: entries))
        await store.start()
        await store.flush()
        let database = try ClipboardDatabase(url: directory.appending(path: "history.sqlite"))
        let schema = try database.integer("PRAGMA schema_version")
        let version = try database.integer("PRAGMA user_version")
        let facets = try await store.historyFacets()
        #expect(facets.counts[.all] == 130)
        #expect(facets.counts[.text] == 130)
        #expect(facets.sources.map(\.count) == [65, 65])
        let nameOnly = try await persistence.page(query: "Draft", filter: .text, source: .name("Notes"))
        #expect(nameOnly.matchingCount == 65)
        #expect(nameOnly.items.allSatisfy { $0.source.bundleIdentifier == nil })
        #expect(store.visibleCountsRevision == nil)
        store.prepareForPresentation()
        let revision = try #require(store.visibleCountsRevision)
        store.sourceFilter = .bundle("example.notes")
        await store.flush()
        #expect(store.historyReferences.map(\.id) == expected)
        #expect(store.visibleCountsRevision == revision)
        #expect(store.items.count == 50)
        store.toggleMarks(Array(expected[48...54]))
        await store.flush()
        #expect(store.selectedItems.map(\.id) == Array(expected[48...54]))
        store.toggleMarks([expected[0]])
        #expect(store.markedIDs.count == 8)
        store.toggleMarks(Array(expected[48...54]))
        #expect(store.markedIDs == [expected[0]])
        store.toggleMarks([expected[0]])
        #expect(store.markedIDs.isEmpty)
        store.invalidatePresentation()
        store.prepareForPresentation()
        await store.flush()
        #expect(store.sourceFilter == nil)
        #expect(store.historyReferences.map(\.id) == entries.map(\.id))
        #expect(try database.integer("PRAGMA schema_version") == schema)
        #expect(try database.integer("PRAGMA user_version") == version)
    }
}
