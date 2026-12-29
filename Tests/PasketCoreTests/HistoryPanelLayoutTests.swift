import AppKit
import Testing
@testable import PasketCore

@MainActor
struct HistoryPanelLayoutTests {
    @Test func historyStartsInTimelineAndRemembersEitherView() throws {
        let name = "HistoryLayoutTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let preferences = AppearancePreferences(defaults: defaults)
        #expect(HistoryPanelLayout.allCases == [.timeline, .list])
        #expect(preferences.historyLayout == .timeline)
        preferences.historyLayout = .list
        #expect(AppearancePreferences(defaults: defaults).historyLayout == .list)
        preferences.historyLayout = .timeline
        #expect(AppearancePreferences(defaults: defaults).historyLayout == .timeline)
    }

    @Test(arguments: ["standard", "compact", "timeline", "unknown"])
    func existingViewOutranksRemovedModePreferences(_ legacy: String) throws {
        let name = "HistoryLayoutTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(legacy, forKey: "historyPanelLayout")
        defaults.set("compact", forKey: "defaultHistoryMode")
        defaults.set(true, forKey: "compactNearCaret")
        #expect(AppearancePreferences(defaults: defaults).historyLayout == (legacy == "standard" ? .list : .timeline))
        defaults.set("list", forKey: "fullHistoryView")
        #expect(AppearancePreferences(defaults: defaults).historyLayout == .list)
        defaults.set("timeline", forKey: "fullHistoryView")
        #expect(AppearancePreferences(defaults: defaults).historyLayout == .timeline)
    }

    @Test func timelinePreviewDefaultsToAutomaticAndRemembersPreferenceAcrossLayouts() throws {
        let name = "TimelinePreviewTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let preferences = AppearancePreferences(defaults: defaults)
        #expect(!preferences.keepTimelinePreviewOpen)
        preferences.keepTimelinePreviewOpen = true
        preferences.historyLayout = .list
        let reopened = AppearancePreferences(defaults: defaults)
        #expect(reopened.keepTimelinePreviewOpen)
        reopened.historyLayout = .timeline
        #expect(reopened.keepTimelinePreviewOpen)
        reopened.keepTimelinePreviewOpen = false
        #expect(!AppearancePreferences(defaults: defaults).keepTimelinePreviewOpen)
    }

    @Test func historyIsCenteredOnTheTargetScreen() {
        let screen = CGRect(x: -1440, y: 40, width: 1440, height: 860)
        let frame = HistoryPanelLayout.frame(in: screen)
        #expect(frame.size == CGSize(width: 800, height: 520))
        #expect(frame.midX == screen.midX)
        #expect(frame.midY == screen.midY)
    }

    @Test func remembersWidthsIndependentlyOfListAndScreenClamping() throws {
        let name = "TimelineWidths.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let prefs = AppearancePreferences(defaults: defaults)
        #expect(prefs.timelineWidth == 680)
        #expect(prefs.timelinePreviewWidth == 360)
        let laptop = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let initial = TimelineFrames(in: laptop, width: prefs.timelineWidth, previewWidth: prefs.timelinePreviewWidth)
        #expect(initial.history.midX == laptop.midX)
        #expect(initial.preview.width == 360)
        #expect(laptop.contains(initial.preview))
        prefs.timelineWidth = 700
        prefs.timelinePreviewWidth = 480
        prefs.historyLayout = .list
        let reopened = AppearancePreferences(defaults: defaults)
        #expect(reopened.timelineWidth == 700)
        #expect(reopened.timelinePreviewWidth == 480)
        let screen = CGRect(x: -1024, y: -42, width: 1024, height: 768)
        let frames = TimelineFrames(in: screen, width: reopened.timelineWidth, previewWidth: reopened.timelinePreviewWidth)
        #expect(frames.history.width == 700)
        #expect(frames.preview.width == 312)
        #expect(frames.preview.maxX == screen.maxX)
        #expect(frames.history.maxY == frames.preview.maxY)
        #expect(frames.preview.minX - frames.history.maxX == 12)
        #expect(reopened.timelinePreviewWidth == 480)
        #expect(HistoryPanelLayout.frame(in: screen).width == 800)
    }

    @Test func resizingKeepsAdjacentWindowsOnScreenAndAligned() {
        let screen = CGRect(x: -1920, y: 40, width: 1920, height: 1080)
        let start = TimelineFrames(in: screen, width: 800, previewWidth: 360)
        #expect(start.history.midX == screen.midX)
        let wider = start.resized(in: screen, preview: false, left: false, to: start.history.maxX + 50)
        #expect(wider.history.minX == start.history.minX)
        #expect(wider.preview.minX == start.preview.minX + 50)
        #expect(wider.preview.width == 360)
        let smaller = wider.resized(in: screen, preview: false, left: true, to: 0)
        #expect(smaller.history.width == 600)
        #expect(smaller.preview == wider.preview)
        let detail = smaller.resized(in: screen, preview: true, left: true, to: smaller.preview.minX - 100)
        #expect(detail.preview.width == 460)
        #expect(detail.preview.maxX == smaller.preview.maxX)
        #expect(detail.history.width == smaller.history.width)
        #expect(detail.history.maxX + 12 == detail.preview.minX)
        let minimum = detail.resized(in: screen, preview: true, left: false, to: -1920)
        #expect(minimum.preview.width == 280)
        #expect(minimum.history == detail.history)
    }

    @Test func leftFallbackAndExtremeWidthsStayVisible() {
        let screen = CGRect(x: 0, y: 0, width: 1280, height: 800)
        let left = TimelineFrames(in: screen, width: 720, previewWidth: 360, originX: 500)
        #expect(left.preview.maxX + 12 == left.history.minX)
        let larger = left.resized(in: screen, preview: true, left: false, to: left.preview.maxX + 30)
        #expect(larger.history.minX == 530)
        #expect(larger.preview.maxX + 12 == larger.history.minX)
        let wide = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let centered = TimelineFrames(in: wide, width: 800, previewWidth: 360)
        let moved = centered.resized(in: wide, preview: false, left: false, to: 1700, previewVisible: false)
        #expect(moved.history.maxX == 1700)
        #expect(moved.preview.maxX + 12 == moved.history.minX)
        let maximum = TimelineFrames(in: screen, width: 2000, previewWidth: 2000)
        #expect(maximum.history.width == 988)
        #expect(maximum.preview.width == 280)
        #expect(screen.contains(maximum.history))
        #expect(screen.contains(maximum.preview))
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
        let normal = cache.layout(for: items, revision: revision, at: now, calendar: calendar, isSearch: false)
        #expect(normal.entries.first?.id == .header(.today))
        let search = ClipboardHistoryLayout(items, at: now, calendar: calendar, query: "a", style: .timeline)
        #expect(search.entries.map(\.id) == timeline.entries.map(\.id))
        #expect(search.entries.map(\.height) == timeline.entries.map(\.height))
        #expect(search.height == timeline.height)
        let list = ClipboardHistoryLayout(items.reversed(), at: now, calendar: calendar, query: "a")
        #expect(list.entries.first?.id == .header(.searchResults))
        #expect(list.entries.last?.id == .item(items[0].id))
    }

    @Test func imageStripLoadsBothPagesAndRevealsAnyTile() throws {
        let now = Date.now
        let items = (0..<54).map {
            ClipboardHistoryReference(id: UUID(), copiedAt: now, hasImagePreview: (49...52).contains($0))
        }
        let layout = ClipboardHistoryLayout(items, style: .timeline)
        let strip = try #require(layout.entry(for: items[50].id))
        let search = ClipboardHistoryLayout(items, query: "photo", style: .timeline)
        #expect(search.entry(for: items[50].id)?.id == strip.id)
        #expect(search.batch(containing: items[50].id) == items.map(\.id))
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
