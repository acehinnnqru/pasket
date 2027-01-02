import AppKit
import ImageIO
import Observation
import Testing
import UniformTypeIdentifiers
@testable import PasketCore

@Suite(.serialized) @MainActor
struct ClipboardTests {
    @Test func aPendingQueryKeepsTheVisibleHighlightUntilResultsChange() async throws {
        let fixture = try Fixture()
        await fixture.start()
        await fixture.copy("first result")
        await fixture.copy("second result")
        let store = fixture.store
        store.query = "first"
        await store.flush()
        #expect(store.resultQuery == "first")
        let previous = store.resultReferences
        store.query = "absent"
        store.query = "  second  "
        #expect(store.isSearching)
        #expect(store.resultQuery == "first")
        #expect(store.resultReferences == previous)
        await store.flush()
        #expect(store.resultQuery == "second")
        #expect(store.selectedItem?.content == "second result")
        store.query = ""
        #expect(store.resultQuery == "second")
        await store.flush()
        #expect(store.resultQuery.isEmpty)
        #expect(store.matchingCount == 2)
        await fixture.cleanUp()
    }

    @Test func indexedSearchPreservesPagesAndInvalidatesAcrossWritesAndOCR() async throws {
        let fixture = try Fixture()
        let persistence = ClipboardPersistence(directory: fixture.directory)
        let now = Date()
        let source = ClipboardSource(name: "Terminal", bundleIdentifier: "test.terminal")
        let entries = (0..<200).map {
            ClipboardItem.text("Entry \($0)\n\($0.isMultiple(of: 2) ? "发布清单" : "Other")",
                               source: source, at: now.addingTimeInterval(-Double($0)))
        }
        try await persistence.save(ClipboardHistory(items: entries))
        let query = "发布 terminal"
        let cold = try await persistence.resultSnapshot(query: query, filter: .all, limit: 50, level: .literal)
        #expect(await persistence.waitForSearchIndex())
        let warm = try await persistence.resultSnapshot(query: query, filter: .all, limit: 50, level: .literal)
        #expect(warm.references == cold.references)
        #expect(warm.page.items == cold.page.items)
        #expect(warm.references.count == 100)
        let page = try await persistence.page(query: query, filter: .text, source: .bundle("test.terminal"),
                                              limit: 10, offset: 70, level: .literal)
        #expect(page.matchingCount == 100)
        #expect(page.items.map(\.id) == cold.references[70..<80].map(\.id))
        let writer = ClipboardPersistence(directory: fixture.directory)
        let new = ClipboardItem.text("External edit", source: source, at: now)
        try await writer.apply([.delete(entries[0].id), .upsert(new)])
        #expect(try await persistence.page(query: "external", level: .literal).items.map(\.id) == [new.id])
        #expect(try await persistence.page(query: query, level: .literal).matchingCount == 99)
        _ = try await writer.setImageOCREnabled(true)
        let image = try await writer.importImage(Self.smallPNG(), source: source, at: now)
        try await writer.apply([.upsert(image)])
        _ = try await persistence.resultSnapshot(query: "", filter: .all, limit: 50)
        #expect(await persistence.waitForSearchIndex())
        let job = try #require(try await writer.nextImageOCRJob(includeBackfill: true))
        #expect(try await writer.finishImageOCR(.text("收据详情"), for: job))
        let found = try await persistence.resultSnapshot(query: "收据", filter: .images, limit: 50, level: .literal)
        #expect(found.references.map(\.id) == [image.id])
        #expect(await persistence.waitForSearchIndex())
        #expect(try await persistence.page(query: "详情 terminal", level: .literal).items.map(\.id) == [image.id])
        _ = try await writer.setImageOCREnabled(false)
        #expect(try await persistence.page(query: "收据", level: .literal).items.isEmpty)
        // A burst can replace a pending build before its first batch.
        _ = try await persistence.resultSnapshot(query: "", filter: .all, limit: 50)
        let latest = ClipboardItem.text("最新记录", source: source, at: .now)
        try await persistence.apply([.upsert(latest), .delete(new.id)])
        _ = try await persistence.resultSnapshot(query: "", filter: .all, limit: 50)
        #expect(await persistence.waitForSearchIndex())
        #expect(try await persistence.page(query: "最新", level: .literal).items.map(\.id) == [latest.id])
        #expect(try await persistence.page(query: "external", level: .literal).items.isEmpty)
        await fixture.cleanUp()
    }

    @Test func navigationFollowsChangesToLoadedPagesAndResultOrder() async throws {
        let fixture = try Fixture()
        let store = fixture.store
        let now = Date()
        let entries = (0..<120).map { index in
            ClipboardItem.text("Row \(index) \(index.isMultiple(of: 2) ? "even" : "odd")",
                               source: .unknown, at: now.addingTimeInterval(-Double(index)))
        }
        try await ClipboardPersistence(directory: fixture.directory).save(ClipboardHistory(items: entries))
        await fixture.start()
        store.moveSelection(by: 49)
        store.toggleSelectionMark()
        store.moveSelection(by: 1)
        await store.flush()
        #expect(store.selectedIDs == [entries[49].id, entries[50].id])
        #expect(store.selectedHistoryIDs == [entries[49].id, entries[50].id])
        #expect(store.selectedItem?.id == entries[50].id)
        store.moveSelection(by: -3, extending: true)
        #expect(store.selectedHistoryIDs == entries[47...50].map(\.id))
        store.moveSelection(by: 1)
        #expect(store.selectedHistoryIDs == [entries[48].id, entries[49].id])
        store.prepareForPresentation()
        #expect(store.items.count == 50)
        store.moveSelection(by: 50)
        await store.flush()
        #expect(store.selectedItem?.id == entries[50].id)
        store.query = "even"
        await store.flush()
        store.moveSelection(to: entries[0].id)
        store.moveSelection(by: 1)
        #expect(store.selectedID == entries[2].id)
        store.delete(entries[2].id)
        await store.flush()
        store.moveSelection(to: entries[0].id)
        store.moveSelection(by: 1)
        #expect(store.selectedID == entries[4].id)
        store.query = ""
        await store.flush()
        await fixture.copy("Newest copy")
        store.moveSelection(to: entries[0].id)
        store.moveSelection(by: -1)
        #expect(store.selectedItem?.title == "Newest copy")
        await fixture.cleanUp()
    }

    @Test func timestampJumpRetainsTheExactDistantResultAndMarksWithinFilters() async throws {
        let fixture = try Fixture()
        let store = fixture.store
        let notes = ClipboardSource(name: "Notes", bundleIdentifier: "test.notes")
        let now = Date.now
        let entries = (0..<300).map { index in
            let title = [85, 260].contains(index) ? "Meeting" : "Note"
            return ClipboardItem.text("\(title) \(index)", source: notes, at: now.addingTimeInterval(-Double(index)))
        }
        let other = ClipboardItem.text("Meeting elsewhere", source: .unknown, at: now)
        let link = ClipboardItem.text("https://example.com/meeting", source: notes, at: now)
        try await ClipboardPersistence(directory: fixture.directory).save(ClipboardHistory(items: [link, other] + entries))
        await fixture.start()
        store.filter = .text
        store.sourceFilter = .bundle("test.notes")
        store.query = "Meeting"
        await store.flush()
        #expect(store.historyReferences.map(\.id) == [entries[85].id, entries[260].id])
        store.toggleMarks([entries[85].id])
        store.jumpToTime(of: entries[260].id)
        #expect(store.timelineJumpID == nil)
        await store.flush()
        #expect(store.query.isEmpty && store.resultQuery.isEmpty)
        #expect(store.historyReferences.map(\.id) == entries.map(\.id))
        #expect(store.timelineJumpID == entries[260].id)
        #expect(store.selectedItem == entries[260])
        #expect(store.markedIDs == [entries[85].id])
        #expect(store.items.count == ClipboardHistoryLayout.pageSize + 2)
        store.moveSelection(by: 1)
        await store.flush()
        #expect(store.selectedID == entries[261].id)
        #expect(store.timelineJumpID == nil)
        #expect(store.canReturnToSearch)
        store.returnToSearch()
        await store.flush()
        #expect(!store.canReturnToSearch)
        #expect(store.query == "Meeting")
        #expect(store.selectedIDs == [entries[85].id])
        #expect(store.markedIDs == [entries[85].id])
        #expect(store.historyReferences.map(\.id) == [entries[85].id, entries[260].id])
        store.jumpToTime(of: entries[260].id)
        store.query = "Note 21"
        await store.flush()
        #expect(store.timelineJumpID == nil)
        #expect(!store.canReturnToSearch)
        #expect(store.restoredSearchOffset == nil)
        #expect(store.resultQuery == "Note 21")
        #expect(store.selectedID == entries[21].id)
        await fixture.cleanUp()
    }

    @Test func backRestoresBroaderMatchesAndDistantFocusOnlyInTheCurrentPanel() async throws {
        let fixture = try Fixture()
        let store = fixture.store
        let now = Date.now
        let literals = (0..<80).map {
            ClipboardItem.text("help \($0)", source: .unknown, at: now.addingTimeInterval(-Double($0)))
        }
        let initials = ClipboardItem.text("Loki Phrase", source: .unknown, at: now.addingTimeInterval(-100))
        try await ClipboardPersistence(directory: fixture.directory).save(ClipboardHistory(items: literals + [initials]))
        await fixture.start()
        store.prepareForPresentation()
        store.query = "  lp "
        await store.flush()
        await store.loadBroaderMatches()
        store.moveSelection(to: initials.id)
        await store.flush()
        let results = store.historyReferences
        store.viewport.offset = 2_400.5
        store.jumpToTime(of: literals[3].id)
        await store.flush()
        store.viewport.offset = 0
        store.returnToSearch()
        #expect(store.restoredSearchOffset == nil)
        await store.flush()
        #expect(store.query == "  lp ")
        #expect(store.searchLevel == .initials)
        #expect(store.historyReferences == results)
        #expect(store.selectedItem == initials)
        #expect(store.restoredSearchOffset == 2_400.5)

        store.jumpToTime(of: initials.id)
        await store.flush()
        store.invalidatePresentation()
        store.prepareForPresentation()
        await store.flush()
        #expect(!store.canReturnToSearch)
        #expect(store.restoredSearchOffset == nil)
        #expect(store.query.isEmpty)
        await fixture.cleanUp()
    }

    @Test func snapshotsKeepRequestedAndRetainedSummariesInIndexOrder() async throws {
        let fixture = try Fixture()
        let persistence = ClipboardPersistence(directory: fixture.directory)
        let now = Date()
        let entries = (0..<12).map {
            ClipboardItem.text("Project note \($0)", source: .unknown, at: now.addingTimeInterval(-Double($0)))
        }
        try await persistence.save(ClipboardHistory(items: entries))
        let snapshot = try await persistence.resultSnapshot(query: "Project note", filter: .all, limit: 3,
            retainingIDs: [entries[9].id, entries[1].id, entries[5].id, UUID()], level: .literal)
        #expect(snapshot.page.items.map(\.id) == [0, 1, 2, 5, 9].map { entries[$0].id })
        #expect(snapshot.page.matchingCount == entries.count)
        #expect(snapshot.page.totalCount == entries.count)
        #expect(snapshot.page.textBytes == entries.reduce(0) { $0 + $1.textByteCount })
        #expect(snapshot.page.imageBytes == 0)
        await fixture.cleanUp()
    }

    @Test func scrollbarJumpLoadsTheDestinationWithoutReadingInterveningPages() async throws {
        let fixture = try Fixture()
        let now = Date()
        let entries = (0..<600).map {
            ClipboardItem.text("Entry \($0)", source: .unknown, at: now.addingTimeInterval(-Double($0)))
        }
        try await ClipboardPersistence(directory: fixture.directory).save(ClipboardHistory(items: entries))
        await fixture.start()
        #expect(fixture.store.resultReferences.map(\.id) == entries.map(\.id))
        #expect(fixture.store.items.count == 50)
        let initialLayout = fixture.store.historyLayout()
        await fixture.store.loadHistory(in: 550..<600)
        #expect(fixture.store.items.count == 100)
        #expect(fixture.store.items.map(\.id) == (Array(entries.prefix(50)) + Array(entries.suffix(50))).map(\.id))
        #expect(fixture.store.selectedID == entries[0].id)
        let loadedLayout = fixture.store.historyLayout()
        #expect(loadedLayout.height == initialLayout.height)
        #expect(loadedLayout.entries.map(\.y) == initialLayout.entries.map(\.y))

        fixture.store.select(entries[550].id)
        fixture.store.moveSelection(by: -1)
        await fixture.store.flush()
        #expect(fixture.store.selectedID == entries[549].id)
        #expect(fixture.store.selectedItem?.content == "Entry 549")
        #expect(fixture.store.items.count == 150)
        // Fill the first gap, rather than using loaded item count as a database offset.
        await fixture.store.loadMore()
        #expect(fixture.store.items.count == 200)
        #expect(fixture.store.items.prefix(100).map(\.id) == entries.prefix(100).map(\.id))
        let revision = fixture.store.historyRevision
        fixture.store.prepareForPresentation()
        #expect(fixture.store.items.count == 50)
        await fixture.store.flush()
        #expect(fixture.store.items.count == 50)
        #expect(fixture.store.selectedID == entries[0].id)
        #expect(fixture.store.historyRevision == revision)
        #expect(fixture.store.historyLayout().height == initialLayout.height)
        await fixture.store.loadHistory(in: 550..<600)
        #expect(fixture.store.items.map(\.id) == (Array(entries.prefix(50)) + Array(entries.suffix(50))).map(\.id))
        await fixture.cleanUp()
    }

    @Test(arguments: [false, true])
    func sparseHistorySelectionIncludesUnloadedItemsWhenCopyingAndDeleting(copyBeforeDeleting: Bool) async throws {
        let fixture = try Fixture()
        let now = Date()
        let entries = (0..<220).map {
            ClipboardItem.text("Entry \($0)", source: .unknown, at: now.addingTimeInterval(-Double($0)))
        }
        try await ClipboardPersistence(directory: fixture.directory).save(ClipboardHistory(items: entries))
        await fixture.start()
        await fixture.store.loadHistory(in: 200..<220)
        fixture.store.select(entries[48].id)
        fixture.store.select(entries[205].id, shift: true)
        #expect(fixture.store.selectedIDs == Set(entries[48...205].map(\.id)))
        if copyBeforeDeleting {
            #expect(await fixture.store.copySelection())
            #expect(fixture.pasteboard.string(forType: .string) == entries[48...205].map(\.content).joined(separator: "\n"))
            await fixture.store.flush()
        }
        fixture.store.deleteItems(Set(entries[48...205].map(\.id)))
        await fixture.store.flush()
        #expect(fixture.store.matchingCount == 62)
        #expect(fixture.store.resultReferences.count == 62)
        #expect(fixture.store.resultReferences.allSatisfy { !Set(entries[48...205].map(\.id)).contains($0.id) })
        await fixture.cleanUp()
    }

    @Test func failedDistantPageCanRetryWithoutChangingTheScrollRange() async throws {
        let fixture = try Fixture()
        let now = Date()
        let entries = (0..<160).map {
            ClipboardItem.text("Entry \($0)", source: .unknown, at: now.addingTimeInterval(-Double($0)))
        }
        try await ClipboardPersistence(directory: fixture.directory).save(ClipboardHistory(items: entries))
        await fixture.start()
        let initialHeight = ClipboardHistoryLayout(fixture.store.historyReferences).height
        let database = try ClipboardDatabase(url: fixture.directory.appendingPathComponent("history.sqlite"))
        try database.execute("UPDATE items SET summary = ? WHERE id = ?",
                             [.blob(Data("invalid summary".utf8)), .text(entries[105].id.uuidString)])
        await fixture.store.loadHistory(in: 100..<150)
        #expect(fixture.store.items.count == 50)
        #expect(fixture.store.failedHistoryIDs == Set(entries[100..<150].map(\.id)))
        #expect(fixture.store.storageError?.contains("Could not load more history") == true)
        #expect(!fixture.store.isLoadingMore)
        #expect(ClipboardHistoryLayout(fixture.store.historyReferences).height == initialHeight)
        try database.execute("UPDATE items SET summary = ? WHERE id = ?",
                             [.blob(try JSONEncoder().encode(entries[105])), .text(entries[105].id.uuidString)])
        await fixture.store.loadHistory(in: 100..<150)
        #expect(fixture.store.items.count == 100)
        #expect(fixture.store.failedHistoryIDs.isEmpty)
        #expect(fixture.store.storageError == nil)
        #expect(ClipboardHistoryLayout(fixture.store.historyReferences).height == initialHeight)
        await fixture.cleanUp()
    }

    @Test func resultIndexAndSparsePagesFollowCopyTimeAndFilters() async throws {
        let fixture = try Fixture()
        let now = Date()
        let links = (0..<130).map {
            ClipboardItem.text("https://example.com/report/\($0)", source: .unknown,
                               at: now.addingTimeInterval(-Double($0)))
        }
        let texts = (0..<20).map {
            ClipboardItem.text("report \($0)", source: .unknown, at: now.addingTimeInterval(Double($0)))
        }
        let persistence = ClipboardPersistence(directory: fixture.directory)
        try await persistence.save(ClipboardHistory(items: texts + links))
        await fixture.start()
        fixture.store.query = "rpt"
        fixture.store.filter = .links
        await fixture.store.flush()
        let expected = try await persistence.page(query: "rpt", filter: .links, limit: 1000)
        #expect(fixture.store.resultReferences.map(\.id) == expected.items.map(\.id))
        #expect(fixture.store.resultReferences.count == 130)
        async let first: Void = fixture.store.loadHistory(in: 100..<130)
        async let duplicate: Void = fixture.store.loadHistory(in: 110..<120)
        _ = await (first, duplicate)
        #expect(fixture.store.items.count == 80)
        #expect(Set(fixture.store.items.map(\.id)).count == 80)
        // A pending old page cannot populate a new query's cache or change its scroll range.
        let oldLoad = Task { await fixture.store.loadHistory(in: 50..<100) }
        fixture.store.query = "report/129"
        await oldLoad.value
        await fixture.store.flush()
        #expect(fixture.store.resultReferences.map(\.id) == [links[129].id])
        #expect(fixture.store.items.map(\.id) == [links[129].id])
        #expect(!fixture.store.isLoadingMore)
        await fixture.cleanUp()
    }

    @Test func copyStatisticsCountRepeatedEventsAndSurviveHistoryCleanup() async throws {
        let fixture = try Fixture()
        await fixture.start()
        #expect(fixture.store.copyStatistics.isInitialized)
        #expect(fixture.store.copyStatistics.totalCount == 0)
        await fixture.copy("Repeated content")
        await fixture.copy("Repeated content")
        #expect(fixture.store.totalCount == 1)
        #expect(fixture.store.copyStatistics.totalCount == 2)
        fixture.store.pollClipboard()
        await fixture.store.flush()
        #expect(fixture.store.copyStatistics.totalCount == 2)
        let id = try #require(fixture.store.items.first?.id)
        for _ in 0..<2 {
            #expect(await fixture.store.copyItem(id))
            fixture.store.pollClipboard()
            await fixture.store.flush()
        }
        #expect(fixture.store.copyStatistics.totalCount == 4)
        #expect(await fixture.store.copyItem(id, isCurrent: { false }) == false)
        fixture.store.setPaused(true)
        await fixture.copy("Paused copy")
        #expect(fixture.store.copyStatistics.totalCount == 4)
        fixture.store.setPaused(false)
        fixture.store.clearHistory()
        await fixture.restart()
        #expect(fixture.store.totalCount == 0)
        #expect(fixture.store.copyStatistics.totalCount == 4)
        await fixture.copy("After restart")
        #expect(fixture.store.copyStatistics.totalCount == 5)
        await fixture.cleanUp()
    }

    @Test func copyBaselineScansAllDatesOnceBeforeStartupRetention() async throws {
        let fixture = try Fixture()
        let persistence = ClipboardPersistence(directory: fixture.directory)
        let oldDate = Date().addingTimeInterval(-100 * 86400)
        let items = (0..<60).map { ClipboardItem.text("Old item \($0)", source: .unknown, at: oldDate) }
        let unlimited = ClipboardRetention(maximumItems: nil, maximumTextBytes: nil,
                                           maximumImageBytes: nil, maximumAgeDays: nil)
        try await persistence.save(ClipboardHistory(items: items, retention: unlimited))
        // Simulate history that has aged beyond its saved limits while the app was closed.
        let database = try ClipboardDatabase(url: fixture.directory.appendingPathComponent("history.sqlite"))
        try database.execute("UPDATE settings SET payload = ? WHERE id = 1",
                             [.blob(try JSONEncoder().encode(ClipboardHistory(retention: .default)))])
        await fixture.start()
        #expect(fixture.store.copyStatistics.totalCount == 60)
        #expect(fixture.store.copyStatistics.days(endingAt: oldDate, count: 1).first?.count == 60)
        #expect(fixture.store.totalCount == 0)
        await fixture.restart()
        #expect(fixture.store.copyStatistics.totalCount == 60)
        await fixture.copy("New copy")
        #expect(fixture.store.copyStatistics.totalCount == 61)
        await fixture.restart()
        #expect(fixture.store.copyStatistics.totalCount == 61)
        await fixture.cleanUp()
    }

    @Test func legacyCopyBaselinePrecedesImportRetention() async throws {
        let fixture = try Fixture()
        let oldDate = Date().addingTimeInterval(-100 * 86400)
        let item = ClipboardItem.text("Expired legacy copy", source: .unknown, at: oldDate)
        let history = ClipboardHistory(items: [item], retention: .default)
        try JSONEncoder().encode(history).write(to: fixture.directory.appendingPathComponent("history.json"))
        await fixture.start()
        #expect(fixture.store.totalCount == 0)
        #expect(fixture.store.copyStatistics.totalCount == 1)
        #expect(fixture.store.copyStatistics.days(endingAt: oldDate, count: 1).first?.count == 1)
        await fixture.restart()
        #expect(fixture.store.copyStatistics.totalCount == 1)
        await fixture.cleanUp()
    }

    @Test func recentSelectionLoadsTheEntireBurstAndFreezesItUntilReopening() async throws {
        let fixture = try Fixture()
        await fixture.start()
        for index in 0..<55 { await fixture.copy("Recent item \(index)") }
        fixture.store.prepareForPresentation()
        await fixture.store.flush()
        #expect(fixture.store.items.count == 50)
        #expect(fixture.store.canSelectRecentCopies())
        await fixture.store.selectRecentCopies()
        let batch = fixture.store.selectedIDs
        #expect(batch.count == 55)
        #expect(fixture.store.markedIDs == batch)
        #expect(fixture.store.selectedID == fixture.store.items.first?.id)
        let expired = Date.now.addingTimeInterval(301)
        #expect(!fixture.store.hasRecentCopies(at: expired))
        #expect(!fixture.store.canSelectRecentCopies(at: expired))

        await fixture.copy("A later copy")
        await fixture.store.selectRecentCopies()
        #expect(fixture.store.selectedIDs == batch)
        fixture.store.prepareForPresentation()
        await fixture.store.flush()
        await fixture.store.selectRecentCopies()
        #expect(fixture.store.selectedIDs.count == 56)
        await fixture.cleanUp()
    }

    @Test func pastingSavedHistoryDoesNotBecomeAnExternalCopy() async throws {
        let fixture = try Fixture()
        await fixture.start()
        await fixture.copy("Saved alpha")
        await fixture.copy("Saved beta")
        let savedID = try #require(fixture.store.items.last?.id)
        await fixture.restart()
        await fixture.copy("Fresh alpha")
        await fixture.copy("Fresh beta")
        let freshIDs = Set(fixture.store.items.prefix(2).map(\.id))
        #expect(await fixture.store.copyItem(savedID))
        await fixture.store.flush()
        fixture.store.prepareForPresentation()
        await fixture.store.flush()
        await fixture.store.selectRecentCopies()
        #expect(fixture.store.selectedIDs == freshIDs)
        await fixture.cleanUp()
    }

    @Test func recentSelectionLeavesSearchAndTypeFiltersUntouched() async throws {
        let fixture = try Fixture()
        await fixture.start()
        #expect(!fixture.store.hasRecentCopies())
        await fixture.copy("Alpha")
        #expect(!fixture.store.hasRecentCopies())
        await fixture.copy("Beta")
        #expect(fixture.store.hasRecentCopies())
        fixture.store.query = "Alpha"
        await fixture.store.flush()
        let selection = fixture.store.selectedIDs
        #expect(!fixture.store.canSelectRecentCopies())
        await fixture.store.selectRecentCopies()
        #expect(fixture.store.query == "Alpha")
        #expect(fixture.store.selectedIDs == selection)
        fixture.store.query = ""
        fixture.store.filter = .text
        await fixture.store.flush()
        #expect(!fixture.store.canSelectRecentCopies())
        await fixture.store.selectRecentCopies()
        #expect(fixture.store.filter == .text)
        await fixture.cleanUp()
    }

    @Test func pasteQueueKeepsItsOrderAcrossSearchAndRecencyChanges() async throws {
        let fixture = try Fixture()
        await fixture.start()
        for text in ["Queue Alpha 71927", "Queue Beta 83291", "Queue Gamma 90123"] { await fixture.copy(text) }
        let ordered = Array(fixture.store.items.reversed())
        let queue = fixture.store.pasteQueue
        #expect(queue.start(ordered))
        for item in ordered {
            fixture.store.query = item.id == ordered[0].id ? ordered[2].content : ordered[0].content
            await fixture.store.flush()
            #expect(!fixture.store.filteredItems.contains { $0.id == item.id })
            #expect(await queue.advance(copy: { id, valid in
                let copied = await fixture.store.copyItem(id, isCurrent: valid)
                return copied ? fixture.store.copiedChangeCount : nil
            }, paste: { _ in true }))
            #expect(fixture.pasteboard.string(forType: .string) == item.content)
            await fixture.store.flush()
        }
        #expect(!queue.isActive)
        await fixture.cleanUp()
    }

    @Test func cancellingAQueueOrDeletingItsNextItemPreventsFurtherWrites() async throws {
        let fixture = try Fixture()
        await fixture.start()
        for text in ["A", "B"] { await fixture.copy(text) }
        let ordered = fixture.store.items
        let queue = fixture.store.pasteQueue
        queue.start(ordered)
        fixture.store.delete(ordered[0].id)
        #expect(!queue.isActive)
        await fixture.store.flush()
        fixture.write("Keep this clipboard")
        #expect(await fixture.store.copyItem(ordered[1].id, isCurrent: { false }) == false)
        #expect(fixture.pasteboard.string(forType: .string) == "Keep this clipboard")
        await fixture.cleanUp()
    }

    @Test func shiftNavigationExtendsTheRangeAcrossLoadedPages() async throws {
        let fixture = try Fixture()
        await fixture.start()
        for index in 0..<55 { await fixture.copy("Item \(index)") }
        fixture.store.prepareForPresentation()
        await fixture.store.flush()
        #expect(fixture.store.items.count == 50)
        let anchor = fixture.store.items[48].id
        fixture.store.select(anchor)
        fixture.store.moveSelection(by: 1, extending: true)
        fixture.store.moveSelection(by: 1, extending: true)
        await fixture.store.flush()
        #expect(fixture.store.selectedIDs == Set(fixture.store.items[48...50].map(\.id)))
        fixture.store.moveSelection(by: -1, extending: true)
        #expect(fixture.store.selectedIDs == Set(fixture.store.items[48...49].map(\.id)))
        await fixture.cleanUp()
    }

    @Test func pinLoadsTheFullTextWithoutCopyingOrChangingHistory() async throws {
        let fixture = try Fixture()
        await fixture.start()
        let text = String(repeating: "One line of a long note.\n", count: 60) + "Last line"
        await fixture.copy(text)
        await fixture.copy("Current clipboard")
        await fixture.restart()
        let items = fixture.store.items
        let changeCount = fixture.pasteboard.changeCount
        fixture.store.select(items[1].id)
        #expect(items[1].content.count == 500)
        let pins = try #require(await fixture.store.pinSelection())
        #expect(pins.map(\.id) == [items[1].id])
        fixture.store.invalidatePresentation()
        fixture.store.select(items[0].id)
        if case .text(let pinned) = pins.first?.content {
            #expect(pinned == text)
        } else { Issue.record("Expected a text pin") }
        #expect(fixture.pasteboard.changeCount == changeCount)
        #expect(fixture.store.items.map(\.copiedAt) == items.map(\.copiedAt))
        #expect(fixture.store.copyStatistics.totalCount == 2)
        await fixture.cleanUp()
    }

    @Test func pinSelectedNotesLoadsEachFullTextInHistoryOrder() async throws {
        let fixture = try Fixture()
        await fixture.start()
        let older = String(repeating: "First note\n", count: 80)
        let newer = String(repeating: "Second note\n", count: 80)
        for note in [older, "Skip this one", newer] { await fixture.copy(note) }
        await fixture.restart()
        let items = fixture.store.items
        let changeCount = fixture.pasteboard.changeCount
        fixture.store.select(items[2].id)
        fixture.store.select(items[0].id, command: true)
        #expect(fixture.store.canPinSelection)
        let pins = try #require(await fixture.store.pinSelection())
        #expect(pins.map(\.id) == [items[0].id, items[2].id])
        let texts = pins.compactMap { pin -> String? in
            if case .text(let text) = pin.content { return text }
            return nil
        }
        #expect(texts == [newer, older])
        #expect(fixture.store.selectedIDs == [items[0].id, items[2].id])
        #expect(fixture.store.selectedID == items[0].id)
        #expect(fixture.pasteboard.changeCount == changeCount)
        #expect(fixture.store.items.map(\.copiedAt) == items.map(\.copiedAt))
        #expect(fixture.store.copyStatistics.totalCount == 3)
        await fixture.cleanUp()
    }

    @Test func changingTheSelectionOrClosingHistoryCancelsPendingPins() async throws {
        let fixture = try Fixture()
        await fixture.start()
        await fixture.copy("A")
        await fixture.copy("B")
        let ids = fixture.store.items.map(\.id)
        fixture.store.select(ids[0])
        fixture.store.select(ids[1], shift: true)
        let changed = Task.immediate { await fixture.store.pinSelection() }
        fixture.store.select(ids[1])
        #expect(await changed.value == nil)
        fixture.store.select(ids[0], command: true)
        let dismissed = Task.immediate { await fixture.store.pinSelection() }
        fixture.store.invalidatePresentation()
        #expect(await dismissed.value == nil)
        await fixture.cleanUp()
    }

    @Test func pinKeepsTheImageAfterThePreviewChanges() async throws {
        let fixture = try Fixture()
        await fixture.start()
        fixture.pasteboard.clearContents()
        fixture.pasteboard.setData(try Self.smallPNG(width: 16), forType: .png)
        fixture.store.pollClipboard()
        await fixture.store.flush()
        let pin = try #require(await fixture.store.pinSelection()?.first?.content)
        await fixture.store.loadPreview(for: nil)
        if case .image(let image, let animation) = pin {
            #expect(image.size.width == 16)
            #expect(animation == nil)
        } else { Issue.record("Expected an image pin") }
        await fixture.cleanUp()
    }

    @Test func pinSelectedImagesKeepsEachBitmapAndAnimationWithoutReplacingThePreview() async throws {
        let fixture = try Fixture()
        await fixture.start()
        fixture.pasteboard.clearContents()
        fixture.pasteboard.setData(try Self.animatedGIF(), forType: .gifImage)
        fixture.store.pollClipboard()
        await fixture.store.flush()
        for width in [12, 16] {
            fixture.pasteboard.clearContents()
            fixture.pasteboard.setData(try Self.smallPNG(width: width), forType: .png)
            fixture.store.pollClipboard()
            await fixture.store.flush()
        }
        await fixture.restart()
        let items = fixture.store.items
        let changeCount = fixture.pasteboard.changeCount
        fixture.store.select(items[2].id)
        fixture.store.select(items[0].id, shift: true)
        await fixture.store.loadPreview(for: items[0])
        let preview = try #require(fixture.store.previewImage)
        let pins = try #require(await fixture.store.pinSelection())
        try #require(pins.map(\.id) == items.map(\.id))
        if case .image(let first, nil) = pins[0].content,
           case .image(let second, nil) = pins[1].content,
           case .image(_, let animation) = pins[2].content {
            #expect(first === preview)
            #expect(first.size.width == 16)
            #expect(second.size.width == 12)
            #expect(animation != nil)
        } else { Issue.record("Expected two static pins and one animated pin") }
        #expect(fixture.store.previewID == items[0].id)
        #expect(fixture.store.previewImage === preview)
        #expect(fixture.store.selectedIDs == Set(items.map(\.id)))
        #expect(fixture.pasteboard.changeCount == changeCount)
        #expect(fixture.store.totalCount == 3)
        await fixture.cleanUp()
    }

    @Test(arguments: ClipboardTextSeparator.allCases)
    func combinedTextUsesFullContentAndListOrder(separator: ClipboardTextSeparator) async throws {
        let fixture = try Fixture()
        await fixture.start()
        let longText = String(repeating: "A", count: 1_500)
        for text in [longText, "https://example.com", "hello@example.com"] { await fixture.copy(text) }
        let ids = fixture.store.items.map(\.id)
        fixture.store.select(ids[2])
        fixture.store.select(ids[0], command: true)
        #expect(fixture.store.canCombineSelection)
        #expect(await fixture.store.copySelection(separator: separator))
        #expect(fixture.pasteboard.string(forType: .string) == ["hello@example.com", longText].joined(separator: separator.value))
        fixture.store.pollClipboard()
        await fixture.store.flush()
        #expect(fixture.store.totalCount == 3)
        #expect(fixture.store.copyStatistics.totalCount == 4)
        #expect(fixture.store.selectedIDs == [ids[0], ids[2]])
        #expect(await fixture.store.copySelection(separator: separator, reversed: true))
        #expect(fixture.pasteboard.string(forType: .string) == [longText, "hello@example.com"].joined(separator: separator.value))
        await fixture.cleanUp()
    }

    @Test(arguments: [false, true])
    func combinedImagesWriteEveryOriginalInSelectionOrder(reversed: Bool) async throws {
        let fixture = try Fixture()
        await fixture.start()
        for width in [8, 12, 16] {
            fixture.pasteboard.clearContents()
            fixture.pasteboard.setData(try Self.smallPNG(width: width), forType: .png)
            fixture.store.pollClipboard()
            await fixture.store.flush()
        }
        await fixture.restart()
        let items = fixture.store.items
        #expect(items.count == 3)
        fixture.store.select(items[2].id)
        fixture.store.select(items[0].id, command: true)
        fixture.store.select(items[1].id, command: true)
        let ordered = reversed ? Array(items.reversed()) : items
        let persistence = ClipboardPersistence(directory: fixture.directory)
        var expected: [Data] = []
        for item in ordered {
            expected.append(try await persistence.imageData(try #require(item.image)))
        }
        #expect(fixture.store.canCombineSelection)
        #expect(await fixture.store.copySelection(reversed: reversed))
        let written = try #require(fixture.pasteboard.pasteboardItems)
        #expect(written.count == 3)
        #expect(written.compactMap { $0.data(forType: .png) } == expected)
        #expect(fixture.store.copiedChangeCount == fixture.pasteboard.changeCount)
        #expect(!fixture.store.pasteQueue.isActive)
        fixture.store.pollClipboard()
        await fixture.store.flush()
        #expect(fixture.store.totalCount == 3)
        #expect(fixture.store.selectedIDs == Set(items.map(\.id)))
        await fixture.cleanUp()
    }

    @Test(arguments: [false, true])
    func mergingAnImageAndAFileCopiesAndSavesOneFullSizePNGInDisplayOrder(reversed: Bool) async throws {
        let fixture = try Fixture()
        await fixture.start()
        let url = fixture.directory.appendingPathComponent("Wide.png")
        let png = try Self.smallPNG(width: 2_001, height: 4)
        try png.write(to: url)
        fixture.pasteboard.clearContents()
        try #require(fixture.pasteboard.writeObjects([url as NSURL]))
        fixture.store.pollClipboard()
        await fixture.store.flush()
        fixture.pasteboard.clearContents()
        fixture.pasteboard.setData(try Self.animatedGIF(), forType: .gifImage)
        fixture.store.pollClipboard()
        await fixture.store.flush()
        let originals = fixture.store.items
        let ids = originals.map(\.id)
        try #require(ids.count == 2)
        fixture.store.select(ids[1])
        #expect(!fixture.store.canMergeSelection)
        fixture.store.select(ids[0], command: true)
        #expect(!fixture.store.canCombineSelection)
        #expect(fixture.store.canMergeSelection)
        let layout = ClipboardImageMergeLayout.defaultLayout(for: ids.count)
        #expect(layout == .horizontal)
        try #require(await fixture.store.copySelection(reversed: reversed, mergeLayout: layout))
        let result = try #require(fixture.store.selectedItem)
        #expect(fixture.store.selectedIDs == [result.id])
        #expect(result.id == fixture.store.items.first?.id)
        await fixture.store.loadPreview(for: result)
        let copied = fixture.pasteboard.changeCount
        let preview = try #require(fixture.store.previewImage)
        #expect(fixture.store.previewID == fixture.store.selectedID)
        guard case .image(let pinned, nil) = await fixture.store.pinSelection()?.first?.content else {
            Issue.record("Expected a static image pin for the merged PNG")
            await fixture.cleanUp()
            return
        }
        #expect(pinned === preview)
        #expect(fixture.pasteboard.changeCount == copied)
        #expect(fixture.pasteboard.pasteboardItems?.count == 1)
        #expect(fixture.store.copiedChangeCount == fixture.pasteboard.changeCount)
        let data = try #require(fixture.pasteboard.data(forType: .png))
        let bitmap = try #require(NSBitmapImageRep(data: data))
        try #require(bitmap.pixelsWide == 2_014 && bitmap.pixelsHigh == 4)
        let gapStart = reversed ? 2_001 : 1
        for x in gapStart..<(gapStart + 12) {
            #expect(try #require(bitmap.colorAt(x: x, y: 1)).alphaComponent == 0)
        }
        let gifX = reversed ? 2_013 : 0
        let firstFrame = try #require(bitmap.colorAt(x: gifX, y: 1))
        #expect(firstFrame.alphaComponent == 1 && firstFrame.blueComponent < 0.1)
        #expect(try #require(bitmap.colorAt(x: gifX, y: 0)).alphaComponent == 0)
        #expect(try #require(bitmap.colorAt(x: reversed ? 0 : 2_013, y: 1)).blueComponent > 0.6)
        fixture.store.pollClipboard()
        await fixture.store.flush()
        let merged = try #require(fixture.store.items.first)
        #expect(fixture.store.totalCount == 3)
        #expect(fixture.store.copyStatistics.totalCount == 3)
        #expect(fixture.store.selectedIDs == [merged.id])
        #expect(merged.source.name == "Pasket")
        #expect(merged.image?.width == 2_014 && merged.image?.height == 4)
        #expect(fixture.store.items.dropFirst().map(\.id) == ids)
        #expect(fixture.store.items.dropFirst().map(\.copiedAt) == originals.map(\.copiedAt))
        #expect(try Data(contentsOf: url) == png)
        await fixture.store.selectRecentCopies()
        #expect(fixture.store.selectedIDs == Set(ids))
        await fixture.restart()
        let restored = try #require(fixture.store.selectedItem)
        #expect(restored.id == merged.id)
        await fixture.store.loadPreview(for: restored)
        #expect(fixture.store.previewImage != nil)
        await fixture.cleanUp()
    }

    @Test func repeatingAMergeFromFilteredFilesSelectsTheExistingResult() async throws {
        let fixture = try Fixture()
        await fixture.start()
        for width in [8, 12] {
            let url = fixture.directory.appendingPathComponent("Source-\(width).png")
            try Self.smallPNG(width: width).write(to: url)
            fixture.pasteboard.clearContents()
            try #require(fixture.pasteboard.writeObjects([url as NSURL]))
            fixture.store.pollClipboard()
            await fixture.store.flush()
        }
        var mergedIDs: Set<UUID> = []
        for _ in 0..<2 {
            fixture.store.filter = .files
            fixture.store.query = "Source"
            await fixture.store.flush()
            let files = fixture.store.items
            try #require(files.count == 2)
            fixture.store.select(files[0].id)
            fixture.store.select(files[1].id, command: true)
            try #require(await fixture.store.copySelection(mergeLayout: .horizontal))
            await fixture.store.flush()
            #expect(fixture.store.query.isEmpty && fixture.store.filter == .images)
            #expect(fixture.store.totalCount == 3)
            let selected = try #require(fixture.store.selectedItem)
            #expect(selected.image?.width == 32)
            mergedIDs.insert(selected.id)
        }
        #expect(mergedIDs.count == 1)
        #expect(fixture.store.copyStatistics.totalCount == 4)
        await fixture.cleanUp()
    }

    @Test(arguments: [ClipboardImageMergeLayout.grid, .vertical])
    func mergedImagesUseCenteredCellsAndTransparentPadding(layout: ClipboardImageMergeLayout) async throws {
        let fixture = try Fixture()
        await fixture.start()
        for (width, height) in [(7, 3), (2, 5), (4, 2)] {
            fixture.pasteboard.clearContents()
            fixture.pasteboard.setData(try Self.smallPNG(width: width, height: height), forType: .png)
            fixture.store.pollClipboard()
            await fixture.store.flush()
        }
        let ids = fixture.store.items.map(\.id)
        try #require(ids.count == 3)
        fixture.store.select(ids[0])
        fixture.store.select(ids[2], shift: true)
        #expect(ClipboardImageMergeLayout.defaultLayout(for: ids.count) == .grid)
        try #require(await fixture.store.copySelection(mergeLayout: layout))
        let data = try #require(fixture.pasteboard.data(forType: .png))
        let bitmap = try #require(NSBitmapImageRep(data: data))
        let grid = layout == .grid
        try #require(bitmap.pixelsWide == (grid ? 21 : 7) && bitmap.pixelsHigh == (grid ? 20 : 34))
        #expect(try #require(bitmap.colorAt(x: 0, y: 1)).alphaComponent == 0)
        #expect(try #require(bitmap.colorAt(x: 1, y: 1)).alphaComponent == 1)
        #expect(try #require(bitmap.colorAt(x: grid ? 19 : 2, y: grid ? 4 : 18)).alphaComponent == 1)
        #expect(try #require(bitmap.colorAt(x: 0, y: bitmap.pixelsHigh - 1)).alphaComponent == 1)
        for offset in 0..<12 {
            if grid {
                #expect(try #require(bitmap.colorAt(x: 7 + offset, y: 1)).alphaComponent == 0)
            } else {
                #expect(try #require(bitmap.colorAt(x: 2, y: 2 + offset)).alphaComponent == 0)
            }
            let lastGapStart = grid ? 5 : 19
            #expect(try #require(bitmap.colorAt(x: 2, y: lastGapStart + offset)).alphaComponent == 0)
        }
        if grid { #expect(try #require(bitmap.colorAt(x: 19, y: 19)).alphaComponent == 0) }
        await fixture.cleanUp()
    }

    @Test func cornerChoiceOverridesBackgroundDefaults() {
        var style = ClipboardImageMergeStyle()
        #expect(!style.roundedCorners)
        style.background = .aurora
        #expect(style.roundedCorners)
        style.roundedCorners.toggle()
        style.background = .mint
        #expect(!style.roundedCorners)
        style.roundedCorners.toggle()
        style.background = .transparent
        #expect(style.roundedCorners)
    }

    @Test(arguments: ClipboardImageBackground.allCases, [false, true])
    func mergedImagesRoundOnlyTheOuterCanvasWhenToggled(background: ClipboardImageBackground, rounded: Bool) async throws {
        let fixture = try Fixture()
        await fixture.start()
        for width in [64, 80] {
            fixture.pasteboard.clearContents()
            let png = try Self.smallPNG(width: width, height: 48, clearBottomLeft: width == 64)
            fixture.pasteboard.setData(png, forType: .png)
            fixture.store.pollClipboard()
            await fixture.store.flush()
        }
        let ids = fixture.store.items.map(\.id)
        try #require(ids.count == 2)
        fixture.store.select(ids[0])
        fixture.store.select(ids[1], shift: true)
        let style = ClipboardImageMergeStyle(background: background, roundedCorners: rounded)
        try #require(await fixture.store.copySelection(mergeLayout: .horizontal, mergeStyle: style))
        let data = try #require(fixture.pasteboard.data(forType: .png))
        let bitmap = try #require(NSBitmapImageRep(data: data))
        let transparent = background == .transparent
        let inset = transparent ? 0 : 32
        let gapStart = inset + 80
        let gapEnd = gapStart + (transparent ? 12 : 16)
        try #require(bitmap.pixelsWide == gapEnd + 64 + inset && bitmap.pixelsHigh == 48 + 2 * inset)
        let right = bitmap.pixelsWide - 1
        let bottom = bitmap.pixelsHigh - 1
        for (x, y) in [(0, 0), (right, 0), (0, bottom), (right, bottom)] {
            let corner = try #require(bitmap.colorAt(x: x, y: y))
            #expect(corner.alphaComponent == (rounded ? 0 : 1))
        }
        let start = try #require(bitmap.colorAt(x: 40, y: 0))
        let end = try #require(bitmap.colorAt(x: right - 40, y: bottom))
        #expect(start.alphaComponent == 1 && end.alphaComponent == 1)
        if !transparent { #expect(start != end) }

        // The first source has square corners. Only the second has a transparent lower left corner.
        let center = try #require(bitmap.colorAt(x: inset + 40, y: inset + 24))
        #expect(try #require(bitmap.colorAt(x: gapEnd, y: inset + 24)) == center)
        let firstInner = try #require(bitmap.colorAt(x: gapStart - 1, y: inset))
        let secondInner = try #require(bitmap.colorAt(x: gapEnd, y: inset + 47))
        #expect(firstInner == center)
        #expect(try #require(bitmap.colorAt(x: gapEnd, y: inset)) == center)
        #expect(secondInner != center)
        #expect(secondInner.alphaComponent == (transparent ? 0 : 1))
        for x in gapStart..<gapEnd {
            let gap = try #require(bitmap.colorAt(x: x, y: inset + 24))
            #expect(gap.alphaComponent == (transparent ? 0 : 1) && gap != center)
        }
        await fixture.cleanUp()
    }

    @Test func gradientInsetsCountTowardTheCanvasLimit() throws {
        let sizes = [(width: 3_990, height: 5_000), (width: 3_990, height: 5_000)]
        _ = try ClipboardImageMergeLayout.horizontal.canvas(for: sizes, background: .transparent)
        #expect(throws: ClipboardStorageError.self) {
            try ClipboardImageMergeLayout.horizontal.canvas(for: sizes, background: .aurora)
        }
    }

    @Test func mergingChecksThePaddedCanvasLimitBeforeWriting() async throws {
        let fixture = try Fixture()
        await fixture.start()
        for (width, height) in [(7_999, 1), (1, 5_000)] {
            fixture.pasteboard.clearContents()
            fixture.pasteboard.setData(try Self.smallPNG(width: width, height: height), forType: .png)
            fixture.store.pollClipboard()
            await fixture.store.flush()
        }
        let ids = fixture.store.items.map(\.id)
        try #require(ids.count == 2)
        fixture.store.select(ids[0])
        fixture.store.select(ids[1], command: true)
        fixture.write("Keep this clipboard")
        let count = fixture.pasteboard.changeCount
        #expect(await fixture.store.copySelection(mergeLayout: .horizontal) == false)
        #expect(fixture.pasteboard.changeCount == count)
        #expect(fixture.store.copyError?.contains("40 million pixels") == true)
        await fixture.cleanUp()
    }

    @Test(arguments: [0, 1, 2])
    func missingImageInCombinedSelectionLeavesTheClipboardUntouched(missingIndex: Int) async throws {
        let fixture = try Fixture()
        await fixture.start()
        for width in [8, 12, 16] {
            fixture.pasteboard.clearContents()
            fixture.pasteboard.setData(try Self.smallPNG(width: width), forType: .png)
            fixture.store.pollClipboard()
            await fixture.store.flush()
        }
        let items = fixture.store.items
        fixture.store.select(items[0].id)
        for item in items.dropFirst() { fixture.store.select(item.id, command: true) }
        let image = try #require(items[missingIndex].image)
        try FileManager.default.removeItem(at: fixture.directory.appendingPathComponent("Images")
            .appendingPathComponent(image.fileName))
        fixture.write("Keep this clipboard")
        let changeCount = fixture.pasteboard.changeCount
        #expect(await fixture.store.copySelection() == false)
        #expect(await fixture.store.copySelection(mergeLayout: .grid) == false)
        #expect(await fixture.store.pinSelection() == nil)
        #expect(fixture.store.unavailableItems.contains(items[missingIndex].id))
        #expect(!fixture.store.canPinSelection)
        #expect(fixture.pasteboard.changeCount == changeCount)
        #expect(fixture.pasteboard.string(forType: .string) == "Keep this clipboard")
        #expect(fixture.store.copyError != nil)
        #expect(fixture.store.copiedChangeCount == nil)
        await fixture.cleanUp()
    }

    @Test func mixedSelectionDoesNotOverwriteTheClipboard() async throws {
        let fixture = try Fixture()
        await fixture.start()
        await fixture.copy("Text")
        fixture.pasteboard.clearContents()
        fixture.pasteboard.setData(try Self.smallPNG(), forType: .png)
        fixture.store.pollClipboard()
        await fixture.store.flush()
        let ids = fixture.store.items.map(\.id)
        fixture.store.select(ids[0])
        fixture.store.select(ids[1], command: true)
        fixture.write("Keep this clipboard")
        #expect(!fixture.store.canCombineSelection)
        #expect(!fixture.store.canMergeSelection)
        let pins = try #require(await fixture.store.pinSelection())
        #expect(pins.map(\.id) == ids)
        if case .image = pins.first?.content, case .text("Text") = pins.last?.content {
            #expect(fixture.store.selectedIDs == Set(ids))
        } else { Issue.record("Expected separate image and text pins") }
        #expect(await fixture.store.copySelection(mergeLayout: .horizontal) == false)
        #expect(await fixture.store.copySelection() == false)
        #expect(fixture.pasteboard.string(forType: .string) == "Keep this clipboard")
        await fixture.cleanUp()
    }

    @Test func combinedFileEntriesKeepTheirFilesAndFailBeforeWritingIfOneIsMissing() async throws {
        let fixture = try Fixture()
        await fixture.start()
        let urls = ["a.txt", "b.txt", "c.txt"].map { fixture.directory.appendingPathComponent($0) }
        for url in urls { try Data(url.lastPathComponent.utf8).write(to: url) }
        for group in [Array(urls[0...1]), [urls[2]]] {
            fixture.pasteboard.clearContents()
            fixture.pasteboard.writeObjects(group as [NSURL])
            fixture.store.pollClipboard()
            await fixture.store.flush()
        }
        let ids = fixture.store.items.map(\.id)
        fixture.store.select(ids[0])
        fixture.store.select(ids[1], command: true)
        let pins = try #require(await fixture.store.pinSelection())
        #expect(pins.map(\.id) == ids)
        if case .files(let first) = pins.first?.content, case .files(let second) = pins.last?.content {
            #expect(first.map(\.name) == ["c.txt"])
            #expect(second.map(\.name) == ["a.txt", "b.txt"])
        } else { Issue.record("Expected a pin for each file group") }
        #expect(await fixture.store.copySelection())
        let copied = fixture.pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL]
        #expect(copied?.map(\.lastPathComponent) == ["c.txt", "a.txt", "b.txt"])
        await fixture.store.flush()
        try FileManager.default.removeItem(at: urls[1])
        fixture.write("Keep this clipboard")
        #expect(await fixture.store.pinSelection() == nil)
        #expect(await fixture.store.copySelection() == false)
        #expect(fixture.pasteboard.string(forType: .string) == "Keep this clipboard")
        #expect(FileManager.default.fileExists(atPath: urls[0].path))
        await fixture.cleanUp()
    }

    @Test func batchDeletionRemovesOnlySelectedEntriesAndPersistsOnce() async throws {
        let fixture = try Fixture()
        await fixture.start()
        for text in ["A", "B", "C", "D"] { await fixture.copy(text) }
        let ids = fixture.store.items.map(\.id)
        fixture.store.select(ids[0])
        fixture.store.select(ids[2], command: true)
        fixture.store.deleteItems(fixture.store.selectedIDs)
        await fixture.store.flush()
        #expect(fixture.store.items.map(\.content) == ["C", "A"])
        #expect(fixture.store.selectedIDs == [ids[1]])
        #expect(fixture.pasteboard.string(forType: .string) == "D")
        await fixture.restart()
        #expect(fixture.store.items.map(\.content) == ["C", "A"])
        await fixture.cleanUp()
    }

    @Test func filteringAndKeyboardNavigationReconcileMultipleSelection() async throws {
        let fixture = try Fixture()
        await fixture.start()
        for text in ["Alpha", "Beta", "Alpha two"] { await fixture.copy(text) }
        let ids = fixture.store.items.map(\.id)
        fixture.store.select(ids[0])
        fixture.store.moveSelection(by: 1, extending: true)
        fixture.store.moveSelection(by: 1, extending: true)
        #expect(fixture.store.selectedIDs == Set(ids))
        fixture.store.moveSelection(by: -1, extending: true)
        #expect(fixture.store.selectedIDs == Set(ids[0...1]))
        fixture.store.query = "Alpha"
        await fixture.store.flush()
        #expect(fixture.store.selectedIDs == [ids[0]])
        #expect(fixture.store.markedIDs == [ids[0]])
        fixture.store.moveSelection(by: 1)
        #expect(fixture.store.selectedIDs == [ids[0], ids[2]])
        #expect(fixture.store.markedIDs == [ids[0]])
        #expect(fixture.store.selectedID == ids[2])
        fixture.store.moveSelection(by: -1)
        #expect(fixture.store.selectedIDs == [ids[0]])
        fixture.store.select(ids[2])
        #expect(fixture.store.selectedIDs == [ids[2]])
        await fixture.cleanUp()
    }

    @Test(arguments: [false, true])
    func reopeningSelectsFirstRefreshedResult(retainsFilter: Bool) async throws {
        let suite = "PasketFilterTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = ClipboardFilterPreferences(defaults: defaults)
        preferences.select(retainsFilter ? .untilQuit : .never)
        let fixture = try Fixture(filterPreferences: preferences)
        await fixture.start()
        await fixture.copy("https://example.com/older")
        await fixture.copy("https://example.com/newer")
        let newestLink = try #require(fixture.store.items.first?.id)
        let newestText = String(repeating: "Latest text ", count: 80)
        await fixture.copy(newestText)
        let newestID = try #require(fixture.store.items.first?.id)
        fixture.store.prepareForPresentation()
        fixture.store.filter = .links
        fixture.store.query = "older"
        await fixture.store.flush()
        let oldSelection = try #require(fixture.store.selectedID)
        let searchLayout = fixture.store.historyLayout()
        #expect(searchLayout.entry(for: oldSelection)?.itemIndex == 0)
        #expect(searchLayout.entry(for: newestLink) == nil)
        fixture.store.invalidatePresentation()

        fixture.store.prepareForPresentation()
        #expect(fixture.store.historyLayout().entries.map(\.id) == searchLayout.entries.map(\.id))
        // SwiftUI reconciles selection when the query and filter change, before the reload finishes.
        fixture.store.reconcileSelection()
        await fixture.store.flush()

        #expect(fixture.store.historyLayout().entry(for: newestLink)?.itemIndex == (retainsFilter ? 0 : 1))
        #expect(fixture.store.selectedID == (retainsFilter ? newestLink : newestID))
        #expect(fixture.store.selectedID != oldSelection)
        #expect(fixture.store.selectedID == fixture.store.filteredItems.first?.id)
        #expect(fixture.store.selectedIDs.count == 1)
        #expect(fixture.store.markedIDs.isEmpty)
        #expect(fixture.store.selectedItem?.content == (retainsFilter ? "https://example.com/newer" : newestText))
        await fixture.cleanUp()
    }

    @Test(arguments: ["older", "zzzzzzz"])
    func dismissingSearchRestoresHistoryForReuse(query: String) async throws {
        let fixture = try Fixture()
        await fixture.start()
        await fixture.copy("Older match")
        let latest = String(repeating: "Recent text ", count: 80)
        await fixture.copy(latest)
        let store = fixture.store
        store.prepareForPresentation()
        store.sourceFilter = HistorySourceKey(try #require(store.items.last).source)
        store.query = query
        await store.flush()
        #expect(store.matchingCount == (query == "older" ? 1 : 0))

        store.invalidatePresentation()
        await store.flush()
        #expect(!store.isPresented)
        #expect(store.query.isEmpty && store.sourceFilter == nil)
        #expect(store.searchLevel == .literal && store.matchingCount == 2)
        #expect(store.selectedItem?.content == latest)
        let revision = store.historyRevision
        store.prepareForPresentation()
        #expect(!store.isSearching)
        #expect(store.selectedItem?.content == latest)
        store.invalidatePresentation()
        await store.flush()
        #expect(store.historyRevision == revision)
        await fixture.cleanUp()
    }

    @Test func copiesDuringHiddenSearchResetAppearOnReopen() async throws {
        let fixture = try Fixture()
        await fixture.start()
        await fixture.copy("Original")
        let store = fixture.store
        store.prepareForPresentation()
        store.query = "zzzzzzz"
        await store.flush()
        store.invalidatePresentation()
        await fixture.copy("Copied while hidden")
        let revision = store.historyRevision
        store.prepareForPresentation()
        #expect(!store.isSearching)
        #expect(store.matchingCount == 2)
        #expect(store.selectedItem?.content == "Copied while hidden")
        await store.flush()
        #expect(store.historyRevision == revision)
        await fixture.cleanUp()
    }

    @Test func newSearchSupersedesPendingResetOnQuickReopen() async throws {
        let fixture = try Fixture()
        await fixture.start()
        await fixture.copy("First note")
        await fixture.copy("Second note")
        let store = fixture.store
        store.prepareForPresentation()
        store.query = "zzzzzzz"
        store.invalidatePresentation()
        store.prepareForPresentation()
        store.query = "First"
        await store.flush()
        #expect(!store.isSearching)
        #expect(store.query == "First")
        #expect(store.matchingCount == 1)
        #expect(store.selectedItem?.content == "First note")
        await fixture.cleanUp()
    }

    @Test(arguments: [false, true], [false, true])
    func reopeningPreservesUserSelectionDuringReload(usesKeyboard: Bool, quickReopen: Bool) async throws {
        let fixture = try Fixture()
        await fixture.start()
        for text in ["Older match", "Newer match", "Latest entry"] { await fixture.copy(text) }
        if quickReopen { fixture.store.prepareForPresentation() }
        fixture.store.query = "match"
        await fixture.store.flush()
        let chosenID = try #require(fixture.store.items.last?.id)

        if quickReopen {
            fixture.store.invalidatePresentation()
            #expect(fixture.store.isSearching)
        }
        fixture.store.prepareForPresentation()
        if usesKeyboard {
            fixture.store.moveSelection(by: 1)
        } else {
            fixture.store.select(chosenID)
        }
        await fixture.store.flush()

        #expect(fixture.store.selectedID == chosenID)
        #expect(fixture.store.selectedIDs == [chosenID])
        await fixture.cleanUp()
    }

    @Test(arguments: [false, true])
    func reopeningRechecksThePreparedTypeFilter(changesPreference: Bool) async throws {
        let suite = "PasketFilterTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = ClipboardFilterPreferences(defaults: defaults)
        preferences.select(changesPreference ? .never : .oneMinute)
        let fixture = try Fixture(filterPreferences: preferences)
        await fixture.start()
        await fixture.copy("https://example.com")
        await fixture.copy("Latest text")
        let store = fixture.store
        store.prepareForPresentation()
        store.filter = .links
        store.query = "zzzzzzz"
        await store.flush()
        let closedAt = Date()
        store.invalidatePresentation(at: closedAt)
        await store.flush()
        #expect(store.matchingCount == (changesPreference ? 2 : 1))
        if changesPreference { preferences.select(.untilQuit) }

        store.prepareForPresentation(at: closedAt.addingTimeInterval(60))
        await store.flush()
        #expect(store.filter == (changesPreference ? .links : .all))
        #expect(store.selectedItem?.content == (changesPreference ? "https://example.com" : "Latest text"))
        await fixture.cleanUp()
    }

    @Test func filterMemoryStartsOnDismissalAndExpiresOnReopening() async throws {
        let suite = "PasketFilterTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let fixture = try Fixture(filterPreferences: ClipboardFilterPreferences(defaults: defaults))
        await fixture.start()
        await fixture.copy("https://example.com")
        await fixture.copy("Some text")
        let openedAt = Date(timeIntervalSinceReferenceDate: 1_000)
        fixture.store.prepareForPresentation(at: openedAt)
        fixture.store.filter = .links
        fixture.store.query = "no matching entry"
        await fixture.store.flush()

        let closedAt = openedAt.addingTimeInterval(600)
        fixture.store.invalidatePresentation(at: closedAt)
        fixture.store.prepareForPresentation(at: closedAt.addingTimeInterval(59.999))
        await fixture.store.flush()
        #expect(fixture.store.filter == .links)
        #expect(fixture.store.query.isEmpty)
        #expect(fixture.store.filteredItems.map(\.content) == ["https://example.com"])
        #expect(fixture.store.selectedItem?.kind == .link)

        let nextClose = closedAt.addingTimeInterval(100)
        fixture.store.invalidatePresentation(at: nextClose)
        fixture.store.invalidatePresentation(at: nextClose.addingTimeInterval(30))
        fixture.store.prepareForPresentation(at: nextClose.addingTimeInterval(60))
        await fixture.store.flush()
        #expect(fixture.store.filter == .all)
        #expect(fixture.store.filteredItems.count == 2)
        #expect(fixture.store.selectedID == fixture.store.filteredItems.first?.id)
        await fixture.cleanUp()
    }

    @Test func filterMemoryChangesApplyOnNextOpenAndActiveFilterDoesNotSurviveRelaunch() async throws {
        let suite = "PasketFilterTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = ClipboardFilterPreferences(defaults: defaults)
        let fixture = try Fixture(filterPreferences: preferences)
        await fixture.start()
        let closedAt = Date(timeIntervalSinceReferenceDate: 1_000)
        fixture.store.prepareForPresentation(at: closedAt.addingTimeInterval(-10))
        fixture.store.filter = .images
        fixture.store.invalidatePresentation(at: closedAt)
        preferences.select(.never)
        fixture.store.prepareForPresentation(at: closedAt.addingTimeInterval(1))
        #expect(fixture.store.filter == .all)

        preferences.select(.untilQuit)
        fixture.store.filter = .files
        fixture.store.invalidatePresentation(at: closedAt.addingTimeInterval(2))
        fixture.store.prepareForPresentation(at: closedAt.addingTimeInterval(86_400))
        #expect(fixture.store.filter == .files)
        await fixture.restart()
        fixture.store.prepareForPresentation()
        #expect(fixture.store.filterPreferences.memory == .untilQuit)
        #expect(fixture.store.filter == .all)
        await fixture.cleanUp()
    }

    #if DEBUG
    @Test func debugModeIsolatesSamplesAndPreservesRealHistory() async throws {
        let fixture = try Fixture()
        await fixture.start()
        await fixture.copy("Private clipboard content")
        let originalID = try #require(fixture.store.items.first?.id)
        fixture.store.query = "Private"
        fixture.store.filter = .text

        fixture.store.setDebugMode(true)
        #expect(fixture.store.query.isEmpty)
        #expect(fixture.store.filter == .all)
        #expect(!fixture.store.filteredItems.isEmpty)
        #expect(!fixture.store.displayedItems.contains { $0.id == originalID || $0.content.contains("Private") })
        #expect(fixture.store.selectedItem?.id == fixture.store.displayedItems.first?.id)
        #expect(!fixture.store.canCopySelection)
        #expect(await fixture.store.copySelection() == false)
        #expect(fixture.pasteboard.string(forType: .string) == "Private clipboard content")

        fixture.store.delete(originalID)
        fixture.store.clearHistory()
        await fixture.store.deleteUnavailableFiles()
        fixture.store.setPaused(true)
        await fixture.copy("Copied during screenshot mode")
        #expect(fixture.store.items.map(\.id) == [originalID])
        #expect(!fixture.store.isPaused)

        fixture.store.setDebugMode(false)
        #expect(fixture.store.selectedItem?.id == originalID)
        fixture.store.pollClipboard()
        await fixture.store.flush()
        #expect(fixture.store.items.map(\.id) == [originalID])
        await fixture.copy("Copied after screenshot mode")
        #expect(fixture.store.items.count == 2)
        await fixture.restart()
        #expect(!fixture.store.isDebugMode)
        #expect(fixture.store.items.map(\.content) == ["Copied after screenshot mode", "Private clipboard content"])
        await fixture.cleanUp()
    }

    @Test func debugSamplesSupportFiltersSearchAndImagePreviews() async throws {
        let fixture = try Fixture()
        await fixture.start()
        fixture.store.setPaused(true)
        fixture.store.setDebugMode(true)
        #expect(Set(fixture.store.displayedItems.map(\.kind)) == Set(ClipboardKind.allCases))
        fixture.store.query = "example.com"
        #expect(!fixture.store.filteredItems.isEmpty)
        #expect(fixture.store.filteredItems.allSatisfy { [.email, .link].contains($0.kind) })
        let days = fixture.store.historyLayout().entries.compactMap { entry -> Date? in
            if case .day(let day) = entry.id { return day }
            return nil
        }
        let matchingDays = Set(fixture.store.filteredItems.map { Calendar.current.startOfDay(for: $0.copiedAt) })
        #expect(days == matchingDays.sorted(by: >))
        fixture.store.query = "safari exmple"
        #expect(fixture.store.filteredItems.count == 3)
        #expect(fixture.store.filteredItems.allSatisfy { $0.kind == .link && $0.source.name == "Safari" })
        fixture.store.prepareForPresentation()
        fixture.store.filter = .images
        fixture.store.reconcileSelection()
        let image = try #require(fixture.store.selectedItem)
        await fixture.store.loadThumbnail(for: image)
        await fixture.store.loadPreview(for: image)
        #expect(fixture.store.thumbnails[image.id] != nil)
        #expect(fixture.store.previewImage != nil)
        #expect(fixture.store.previewID == image.id)
        #expect(fixture.store.unavailableItems.isEmpty)
        fixture.store.setDebugMode(false)
        #expect(fixture.store.previewImage == nil)
        #expect(fixture.store.displayedItems.isEmpty)
        #expect(fixture.store.isPaused)
        await fixture.copy("Still paused")
        #expect(fixture.store.items.isEmpty)
        await fixture.cleanUp()
    }
    #endif

    @Test func classificationRequiresAnEntireLinkOrEmail() {
        #expect(ClipboardItem.classify("https://example.com/path?q=1") == .link)
        #expect(ClipboardItem.classify(" \nhttps://example.com/path\n") == .link)
        #expect(ClipboardItem.classify("hello+test@example.com") == .email)
        #expect(ClipboardItem.classify("See https://example.com") == .text)
        #expect(ClipboardItem.classify("Contact hello@example.com today") == .text)
        #expect(ClipboardItem.classify("file:///tmp/example.txt") == .text)
        #expect(ClipboardItem.classify("bad..address@example.com") == .text)
    }

    @Test func legacyJSONMigratesOnceWithoutChangingItsContents() async throws {
        let fixture = try Fixture()
        let persistence = ClipboardPersistence(directory: fixture.directory)
        let image = try await persistence.importImage(Self.smallPNG(), source: .unknown, at: Date())
        let text = ClipboardItem.text(" \nhttps://example.com/path\n", source: .unknown, at: Date().addingTimeInterval(1))
        let history = ClipboardHistory(isPaused: true, items: [text, image])
        let legacyURL = fixture.directory.appendingPathComponent("history.json")
        var legacy = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(history)) as? [String: Any])
        legacy["authorizedFolders"] = [["path": fixture.directory.path, "name": "Legacy folder",
                                         "bookmark": "AQID", "isSecurityScoped": true]]
        let original = try JSONSerialization.data(withJSONObject: legacy)
        try original.write(to: legacyURL)
        await fixture.start()
        #expect(!fixture.store.isStorageBlocked)
        #expect(fixture.store.isPaused)
        #expect(fixture.store.items.map(\.id) == [text.id, image.id])
        #expect(fixture.store.copyStatistics.totalCount == 2)
        #expect(try await persistence.imageData(try #require(image.image)).isEmpty == false)
        #expect(try Data(contentsOf: legacyURL) == original)
        fixture.store.delete(text.id)
        await fixture.restart()
        #expect(fixture.store.items.map(\.id) == [image.id])
        #expect(fixture.store.copyStatistics.totalCount == 2)
        #expect(try Data(contentsOf: legacyURL) == original)
        await fixture.cleanUp()
    }

    @Test func fuzzySearchKeepsCopyTimeOrderAcrossPagesAndAfterReuse() async throws {
        let fixture = try Fixture()
        let persistence = ClipboardPersistence(directory: fixture.directory)
        let now = Date()
        let fuzzy = (0..<55).map { index in
            ClipboardItem.text(String(repeating: "z", count: 700) + " hello world \(index)",
                               source: .unknown, at: now.addingTimeInterval(-Double(index)))
        }
        let words = ClipboardItem.text("world before hlo", source: .unknown, at: now.addingTimeInterval(-86_400))
        let phrase = ClipboardItem.text("hlo world", source: .unknown, at: now.addingTimeInterval(-172_800))
        let distant = ClipboardItem.text("hxxxxlxxxxo world", source: .unknown, at: now)
        try await persistence.save(ClipboardHistory(items: [distant] + fuzzy + [words, phrase]))
        await fixture.start()
        #expect(!fixture.store.items.contains { $0.id == phrase.id })
        fixture.store.query = "hlo world"
        await fixture.store.flush()
        let expected = fuzzy + [words, phrase]
        #expect(fixture.store.items.map(\.id) == [words.id, phrase.id])
        #expect(fixture.store.searchLevel == .literal)
        #expect(fixture.store.matchingCount == 2)
        await fixture.store.loadBroaderMatches()
        #expect(fixture.store.searchLevel == .fuzzy)
        #expect(fixture.store.matchingCount == 57)
        #expect(!fixture.store.resultReferences.contains { $0.id == distant.id })
        await fixture.store.loadMore()
        #expect(fixture.store.items.map(\.id) == expected.map(\.id))
        #expect(!fixture.store.hasMoreItems)
        fixture.store.select(fuzzy.last!.id)
        await fixture.store.loadSelection()
        #expect(await fixture.store.copySelection())
        #expect(fixture.pasteboard.string(forType: .string) == fuzzy.last!.content)
        await fixture.store.flush()
        #expect(fixture.store.items.prefix(3).map(\.id) == [fuzzy.last!.id, fuzzy[0].id, fuzzy[1].id])
        fixture.store.query = " \t\n"
        await fixture.store.flush()
        #expect(fixture.store.items.first?.id == fuzzy.last!.id)
        #expect(fixture.store.matchingCount == 58)
        await fixture.cleanUp()
    }

    @Test func searchExpansionInsertsNewerMatchesBeforeExistingResultsAcrossPages() async throws {
        let fixture = try Fixture()
        let persistence = ClipboardPersistence(directory: fixture.directory)
        let now = Date()
        let contents = ["lxxp", "lxp", "**LOKI_PHRASE**", "help"]
        let items = contents.enumerated().map { index, content in
            ClipboardItem.text(content, source: .unknown, at: now.addingTimeInterval(-Double(index) * 86_400))
        }
        try await persistence.save(ClipboardHistory(items: items))
        var loaded: [UUID] = []
        for offset in stride(from: 0, to: items.count, by: 2) {
            let page = try await persistence.page(query: "lp", limit: 2, offset: offset)
            #expect(page.matchingCount == 4)
            loaded.append(contentsOf: page.items.map(\.id))
        }
        #expect(loaded == items.map(\.id))
        await fixture.start()
        fixture.store.query = "lp"
        await fixture.store.flush()
        #expect(fixture.store.filteredItems.map(\.id) == [items[3].id])
        await fixture.store.loadBroaderMatches()
        #expect(fixture.store.searchLevel == .initials)
        #expect(fixture.store.filteredItems.map(\.id) == [items[2].id, items[3].id])
        await fixture.store.loadBroaderMatches()
        #expect(fixture.store.filteredItems.map(\.id) == loaded)
        #expect(fixture.store.historyLayout().entry(for: items[3].id)?.itemIndex == 3)
        #expect(fixture.store.selectedID == items[3].id)
        #expect(!fixture.store.canLoadBroaderMatches)
        fixture.store.query = "lxp"
        await fixture.store.flush()
        #expect(fixture.store.searchLevel == .literal)
        #expect(fixture.store.filteredItems.map(\.id) == [items[1].id])
        await fixture.cleanUp()
    }

    @Test func progressiveSearchScansWholeLevelsBeforePagingAndPreservesSelection() async throws {
        let fixture = try Fixture()
        let now = Date()
        let literals = (0..<65).map { ClipboardItem.text("help \($0)", source: .unknown, at: now) }
        let initials = ClipboardItem.text("Loki Phrase", source: .unknown, at: now.addingTimeInterval(-1))
        let fuzzy = ClipboardItem.text("lxp", source: .unknown, at: now.addingTimeInterval(1))
        try await ClipboardPersistence(directory: fixture.directory).save(ClipboardHistory(items: [fuzzy] + literals + [initials]))
        await fixture.start()
        fixture.store.query = "lp"
        await fixture.store.flush()
        #expect(fixture.store.searchLevel == .literal)
        #expect(fixture.store.resultReferences.count == 65)
        #expect(fixture.store.items.count == 50)
        let ordinaryOrder = fixture.store.resultReferences.map(\.id)
        await fixture.store.loadMore()
        #expect(fixture.store.items.count == 65)
        #expect(fixture.store.searchLevel == .literal)
        fixture.store.selectedID = ordinaryOrder.last
        fixture.store.moveSelection(by: 1)
        await fixture.store.flush()
        #expect(fixture.store.searchLevel == .initials)
        #expect(fixture.store.selectedID == initials.id)
        #expect(fixture.store.resultReferences.map(\.id) == ordinaryOrder + [initials.id])
        await fixture.store.loadBroaderMatches()
        #expect(fixture.store.selectedID == initials.id)
        #expect(fixture.store.resultReferences.map(\.id) == [fuzzy.id] + ordinaryOrder + [initials.id])
        #expect(Set(fixture.store.resultReferences.map(\.id)).count == 67)
        await fixture.cleanUp()
    }

    @Test func emptyLevelsFallThroughAndObsoleteExpansionCannotReplaceANewQuery() async throws {
        let fixture = try Fixture()
        let initials = ClipboardItem.text("Loki Phrase", source: .unknown, at: .now)
        let fuzzy = ClipboardItem.text("hello", source: .unknown, at: .now)
        try await ClipboardPersistence(directory: fixture.directory).save(ClipboardHistory(items: [initials, fuzzy]))
        await fixture.start()
        fixture.store.query = "hlo"
        await fixture.store.flush()
        #expect(fixture.store.searchLevel == .fuzzy)
        #expect(fixture.store.items.map(\.id) == [fuzzy.id])
        fixture.store.query = "lp"
        await fixture.store.flush()
        #expect(fixture.store.searchLevel == .initials)
        #expect(fixture.store.items.map(\.id) == [initials.id])
        let expansion = Task { await fixture.store.loadBroaderMatches() }
        await Task.yield()
        fixture.store.query = "hello"
        await expansion.value
        await fixture.store.flush()
        #expect(fixture.store.searchLevel == .literal)
        #expect(fixture.store.items.map(\.id) == [fuzzy.id])
        fixture.store.filter = .files
        await fixture.store.flush()
        #expect(fixture.store.resultReferences.isEmpty)
        #expect(!fixture.store.canLoadBroaderMatches)
        await fixture.cleanUp()
    }

    @Test func keywordSearchCombinesSourceAndBodyAndRespectsTypeFilters() async throws {
        let fixture = try Fixture()
        let persistence = ClipboardPersistence(directory: fixture.directory)
        let source = ClipboardSource(name: "Safari", bundleIdentifier: "com.apple.Safari")
        let text = ClipboardItem.text("Quarterly report", source: source, at: Date())
        let link = ClipboardItem.text("https://example.com/report", source: source, at: Date())
        try await persistence.save(ClipboardHistory(items: [link, text]))
        let page = try await persistence.page(query: "safari rpt", filter: .links)
        #expect(page.items.map(\.id) == [link.id])
        #expect(page.matchingCount == 1)
        #expect(page.totalCount == 2)
        #expect(try await persistence.page(query: "com.apple report").matchingCount == 2)
        #expect(try await persistence.page(query: "safari absent").matchingCount == 0)
        await fixture.cleanUp()
    }

    @Test func pagesLoadSummariesAndSearchUnloadedFullBodies() async throws {
        let fixture = try Fixture()
        let now = Date()
        let items = (0..<125).map { index in
            ClipboardItem.text(String(repeating: "a", count: 700) + " tail-\(index)-café-中文-%_",
                               source: .unknown, at: now.addingTimeInterval(-Double(index)))
        }
        try await ClipboardPersistence(directory: fixture.directory).save(ClipboardHistory(items: items))
        await fixture.start()
        #expect(fixture.store.totalCount == 125)
        #expect(fixture.store.items.count == 50)
        #expect(fixture.store.items.allSatisfy { $0.content.count == 500 })
        #expect(fixture.store.selectedItem?.content == items[0].content)
        await fixture.store.loadMore()
        #expect(fixture.store.items.count == 100)
        #expect(Set(fixture.store.items.map(\.id)).count == 100)
        fixture.store.query = "TAIL-124-CAFE-中文-%_"
        await fixture.store.flush()
        #expect(fixture.store.filteredItems.map(\.id) == [items[124].id])
        #expect(fixture.store.totalCount == 125)
        #expect(await fixture.store.copySelection())
        #expect(fixture.pasteboard.string(forType: .string) == items[124].content)
        await fixture.store.flush()
        fixture.store.query = ""
        await fixture.store.flush()
        #expect(fixture.store.items.count == 50)
        #expect(fixture.store.items.first?.id == items[124].id)
        await fixture.cleanUp()
    }

    @Test(arguments: [false, true])
    func searchPublishesFullDetailsBeforeFinishing(keepsSelection: Bool) async throws {
        let fixture = try Fixture()
        let now = Date()
        let first = ClipboardItem.text(String(repeating: "a", count: 700) + " shared first",
                                       source: .unknown, at: now)
        let second = ClipboardItem.text(String(repeating: "b", count: 800) + " shared second",
                                        source: .unknown, at: now.addingTimeInterval(-1))
        try await ClipboardPersistence(directory: fixture.directory).save(ClipboardHistory(items: [first, second]))
        await fixture.start()
        let store = fixture.store
        let expected = keepsSelection ? first : second
        store.query = keepsSelection ? "shared" : "second"
        #expect(store.isSearching)
        withObservationTracking {
            _ = store.isSearching
        } onChange: {
            MainActor.assumeIsolated {
                #expect(store.selectedItem?.id == expected.id)
                #expect(store.selectedItem?.content == expected.content)
            }
        }
        await store.flush()
        #expect(!store.isSearching)
        #expect(store.selectedItem?.content == expected.content)
        #expect(store.items.allSatisfy { $0.content.count == 500 })
        await fixture.cleanUp()
    }

    @Test func pasteStaysAvailableDuringSearchAndCopiesTheLatestResult() async throws {
        let fixture = try Fixture()
        await fixture.start()
        let text = String(repeating: "a", count: 700) + " target"
        await fixture.copy(text)
        await fixture.copy("previous selection")
        fixture.store.selectedID = fixture.store.items.first?.id
        #expect(fixture.store.selectedItem?.content == "previous selection")

        fixture.store.query = "previous"
        fixture.store.query = "target"
        #expect(fixture.store.isSearching)
        #expect(fixture.store.canCopySelection)
        #expect(await fixture.store.copySelection())
        #expect(fixture.pasteboard.string(forType: .string) == text)
        #expect(!fixture.store.isSearching)
        await fixture.cleanUp()
    }

    @Test func pasteDuringSearchDoesNotCopyWhenTheLatestResultsAreEmpty() async throws {
        let fixture = try Fixture()
        await fixture.start()
        await fixture.copy("previous selection")
        let changeCount = fixture.pasteboard.changeCount

        fixture.store.query = "no matching item"
        #expect(fixture.store.isSearching)
        #expect(fixture.store.canCopySelection)
        #expect(await fixture.store.copySelection() == false)
        #expect(fixture.pasteboard.changeCount == changeCount)
        #expect(!fixture.store.canCopySelection)
        #expect(!fixture.store.isCopying)
        await fixture.cleanUp()
    }

    @Test func repeatingAnUnloadedItemPreservesItsIdentity() async throws {
        let fixture = try Fixture()
        let now = Date()
        let items = (0..<75).map {
            ClipboardItem.text("Item \($0)", source: .unknown, at: now.addingTimeInterval(-Double($0)))
        }
        try await ClipboardPersistence(directory: fixture.directory).save(ClipboardHistory(items: items))
        await fixture.start()
        #expect(!fixture.store.items.contains { $0.id == items[74].id })
        await fixture.copy(items[74].content)
        #expect(fixture.store.totalCount == 75)
        #expect(fixture.store.items.first?.id == items[74].id)
        await fixture.store.loadMore()
        #expect(fixture.store.items.count == 75)
        #expect(Set(fixture.store.items.map(\.id)).count == 75)
        #expect(!fixture.store.hasMoreItems)
        await fixture.cleanUp()
    }

    @Test func keyboardNavigationLoadsTheNextPage() async throws {
        let fixture = try Fixture()
        let now = Date()
        let items = (0..<65).map {
            ClipboardItem.text("Item \($0)", source: .unknown, at: now.addingTimeInterval(-Double($0)))
        }
        try await ClipboardPersistence(directory: fixture.directory).save(ClipboardHistory(items: items))
        await fixture.start()
        fixture.store.selectedID = items[49].id
        fixture.store.moveSelection(by: 1)
        await fixture.store.flush()
        #expect(fixture.store.selectedID == items[50].id)
        #expect(fixture.store.items.count == 65)
        #expect(!fixture.store.hasMoreItems)
        await fixture.cleanUp()
    }

    @Test func deletingAPendingDuplicateUsesItsFingerprint() async throws {
        let fixture = try Fixture()
        let persistence = ClipboardPersistence(directory: fixture.directory)
        let original = ClipboardItem.text("Repeated", source: .unknown, at: Date())
        let repeated = ClipboardItem.text("Repeated", source: .unknown, at: Date())
        try await persistence.apply([.upsert(original)])
        try await persistence.apply([.upsert(repeated), .deleteFingerprint(repeated.fingerprint)])
        #expect(try await persistence.page().totalCount == 0)
        await fixture.cleanUp()
    }

    @Test func visualCopySelectsOnlyTheNewFirstEntryBeforeAnImmediatePaste() async throws {
        let fixture = try Fixture()
        let store = fixture.store
        await fixture.start()
        let selection = "👩🏽‍💻 你好\nsecond line"
        let original = String(repeating: "x", count: 550) + selection + " suffix"
        await fixture.copy(original)
        await fixture.copy("other marked item")
        store.prepareForPresentation()
        await store.flush()
        store.toggleSelectionMark()
        store.moveSelection(by: 1)
        await store.loadSelection()
        #expect(store.selectedIDs.count == 2)
        #expect(store.selectableTextItem?.content == original)
        #expect(store.copyTextSelection(selection))
        #expect(store.selectedItem?.content == selection)
        #expect(store.markedIDs.isEmpty)
        #expect(store.selectedIDs.count == 1)
        #expect(fixture.pasteboard.string(forType: .string) == selection)
        #expect(await store.copySelection())
        #expect(fixture.pasteboard.string(forType: .string) == selection)
        store.pollClipboard()
        await store.flush()
        #expect(store.totalCount == 3)
        #expect(store.selectedID == store.resultReferences.first?.id)
        #expect(store.selectedItem?.content == selection)
        await fixture.restart()
        #expect(fixture.store.items.first?.content == selection)
        #expect(fixture.store.totalCount == 3)
        await fixture.cleanUp()
    }

    @Test func visualCopyResolvesDuplicatesOutsideTheCurrentSearchAndTypeFilter() async throws {
        let fixture = try Fixture()
        let store = fixture.store
        await fixture.start()
        await fixture.copy("example.org")
        let existing = try #require(store.items.first?.id)
        await fixture.copy("https://example.org/notes")
        store.prepareForPresentation()
        store.query = "notes"
        store.filter = .links
        await store.flush()
        #expect(store.items.count == 1)
        let link = try #require(store.selectableTextItem)
        store.sourceFilter = HistorySourceKey(link.source)
        await store.flush()
        #expect(store.copyTextSelection("example.org"))
        #expect(await store.copySelection())
        await store.flush()
        #expect(store.query.isEmpty)
        #expect(store.filter == .all)
        #expect(store.sourceFilter == HistorySourceKey(link.source))
        #expect(store.items.map(\.id) == [existing, link.id])
        #expect(store.selectedID == existing)
        #expect(fixture.pasteboard.string(forType: .string) == "example.org")
        #expect(store.copyTextSelection("example.org"))
        await store.flush()
        #expect(store.selectedID == existing)
        #expect(store.totalCount == 2)
        await fixture.cleanUp()
    }

    @Test func visualCopyRespectsMaskingExclusionsAndConcealedMarkers() async throws {
        let fixture = try Fixture()
        let store = fixture.store
        await fixture.start()
        fixture.write("concealed text")
        #expect(fixture.pasteboard.setData(Data(), forType: .concealed))
        store.pollClipboard()
        await store.flush()
        let initial = fixture.pasteboard.changeCount
        #expect(!store.canSelectText)
        #expect(!store.copyTextSelection("text"))
        store.captureFilters.maskPasswords = false
        #expect(store.canSelectText)
        store.captureFilters.skipPasswords = true
        #expect(!store.copyTextSelection("text"))
        #expect(fixture.pasteboard.changeCount == initial)
        store.captureFilters.skipPasswords = false
        #expect(store.copyTextSelection("text"))
        #expect(fixture.pasteboard.types?.contains(.concealed) == true)
        await store.flush()
        #expect(store.selectedItem?.isConcealed == true)
        store.captureFilters.maskPasswords = true
        #expect(!store.canSelectText)
        await fixture.cleanUp()
    }

    @Test func copyingPreviewTextKeepsTheOriginalImagePasteable() async throws {
        let fixture = try Fixture()
        await fixture.start()
        let png = try Self.smallPNG()
        fixture.pasteboard.clearContents()
        fixture.pasteboard.setData(png, forType: .png)
        fixture.store.pollClipboard()
        await fixture.store.flush()
        let image = try #require(fixture.store.selectedItem)

        #expect(!fixture.store.canSelectText)
        #expect(!fixture.store.copyTextSelection("image"))
        #expect(fixture.store.copyImagePreviewText("端口已使用 EADDRINUSE"))
        #expect(fixture.pasteboard.string(forType: .string) == "端口已使用 EADDRINUSE")
        fixture.store.pollClipboard()
        await fixture.store.flush()
        #expect(fixture.store.items.map(\.id) == [image.id])
        #expect(fixture.store.selectedItem?.copiedAt == image.copiedAt)
        #expect(await fixture.store.copySelection())
        #expect(fixture.pasteboard.data(forType: .png) != nil)
        #expect(fixture.pasteboard.string(forType: .string) == nil)
        await fixture.cleanUp()
    }

    @Test func imageOCRKeepsExistingImagesOptInAndOnlyUsesItsTextForLiteralMatches() async throws {
        let fixture = try Fixture()
        let persistence = ClipboardPersistence(directory: fixture.directory)
        let older = try await persistence.importImage(Self.smallPNG(), source: .unknown, at: .now)
        try await persistence.apply([.upsert(older)])
        #expect(try await !persistence.imageOCRStatus().isEnabled)
        #expect(try await persistence.setImageOCREnabled(true).unindexedCount == 1)
        try await persistence.apply([.touch(older.id, .now)])
        #expect(try await persistence.nextImageOCRJob(includeBackfill: true) == nil)
        #expect(try await persistence.startImageOCRBackfill().backfillRemaining == 1)
        #expect(try await persistence.setImageOCRBackfillPaused(true).isBackfillPaused)

        let source = ClipboardSource(name: "Terminal", bundleIdentifier: "com.apple.Terminal")
        let newer = try await persistence.importImage(Self.smallPNG(width: 12), source: source, at: .now)
        try await persistence.apply([.upsert(newer)])
        let next = try await persistence.nextImageOCRJob(includeBackfill: true)
        let job = try #require(next)
        #expect(job.id == newer.id)
        #expect(!job.isBackfill)
        #expect(try await persistence.finishImageOCR(.text("Error: EADDRINUSE\nÉchec réseau"), for: job))
        #expect(try await persistence.page(query: "terminal echec", filter: .images, level: .literal).items.map(\.id) == [newer.id])
        #expect(try await persistence.page(query: "eaddrinuse", level: .initials).items.map(\.id) == [newer.id])
        #expect(try await persistence.page(query: "eaddriuse", level: .fuzzy).items.isEmpty)
        #expect(try await persistence.item(newer.id)?.content == newer.content)
        try await persistence.apply([.upsert(newer)])
        #expect(try await persistence.nextImageOCRJob(includeBackfill: true) == nil)

        let reopened = ClipboardPersistence(directory: fixture.directory)
        #expect(try await reopened.imageOCRStatus().isBackfillPaused)
        #expect(try await reopened.page(query: "eaddrinuse").matchingCount == 1)
        #expect(try await !reopened.setImageOCRBackfillPaused(false).isBackfillPaused)
        let backfill = try await reopened.nextImageOCRJob(includeBackfill: true)
        let olderJob = try #require(backfill)
        #expect(olderJob.id == older.id)
        #expect(olderJob.isBackfill)
        #expect(try await reopened.finishImageOCR(.failed, for: olderJob))
        #expect(try await reopened.imageOCRStatus().unindexedCount == 1)
        #expect(try await reopened.nextImageOCRJob(includeBackfill: true) == nil)
        #expect(try await reopened.startImageOCRBackfill().backfillRemaining == 1)
        let pendingRetry = try await reopened.nextImageOCRJob(includeBackfill: true)
        let retry = try #require(pendingRetry)
        #expect(try await reopened.finishImageOCR(.text(""), for: retry))
        #expect(try await reopened.imageOCRStatus().backfillRemaining == 0)
        #expect(try await reopened.imageOCRStatus().unindexedCount == 0)
        #expect(try await reopened.nextImageOCRJob(includeBackfill: true) == nil)
        await fixture.cleanUp()
    }

    @Test func imageOCRDoesNotRestoreDeletedOrOptedOutText() async throws {
        let fixture = try Fixture()
        let persistence = ClipboardPersistence(directory: fixture.directory)
        _ = try await persistence.setImageOCREnabled(true)
        let png = try Self.smallPNG()
        let first = try await persistence.importImage(png, source: .unknown, at: .now)
        try await persistence.apply([.upsert(first)])
        let pending = try await persistence.nextImageOCRJob(includeBackfill: false)
        let oldJob = try #require(pending)
        _ = try await persistence.setImageOCREnabled(false)
        _ = try await persistence.setImageOCREnabled(true)
        try await persistence.apply([.upsert(first)])
        #expect(try await !persistence.finishImageOCR(.text("Obsolete"), for: oldJob))
        let replacement = try await persistence.nextImageOCRJob(includeBackfill: false)
        let currentJob = try #require(replacement)
        #expect(try await persistence.finishImageOCR(.text("Available"), for: currentJob))
        #expect(try await persistence.page(query: "available", level: .literal).matchingCount == 1)
        let image = try #require(first.image)
        try FileManager.default.removeItem(at: currentJob.imageURL)
        #expect(try await persistence.invalidateImageOCR(id: first.id, image: image))
        #expect(try await persistence.page(query: "available", level: .literal).matchingCount == 0)
        let recopy = try await persistence.importImage(png, source: .unknown, at: .now)
        try await persistence.apply([.upsert(recopy)])
        #expect(try await !persistence.invalidateImageOCR(id: first.id, image: image))
        let restored = try await persistence.nextImageOCRJob(includeBackfill: false)
        let restoredJob = try #require(restored)
        #expect(restoredJob.id == first.id)
        #expect(try await !persistence.finishImageOCR(.unavailable, for: restoredJob))
        try await persistence.apply([.delete(first.id)])
        #expect(try await !persistence.finishImageOCR(.text("Late write"), for: restoredJob))
        #expect(try await persistence.page().totalCount == 0)
        await fixture.cleanUp()
    }

    @Test func sqliteVersionOneUpgradesHistoryWithImageOCRDisabled() async throws {
        let fixture = try Fixture()
        let persistence = ClipboardPersistence(directory: fixture.directory)
        let saved = ClipboardItem.text("Existing history", source: .unknown, at: .now)
        try await persistence.save(ClipboardHistory(isPaused: true, items: [saved]))
        do {
            let database = try ClipboardDatabase(url: fixture.directory.appendingPathComponent("history.sqlite"))
            try database.transaction {
                try database.execute("DROP INDEX items_image_ocr_queue")
                try database.execute("DROP TABLE image_ocr_settings")
                try database.execute("ALTER TABLE items DROP COLUMN ocr_state")
                try database.execute("ALTER TABLE items DROP COLUMN ocr_token")
                try database.execute("ALTER TABLE items DROP COLUMN ocr_text")
                try database.execute("PRAGMA user_version = 1")
            }
        }
        let reopened = ClipboardPersistence(directory: fixture.directory)
        let history = try await reopened.load()
        #expect(history.isPaused)
        #expect(history.items.map(\.id) == [saved.id])
        #expect(try await reopened.page(query: "existing").items.map(\.id) == [saved.id])
        #expect(try await !reopened.imageOCRStatus().isEnabled)
        await fixture.cleanUp()
    }

    @Test(arguments: [false, true])
    func mediaImportedAndClearedInOneTransactionIsCollected(commitFirst: Bool) async throws {
        let fixture = try Fixture()
        let persistence = ClipboardPersistence(directory: fixture.directory)
        let png = try Self.smallPNG()
        let first = try await persistence.importImage(png, source: .unknown, at: Date())
        if commitFirst { try await persistence.apply([.upsert(first), .completeImageImport(first.id)]) }
        // A second in-flight capture of the same pixels still needs these files.
        let second = try await persistence.importImage(png, source: .unknown, at: Date())
        if commitFirst { try await persistence.apply([.settings(isPaused: false)]) }
        let image = try #require(first.image)
        try await persistence.apply([.upsert(first), .completeImageImport(first.id), .clear])
        #expect(try await persistence.imageData(image).isEmpty == false)
        try await persistence.discardImportedImage(second)
        await #expect(throws: ClipboardStorageError.self) { try await persistence.imageData(image) }
        await fixture.cleanUp()
    }

    @Test func equalTimestampsHaveStablePagesAndQueryChangesDiscardOlderResults() async throws {
        let fixture = try Fixture()
        let now = Date()
        let items = (0..<110).map { ClipboardItem.text("Item \($0)", source: .unknown, at: now) }
        try await ClipboardPersistence(directory: fixture.directory).save(ClipboardHistory(items: items))
        await fixture.start()
        await fixture.store.loadMore()
        await fixture.store.loadMore()
        #expect(fixture.store.items.map(\.id) == items.map(\.id))
        fixture.store.query = "Item 1"
        fixture.store.query = "Item 109"
        fixture.store.filter = .links
        fixture.store.filter = .text
        await fixture.store.flush()
        #expect(fixture.store.items.map(\.id) == [items[109].id])
        #expect(!fixture.store.isSearching)
        fixture.store.clearHistory()
        await fixture.restart()
        #expect(fixture.store.totalCount == 0)
        await fixture.cleanUp()
    }

    @Test func databaseMutationsAreIncrementalAndRollBackTogether() async throws {
        let fixture = try Fixture()
        let persistence = ClipboardPersistence(directory: fixture.directory)
        let first = ClipboardItem.text("First", source: .unknown, at: Date())
        let second = ClipboardItem.text("Second", source: .unknown, at: Date())
        try await persistence.save(ClipboardHistory(items: [first]))
        let database = try ClipboardDatabase(url: fixture.directory.appendingPathComponent("history.sqlite"))
        try database.execute("""
            CREATE TRIGGER protect_existing_item BEFORE UPDATE ON items
            WHEN old.id = '\(first.id.uuidString)'
            BEGIN SELECT RAISE(ABORT, 'Unchanged rows must not be rewritten'); END
            """)
        try await persistence.apply([.upsert(second)])
        var invalid = ClipboardItem.text("Invalid", source: .unknown, at: Date())
        invalid.kind = .image
        await #expect(throws: ClipboardStorageError.self) {
            try await persistence.apply([.delete(first.id), .upsert(invalid)])
        }
        #expect(try await persistence.page().totalCount == 2)
        #expect(try await persistence.item(first.id)?.content == "First")
        await fixture.cleanUp()
    }

    @Test func corruptAndFutureDatabasesArePreservedWithoutFallingBackToJSON() async throws {
        for future in [false, true] {
            let fixture = try Fixture()
            let url = fixture.directory.appendingPathComponent("history.sqlite")
            if future {
                let database = try ClipboardDatabase(url: url)
                try database.execute("PRAGMA user_version = 99")
            } else {
                try Data("Invalid database".utf8).write(to: url)
            }
            let original = try Data(contentsOf: url)
            try JSONEncoder().encode(ClipboardHistory()).write(to: fixture.directory.appendingPathComponent("history.json"))
            await fixture.start()
            #expect(fixture.store.isStorageBlocked)
            #expect(!fixture.store.copyStatistics.isInitialized)
            await fixture.copy("Must not overwrite")
            #expect(try Data(contentsOf: url) == original)
            await fixture.cleanUp()
        }
    }

    @Test func textHashingAndSearchPreserveEmbeddedNulls() async throws {
        let fixture = try Fixture()
        let persistence = ClipboardPersistence(directory: fixture.directory)
        let text = "Before\0After 中文"
        let item = ClipboardItem.text(text, source: .unknown, at: Date())
        try await persistence.apply([.upsert(item)])
        #expect(try await persistence.page(query: "After 中文").items.map(\.id) == [item.id])
        #expect(try await persistence.item(item.id)?.content == text)
        await fixture.cleanUp()
    }

    @Test func startupDoesNotImportTheExistingClipboard() async throws {
        let fixture = try Fixture()
        fixture.write("Existing content")
        await fixture.start()
        fixture.store.pollClipboard()
        await fixture.store.flush()
        #expect(fixture.store.items.isEmpty)
        await fixture.cleanUp()
    }

    @Test func whitespaceOnlyCopiesAreSkippedAndTextWhitespaceIsPreserved() async throws {
        let fixture = try Fixture()
        await fixture.start()
        let text = " \t\n  Keep this indentation  \r\n "
        await fixture.copy(text)
        let original = try #require(fixture.store.selectedItem)
        for whitespace in ["", "   ", "\t", "\n\r\n", " \t\r\n ", "\u{00A0}\u{2003}\u{3000}"] {
            await fixture.copy(whitespace)
            #expect(fixture.store.totalCount == 1)
            #expect(fixture.store.selectedItem?.id == original.id)
            #expect(fixture.pasteboard.string(forType: .string) == whitespace)
            #expect(fixture.store.notice == nil)
        }
        await fixture.restart()
        #expect(fixture.store.totalCount == 1)
        #expect(fixture.store.selectedItem?.content == text)
        await fixture.cleanUp()
    }

    @Test func textLimitsCountCharactersAndLeaveTheClipboardUntouched() async throws {
        let fixture = try Fixture()
        await fixture.start()
        let accepted = String(repeating: "👩🏽‍💻", count: 2_000)
        await fixture.copy(accepted)
        #expect(fixture.store.selectedItem?.content == accepted)
        #expect(fixture.store.items.first?.content.count == 500)
        let oversized = accepted + "x"
        await fixture.copy(oversized)
        #expect(fixture.store.items.count == 1)
        #expect(fixture.store.notice?.contains(2_000.formatted()) == true)
        #expect(fixture.pasteboard.string(forType: .string) == oversized)
        await fixture.cleanUp()
    }

    @Test func changingTheTextLimitAppliesToNewCapturesAndPreservesSavedText() async throws {
        let fixture = try Fixture()
        await fixture.start()
        var settings = fixture.store.retentionSettings
        settings.maximumTextCharacters = 2_001
        #expect(await fixture.store.applyRetention(settings) == nil)
        let accepted = String(repeating: "👩🏽‍💻", count: 2_001)
        await fixture.copy(accepted)
        let id = try #require(fixture.store.selectedItem?.id)
        #expect(fixture.store.selectedItem?.content == accepted)
        await fixture.copy(accepted + "x")
        #expect(fixture.store.totalCount == 1)
        #expect(fixture.store.notice?.contains(2_001.formatted()) == true)

        settings.maximumTextCharacters = 10
        #expect(await fixture.store.applyRetention(settings) == nil)
        await fixture.restart()
        #expect(fixture.store.retentionSettings.maximumTextCharacters == 10)
        await fixture.copy("eleven chars")
        #expect(fixture.store.totalCount == 1)
        #expect(fixture.store.notice?.contains("10") == true)
        await fixture.copy("1234567890")
        #expect(fixture.store.totalCount == 2)
        fixture.store.selectedID = id
        #expect(await fixture.store.copySelection())
        await fixture.store.flush()
        #expect(fixture.pasteboard.string(forType: .string) == accepted)
        #expect(fixture.store.storageError == nil)
        await fixture.cleanUp()
    }

    @Test func repeatedContentKeepsItsIdentityAndMovesToTheTop() async throws {
        let fixture = try Fixture()
        await fixture.start()
        await fixture.copy("first\n  keep whitespace")
        let original = try #require(fixture.store.items.first)
        await fixture.copy("second")
        fixture.store.selectedID = fixture.store.items.first?.id
        let selection = fixture.store.selectedID
        await fixture.copy(original.content)
        #expect(fixture.store.items.count == 2)
        #expect(fixture.store.items.first?.id == original.id)
        #expect(fixture.store.items.first!.copiedAt >= original.copiedAt)
        #expect(fixture.store.selectedID == selection)
        await fixture.copy(original.content + " ")
        #expect(fixture.store.items.count == 3)
        await fixture.cleanUp()
    }

    @Test func searchUsesTheFullBodyAndFiltersByDetectedType() async throws {
        let fixture = try Fixture()
        await fixture.start()
        let text = String(repeating: "a", count: 600) + " hidden-tail"
        await fixture.copy(text)
        await fixture.copy("https://example.com")
        await fixture.copy("test@example.com")
        fixture.store.query = "hidden-tail"
        await fixture.store.flush()
        fixture.store.reconcileSelection()
        #expect(fixture.store.filteredItems.count == 1)
        #expect(fixture.store.selectedItem?.content == text)
        #expect(await fixture.store.copySelection())
        #expect(fixture.pasteboard.string(forType: .string) == text)
        fixture.store.pollClipboard()
        await fixture.store.flush()
        #expect(fixture.store.totalCount == 3)
        fixture.store.query = ""
        fixture.store.filter = .links
        await fixture.store.flush()
        fixture.store.reconcileSelection()
        #expect(fixture.store.filteredItems.map(\.kind) == [.link])
        fixture.store.filter = .emails
        await fixture.store.flush()
        fixture.store.reconcileSelection()
        #expect(fixture.store.filteredItems.map(\.kind) == [.email])
        await fixture.cleanUp()
    }

    @Test func pausePersistsAndResumeDoesNotBackfill() async throws {
        let fixture = try Fixture()
        await fixture.start()
        await fixture.copy("saved")
        fixture.store.setPaused(true)
        await fixture.copy("paused copy")
        await fixture.restart()
        #expect(fixture.store.isPaused)
        #expect(fixture.store.items.map(\.content) == ["saved"])
        fixture.write("another paused copy")
        fixture.store.setPaused(false)
        fixture.store.pollClipboard()
        await fixture.store.flush()
        #expect(fixture.store.items.map(\.content) == ["saved"])
        await fixture.copy("new copy")
        #expect(fixture.store.items.map(\.content) == ["new copy", "saved"])
        await fixture.cleanUp()
    }

    @Test func deleteAndClearSurviveRestartWithoutChangingTheClipboard() async throws {
        let fixture = try Fixture()
        await fixture.start()
        await fixture.copy("first")
        await fixture.copy("second")
        let id = try #require(fixture.store.items.last?.id)
        fixture.store.delete(id)
        await fixture.restart()
        #expect(fixture.store.items.map(\.content) == ["second"])
        fixture.store.clearHistory()
        await fixture.restart()
        #expect(fixture.store.items.isEmpty)
        #expect(fixture.pasteboard.string(forType: .string) == "second")
        await fixture.cleanUp()
    }

    @Test func deletionDoesNotDiscardAnUnrelatedQueuedCopy() async throws {
        let fixture = try Fixture()
        await fixture.start()
        await fixture.copy("delete this")
        let id = try #require(fixture.store.items.first?.id)
        fixture.write("keep this new copy")
        fixture.store.pollClipboard()
        fixture.store.delete(id)
        await fixture.store.flush()
        #expect(fixture.store.items.map(\.content) == ["keep this new copy"])
        fixture.write("keep this new copy")
        fixture.store.pollClipboard()
        fixture.store.delete(try #require(fixture.store.items.first?.id))
        await fixture.store.flush()
        #expect(fixture.store.items.isEmpty)
        await fixture.cleanUp()
    }

    @Test func transientAndGeneratedContentIsSkipped() async throws {
        let fixture = try Fixture()
        await fixture.start()
        for type in ["org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType",
                     "de.petermaurer.TransientPasteboardType",
                     "com.typeit4me.clipping", "Pasteboard generator type"] {
            fixture.write("Do not store this")
            fixture.pasteboard.setData(Data(), forType: NSPasteboard.PasteboardType(type))
            fixture.store.pollClipboard()
            await fixture.store.flush()
            #expect(fixture.store.items.isEmpty)
        }
        #expect(fixture.store.copyStatistics.totalCount == 0)
        await fixture.copy("123456")
        #expect(fixture.store.items.map(\.content) == ["123456"])
        await fixture.cleanUp()
    }

    @Test(arguments: ["org.nspasteboard.ConcealedType", "com.agilebits.onepassword"])
    func markedTextIsSavedMaskedAndPastedVerbatimByDefault(marker: String) async throws {
        let fixture = try Fixture()
        await fixture.start()
        let original = "123456"
        fixture.write(original)
        #expect(fixture.pasteboard.setData(Data(), forType: .init(marker)))
        #expect(fixture.pasteboard.setString("com.apple.Passwords", forType: .init("org.nspasteboard.source")))
        fixture.store.pollClipboard()
        await fixture.restart()
        let store = fixture.store
        store.prepareForPresentation()
        await store.flush()
        let item = try #require(store.selectedItem)
        #expect(store.toasts.current?.source == .password)
        #expect(item.content == original)
        #expect(store.captureFilters.displayTitle(for: item) == "***")
        #expect(store.pasteQueue.start([item]))
        #expect(store.nextPasteTitle == "***")
        #expect(await store.copySelection())
        #expect(fixture.pasteboard.string(forType: .string) == original)
        #expect(fixture.pasteboard.types?.contains(.concealed) == true)
        await store.flush()
        await fixture.copy("a note")
        store.select(try #require(store.items.first?.id))
        store.select(item.id, command: true)
        #expect(await store.copySelection(separator: .space))
        #expect(fixture.pasteboard.string(forType: .string) == "a note " + original)
        #expect(fixture.pasteboard.types?.contains(.concealed) == true)
        await fixture.cleanUp()
    }

    @Test func aConfidentialRepeatKeepsItsMaskWhenTheSameTextIsCopiedAgain() async throws {
        let fixture = try Fixture()
        await fixture.start()
        let original = "000123"
        await fixture.copy(original)
        let id = try #require(fixture.store.items.first?.id)
        fixture.store.select(id)
        await fixture.store.flush()
        #expect(fixture.store.selectedItem?.passwordMask == nil)
        fixture.write(original)
        #expect(fixture.pasteboard.setData(Data(), forType: .concealed))
        fixture.store.pollClipboard()
        await fixture.store.flush()
        #expect(fixture.store.selectedItem?.passwordMask == "***")
        // A search can hide the previous record when the unmarked repeat arrives.
        fixture.store.query = "unrelated"
        await fixture.store.flush()
        #expect(fixture.store.items.isEmpty)
        await fixture.copy(original)
        await fixture.restart()
        #expect(fixture.store.items.count == 1)
        #expect(fixture.store.items.first?.id == id)
        #expect(fixture.store.items.first?.passwordMask == "***")
        await fixture.cleanUp()
    }

    @Test func truncatedSummariesUseTheEndsOfTheOriginalConfidentialText() async throws {
        let fixture = try Fixture()
        await fixture.start()
        let original = "Abc" + String(repeating: "q", count: 510) + "xyz"
        fixture.write(original)
        #expect(fixture.pasteboard.setData(Data(), forType: .concealed))
        fixture.store.pollClipboard()
        await fixture.restart()
        let item = try #require(fixture.store.items.first)
        #expect(item.content.count == 500)
        #expect(item.passwordMask == "Abc***xyz")
        fixture.store.select(item.id)
        #expect(await fixture.store.copySelection())
        #expect(fixture.pasteboard.string(forType: .string) == original)
        await fixture.cleanUp()
    }

    @Test func passwordHintWaitsForHistoryAndAppearsOnlyOnceWithoutIncludingTheCopy() async throws {
        let fixture = try Fixture()
        await fixture.start()
        let password = "Abc!2345xyz"
        await fixture.copy("ordinary text")
        await fixture.copy(password)
        #expect(fixture.store.toasts.current == nil)
        await fixture.restart()
        fixture.store.prepareForPresentation()
        let hint = try #require(fixture.store.toasts.current)
        #expect(hint.source == .password)
        #expect(!hint.message.contains(password))
        #expect(!hint.title.contains(password))
        #expect(hint.action == .reviewHistory)
        fixture.store.invalidatePresentation()
        #expect(fixture.store.toasts.current == nil)
        await fixture.restart()
        fixture.store.prepareForPresentation()
        await fixture.copy("More!123456")
        #expect(fixture.store.toasts.current == nil)
        await fixture.cleanUp()
    }

    @Test func passwordMaskOnlyChangesPresentationAcrossPinsQueueAndCombinedPaste() async throws {
        let fixture = try Fixture()
        await fixture.start()
        let original = "  Abc!2345xyz\n"
        let masked = "Abc***xyz"
        let store = fixture.store
        store.prepareForPresentation()
        await fixture.copy("a note")
        fixture.write(original)
        store.pollClipboard()
        store.captureFilters.maskPasswords = false
        store.captureFilters.maskPasswords = true
        await store.flush()
        #expect(store.toasts.current?.source == .password)
        let item = try #require(store.items.first)
        #expect(item.content == original)
        #expect(store.captureFilters.displayTitle(for: item) == masked)
        let note = try #require(store.items.last)
        #expect(store.captureFilters.displayTitle(for: note) == "a note")
        store.select(item.id)
        let pin = try #require(await store.pinSelection()?.first?.content)
        guard case .password(let value) = pin else { Issue.record("Expected a password pin"); return }
        #expect(value == original)
        #expect(store.pasteQueue.start([item]))
        #expect(store.nextPasteTitle == masked)
        store.captureFilters.maskPasswords = false
        #expect(store.nextPasteTitle == item.title)
        #expect(store.captureFilters.displayTitle(for: item) == item.title)
        store.captureFilters.maskPasswords = true
        #expect(store.nextPasteTitle == masked)
        let pasted = await store.pasteQueue.advance(copy: { id, isCurrent in
            guard await store.copyItem(id, isCurrent: isCurrent) else { return nil }
            return store.copiedChangeCount
        }, paste: { _ in fixture.pasteboard.string(forType: .string) == original })
        #expect(pasted)
        await store.flush()
        store.select(item.id)
        store.select(note.id, command: true)
        #expect(await store.copySelection(separator: .space))
        #expect(fixture.pasteboard.string(forType: .string) == original + " a note")
        store.captureFilters.maskPasswords = false
        await fixture.restart()
        #expect(!fixture.store.captureFilters.maskPasswords)
        fixture.store.captureFilters.maskPasswords = true
        fixture.store.select(item.id)
        #expect(await fixture.store.copySelection())
        #expect(fixture.pasteboard.string(forType: .string) == original)
        await fixture.cleanUp()
    }

    @Test func passwordFilterKeepsCollectionRunningAndRespectsOtherExclusions() async throws {
        let fixture = try Fixture()
        await fixture.start()
        await fixture.copy("before")
        fixture.store.captureFilters.add([.init(name: "Passwords", bundleIdentifier: "com.apple.Passwords")])
        fixture.store.captureFilters.skipPasswords = true
        await fixture.restart()
        #expect(fixture.store.captureFilters.skipPasswords)
        #expect(!fixture.store.isPaused)
        fixture.store.prepareForPresentation()
        fixture.write("confidential")
        #expect(fixture.pasteboard.setData(Data(), forType: .init("org.nspasteboard.ConcealedType")))
        fixture.store.pollClipboard()
        await fixture.copy("Zp2r9!Ls64qA")
        await fixture.copy("ordinary copy")
        await fixture.copy("https://example.com/Doc?id=42")
        #expect(fixture.store.items.map(\.content) == ["https://example.com/Doc?id=42", "ordinary copy", "before"])
        #expect(fixture.store.copyStatistics.totalCount == 3)
        #expect(fixture.store.toasts.current == nil)

        fixture.write("Abc!2345")
        fixture.store.captureFilters.skipPasswords = false
        fixture.store.pollClipboard()
        await fixture.store.flush()
        #expect(fixture.store.copyStatistics.totalCount == 3)
        await fixture.copy("Zp2r9!Ls64qA")
        fixture.write("excluded app")
        #expect(fixture.pasteboard.setString("com.apple.Passwords", forType: .init("org.nspasteboard.source")))
        fixture.store.pollClipboard()
        await fixture.restart()
        #expect(!fixture.store.captureFilters.skipPasswords)
        #expect(fixture.store.items.first?.content == "Zp2r9!Ls64qA")
        #expect(fixture.store.totalCount == 4)
        #expect(fixture.store.copyStatistics.totalCount == 4)
        await fixture.cleanUp()
    }

    @Test func excludedCopiesLeaveNoHistoryStatisticsOrReplayAfterRemoval() async throws {
        let fixture = try Fixture()
        await fixture.start()
        let app = ClipboardCaptureFilters.Application(name: "Example Vault", bundleIdentifier: "test.Vault")
        let marker = NSPasteboard.PasteboardType("org.nspasteboard.source")
        await fixture.copy("saved")
        let originalDate = fixture.store.items.first?.copiedAt
        fixture.store.captureFilters.add([app])
        await fixture.restart()
        #expect(fixture.store.captureFilters.excludesApp("test.vault"))

        // A matching repeat must not refresh a saved entry or affect its original source.
        fixture.write("saved")
        #expect(fixture.pasteboard.setString("test.vault", forType: marker))
        fixture.store.pollClipboard()
        await fixture.store.flush()
        #expect(fixture.store.items.first?.copiedAt == originalDate)

        let first = NSPasteboardItem()
        let second = NSPasteboardItem()
        first.setString("ordinary", forType: .string)
        first.setString("test.editor", forType: marker)
        second.setString("private", forType: .string)
        second.setString("test.vault", forType: marker)
        fixture.pasteboard.clearContents()
        #expect(fixture.pasteboard.writeObjects([first, second]))
        fixture.store.pollClipboard()
        await fixture.store.flush()

        fixture.write("not polled yet")
        #expect(fixture.pasteboard.setString("test.vault", forType: marker))
        fixture.store.captureFilters.remove(app)
        fixture.store.pollClipboard()
        await fixture.restart()
        #expect(!fixture.store.captureFilters.excludesApp("test.vault"))
        #expect(fixture.store.items.map(\.content) == ["saved"])
        #expect(fixture.store.copyStatistics.totalCount == 1)
        #expect(fixture.pasteboard.string(forType: .string) == "not polled yet")

        fixture.write("new copy")
        #expect(fixture.pasteboard.setString("test.vault", forType: marker))
        fixture.store.pollClipboard()
        await fixture.store.flush()
        #expect(fixture.store.items.map(\.content) == ["new copy", "saved"])
        #expect(fixture.store.copyStatistics.totalCount == 2)
        await fixture.cleanUp()
    }

    @Test func sourceMetadataAndIdentitySurvivePersistence() async throws {
        let fixture = try Fixture()
        let item = ClipboardItem.text("source test", source: ClipboardSource(name: "Test Editor", bundleIdentifier: "test.editor"), at: Date())
        try await ClipboardPersistence(directory: fixture.directory).save(ClipboardHistory(items: [item]))
        await fixture.start()
        #expect(fixture.store.items.first?.id == item.id)
        #expect(fixture.store.items.first?.source.bundleIdentifier == "test.editor")
        fixture.store.query = "Test Editor"
        await fixture.store.flush()
        #expect(fixture.store.filteredItems.count == 1)
        await fixture.cleanUp()
    }

    @Test func corruptedHistoryIsPreservedAndCollectionStops() async throws {
        let fixture = try Fixture()
        let url = fixture.directory.appendingPathComponent("history.json")
        let damaged = Data("{ broken history".utf8)
        try damaged.write(to: url)
        await fixture.start()
        #expect(fixture.store.isStorageBlocked)
        #expect(fixture.store.storageError != nil)
        await fixture.copy("must not overwrite")
        fixture.store.clearHistory()
        await fixture.store.flush()
        #expect(try Data(contentsOf: url) == damaged)
        await fixture.cleanUp()
    }

    @Test func unsupportedHistoryVersionIsPreserved() async throws {
        let fixture = try Fixture()
        let url = fixture.directory.appendingPathComponent("history.json")
        try JSONEncoder().encode(ClipboardHistory(version: 99)).write(to: url)
        let original = try Data(contentsOf: url)
        await fixture.start()
        #expect(fixture.store.isStorageBlocked)
        #expect(fixture.store.storageError?.contains("newer version") == true)
        #expect(try Data(contentsOf: url) == original)
        await fixture.cleanUp()
    }

    @Test func retentionKeepsTheNewest2026Records() async throws {
        let fixture = try Fixture()
        let items = (0..<2_027).map {
            ClipboardItem.text("Item \($0)", source: .unknown, at: Date().addingTimeInterval(-Double($0)))
        }
        try await ClipboardPersistence(directory: fixture.directory).save(ClipboardHistory(items: items))
        await fixture.start()
        #expect(fixture.store.totalCount == 2_026)
        #expect(fixture.store.items.count == 50)
        #expect(fixture.store.items.first?.content == "Item 0")
        let persistence = ClipboardPersistence(directory: fixture.directory)
        #expect(try await persistence.page(limit: 1, offset: 2_025).items.last?.content == "Item 2025")
        await fixture.copy("newest")
        await fixture.restart()
        #expect(fixture.store.totalCount == 2_026)
        #expect(fixture.store.items.first?.content == "newest")
        #expect(try await persistence.page(limit: 1, offset: 2_025).items.last?.content == "Item 2024")
        await fixture.cleanUp()
    }

    @Test func imagesHaveRealThumbnailsAndCanBeCopiedAfterRestart() async throws {
        let fixture = try Fixture()
        await fixture.start()
        let png = try Self.smallPNG()
        fixture.pasteboard.clearContents()
        fixture.pasteboard.setData(png, forType: .png)
        fixture.store.pollClipboard()
        await fixture.store.flush()
        let item = try #require(fixture.store.items.first)
        #expect(item.kind == .image)
        #expect(item.image?.width == 8)
        #expect(item.image?.height == 6)
        await fixture.store.loadThumbnail(for: item)
        #expect(fixture.store.thumbnails[item.id] != nil)
        await fixture.restart()
        #expect(await fixture.store.copySelection())
        #expect(fixture.pasteboard.data(forType: .png) != nil)
        fixture.store.pollClipboard()
        await fixture.store.flush()
        #expect(fixture.store.items.count == 1)
        fixture.store.clearHistory()
        await fixture.store.flush()
        let files = try FileManager.default.contentsOfDirectory(atPath: fixture.directory.appendingPathComponent("Images").path)
        #expect(files.isEmpty)
        await fixture.cleanUp()
    }

    @Test(arguments: [false, true])
    func animatedGIFKeepsItsOriginalDataAfterRestart(hasPNGRepresentation: Bool) async throws {
        let fixture = try Fixture()
        await fixture.start()
        let gif = try Self.animatedGIF()
        let gifSource = try #require(CGImageSourceCreateWithData(gif as CFData, nil))
        try #require(CGImageSourceGetCount(gifSource) == 2)
        let gifType = NSPasteboard.PasteboardType(UTType.gif.identifier)
        let clipboardItem = NSPasteboardItem()
        try #require(clipboardItem.setData(gif, forType: gifType))
        if hasPNGRepresentation {
            let png = try Self.smallPNG()
            try #require(clipboardItem.setData(png, forType: .png))
        }
        fixture.pasteboard.clearContents()
        try #require(fixture.pasteboard.writeObjects([clipboardItem]))
        fixture.store.pollClipboard()
        await fixture.store.flush()
        let captured = try #require(fixture.store.selectedItem)
        #expect(captured.kind == .image)

        fixture.pasteboard.clearContents()
        await fixture.restart()
        let restored = try #require(fixture.store.selectedItem)
        #expect(restored.id == captured.id)
        let image = try #require(restored.image)
        #expect(try await fixture.store.imageData(for: image) == gif)
        let persistence = ClipboardPersistence(directory: fixture.directory)
        let thumbnail = try await persistence.imageData(image, thumbnail: true)
        let thumbnailSource = try #require(CGImageSourceCreateWithData(thumbnail as CFData, nil))
        #expect(CGImageSourceGetCount(thumbnailSource) == 1)
        await fixture.store.loadPreview(for: restored)
        #expect(fixture.store.previewImage != nil)
        let animation = try #require(fixture.store.previewAnimatedImage)
        let bitmap = try #require(animation.representations.first as? NSBitmapImageRep)
        #expect(bitmap.value(forProperty: .frameCount) as? Int == 2)
        await fixture.store.loadPreview(for: nil)
        #expect(fixture.store.previewAnimatedImage == nil)
        #expect(await fixture.store.copySelection())
        #expect(fixture.pasteboard.data(forType: gifType) == gif)

        fixture.store.clearHistory()
        await fixture.store.flush()
        let images = try FileManager.default.contentsOfDirectory(atPath: fixture.directory.appendingPathComponent("Images").path)
        #expect(images.isEmpty)
        await fixture.cleanUp()
    }

    @Test func gifFileReferenceSupportsAnimatedPreview() async throws {
        let fixture = try Fixture()
        await fixture.start()
        let url = fixture.directory.appendingPathComponent("Animated.GIF")
        try Self.animatedGIF().write(to: url)
        fixture.pasteboard.clearContents()
        try #require(fixture.pasteboard.writeObjects([url as NSURL]))
        fixture.store.pollClipboard()
        await fixture.store.flush()
        let item = try #require(fixture.store.selectedItem)
        #expect(item.kind == .file)
        await fixture.store.loadThumbnail(for: item)
        #expect(fixture.store.thumbnails[item.id] != nil)
        #expect(fixture.store.previewAnimatedImage == nil)
        await fixture.store.loadPreview(for: item)
        #expect(fixture.store.previewAnimatedImage != nil)
        if case .image(_, let animation) = await fixture.store.pinSelection()?.first?.content {
            #expect(animation === fixture.store.previewAnimatedImage)
        } else { Issue.record("Expected an animated image pin") }
        #expect(await fixture.store.copySelection())
        let copied = fixture.pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        #expect(copied?.first?.resolvingSymlinksInPath() == url.resolvingSymlinksInPath())
        #expect(!FileManager.default.fileExists(atPath: fixture.directory.appendingPathComponent("Images").path))
        await fixture.cleanUp()
    }

    @Test(arguments: [false, true])
    func screenshotFileHasPreviewsWithoutSavingACopy(hasImageRepresentation: Bool) async throws {
        let fixture = try Fixture()
        await fixture.start()
        let png = try Self.smallPNG()
        let screenshotURL = fixture.directory.appendingPathComponent("Temporary Screenshot.png")
        try png.write(to: screenshotURL)
        fixture.pasteboard.clearContents()
        fixture.pasteboard.writeObjects([screenshotURL as NSURL])
        if hasImageRepresentation {
            fixture.pasteboard.setData(png, forType: .png)
        }
        fixture.store.pollClipboard()
        await fixture.store.flush()
        let item = try #require(fixture.store.selectedItem)
        #expect(item.kind == .file)
        #expect(item.files.first?.path == screenshotURL.resolvingSymlinksInPath().path)
        #expect(item.image == nil)
        #expect(fixture.store.imageToSave(for: item) == nil)
        try fixture.store.revealFiles(for: item) { urls in
            #expect(urls.map { $0.resolvingSymlinksInPath() } == [screenshotURL.resolvingSymlinksInPath()])
        }
        fixture.store.filter = .images
        await fixture.store.flush()
        fixture.store.reconcileSelection()
        #expect(fixture.store.filteredItems.map(\.id) == [item.id])
        fixture.store.filter = .files
        await fixture.store.flush()
        #expect(fixture.store.filteredItems.map(\.id) == [item.id])
        await fixture.store.loadThumbnail(for: item)
        await fixture.store.loadPreview(for: item)
        #expect(fixture.store.thumbnails[item.id] != nil)
        #expect(fixture.store.previewImage != nil)
        #expect(await fixture.store.copySelection())
        let copied = fixture.pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        #expect(copied?.map { $0.resolvingSymlinksInPath() } == [screenshotURL.resolvingSymlinksInPath()])
        #expect(!FileManager.default.fileExists(atPath: fixture.directory.appendingPathComponent("Images").path))
        try FileManager.default.removeItem(at: screenshotURL)
        await fixture.store.refreshFileAvailability()
        #expect(fixture.store.thumbnails[item.id] == nil)
        #expect(fixture.store.previewImage == nil)
        await fixture.restart()
        let restored = try #require(fixture.store.selectedItem)
        #expect(restored.id == item.id)
        await fixture.store.loadThumbnail(for: restored)
        await fixture.store.loadPreview(for: restored)
        #expect(fixture.store.thumbnails[restored.id] == nil)
        #expect(fixture.store.previewImage == nil)
        #expect(fixture.store.missingPreviews.contains(restored.id))
        #expect(!fixture.store.canCopySelection)
        await fixture.cleanUp()
    }

    @Test func existingImageFileReferencesHavePreviewsWithoutMigration() async throws {
        let fixture = try Fixture()
        let url = fixture.directory.appendingPathComponent("Legacy Screenshot.png")
        try Self.smallPNG().write(to: url)
        let source = ClipboardSource(name: "Screenshot Tool", bundleIdentifier: "test.screenshot")
        let item = ClipboardItem(kind: .file, title: url.lastPathComponent, content: url.path, source: source,
                                 copiedAt: Date(), fingerprint: "legacy-image-file", files: [ClipboardFileAccess.capture(url)])
        try await ClipboardPersistence(directory: fixture.directory).save(ClipboardHistory(items: [item]))
        await fixture.start()
        let restored = try #require(fixture.store.selectedItem)
        #expect(restored.kind == .file)
        #expect(restored.id == item.id)
        #expect(restored.source.bundleIdentifier == source.bundleIdentifier)
        #expect(restored.copiedAt == item.copiedAt)
        fixture.store.filter = .images
        await fixture.store.flush()
        #expect(fixture.store.filteredItems.map(\.id) == [item.id])
        await fixture.restart()
        await fixture.store.loadThumbnail(for: try #require(fixture.store.selectedItem))
        await fixture.store.loadPreview(for: fixture.store.selectedItem)
        #expect(fixture.store.thumbnails[item.id] != nil)
        #expect(fixture.store.previewImage != nil)
        #expect(await fixture.store.copySelection())
        #expect(!FileManager.default.fileExists(atPath: fixture.directory.appendingPathComponent("Images").path))
        await fixture.cleanUp()
    }

    @Test func expiredLegacyScreenshotReferencesKeepAnUnavailablePreview() async throws {
        let fixture = try Fixture()
        let path = fixture.directory.appendingPathComponent("Expired Screenshot.png").path
        let file = ClipboardFile(path: path, name: "Expired Screenshot.png")
        let item = ClipboardItem(kind: .file, title: file.name, content: path, source: .unknown,
                                 copiedAt: Date(), fingerprint: "expired-image-file", files: [file])
        try await ClipboardPersistence(directory: fixture.directory).save(ClipboardHistory(items: [item]))
        await fixture.start()
        #expect(fixture.store.selectedItem?.hasImagePreview == true)
        await fixture.store.loadThumbnail(for: item)
        await fixture.store.loadPreview(for: item)
        #expect(fixture.store.thumbnails[item.id] == nil)
        #expect(fixture.store.previewImage == nil)
        #expect(fixture.store.missingPreviews.contains(item.id))
        #expect(!fixture.store.canCopySelection)
        await fixture.cleanUp()
    }

    @Test func multipleImageFilesRemainAGroupOfFileReferences() async throws {
        let fixture = try Fixture()
        await fixture.start()
        let urls = ["First.png", "Second.png"].map { fixture.directory.appendingPathComponent($0) }
        for url in urls { try Self.smallPNG().write(to: url) }
        fixture.pasteboard.clearContents()
        fixture.pasteboard.writeObjects(urls as [NSURL])
        fixture.store.pollClipboard()
        await fixture.store.flush()
        #expect(fixture.store.selectedItem?.kind == .file)
        #expect(fixture.store.selectedItem?.files.count == 2)
        #expect(fixture.store.selectedItem?.hasImagePreview == false)
        #expect(await fixture.store.copySelection())
        await fixture.cleanUp()
    }

    @Test func imageSizeLimitDoesNotSaveOversizedPayloads() async throws {
        let fixture = try Fixture()
        await fixture.start()
        fixture.pasteboard.clearContents()
        fixture.pasteboard.setData(Data(repeating: 0, count: ClipboardLimits.imageBytes + 1), forType: .png)
        fixture.store.pollClipboard()
        await fixture.store.flush()
        #expect(fixture.store.items.isEmpty)
        #expect(fixture.store.notice?.contains("20 MB") == true)
        await fixture.cleanUp()
    }

    @Test(arguments: [false, true])
    func thumbnailFailureDoesNotPreventPreviewingOrCopyingTheOriginalImage(corruptThumbnail: Bool) async throws {
        let fixture = try Fixture()
        await fixture.start()
        fixture.pasteboard.clearContents()
        fixture.pasteboard.setData(try Self.smallPNG(), forType: .png)
        fixture.store.pollClipboard()
        await fixture.store.flush()
        let item = try #require(fixture.store.items.first)
        let image = try #require(item.image)
        let thumbnailURL = fixture.directory.appendingPathComponent("Images").appendingPathComponent(image.thumbnailName)
        if corruptThumbnail {
            try Data("Invalid thumbnail".utf8).write(to: thumbnailURL)
        } else {
            try FileManager.default.removeItem(at: thumbnailURL)
        }
        await fixture.store.loadThumbnail(for: item)
        #expect(fixture.store.thumbnails[item.id] == nil)
        await fixture.store.loadPreview(for: item)
        #expect(fixture.store.previewID == item.id)
        #expect(fixture.store.previewImage != nil)
        #expect(!fixture.store.missingPreviews.contains(item.id))
        #expect(fixture.store.canCopySelection)
        #expect(fixture.store.imageToSave(for: item) == image)
        #expect(await fixture.store.copySelection())
        try FileManager.default.removeItem(at: fixture.directory.appendingPathComponent("Images").appendingPathComponent(image.fileName))
        #expect(await fixture.store.copySelection() == false)
        #expect(fixture.store.unavailableItems.contains(item.id))
        #expect(fixture.store.imageToSave(for: item) == nil)
        await fixture.cleanUp()
    }

    @Test func previewLinksWaitForTheMatchingFullItemWithoutChangingPasteSelection() async throws {
        let fixture = try Fixture()
        await fixture.start()
        let address = "https://example.com/" + String(repeating: "a", count: 600) + "?page=3#result"
        await fixture.copy(address)
        await fixture.copy("Selected text")
        await fixture.restart()
        let store = fixture.store
        let summary = try #require(store.items.last)
        #expect(summary.content.count < address.count)
        #expect(ClipboardItem.classify(summary.content) == .link)
        let selected = store.selectedID
        #expect(store.previewDetail(for: summary) == nil)
        let hovered = try #require(await store.loadHoverDetail(for: summary))
        #expect(store.previewDetail(for: summary, hoverDetail: hovered)?.previewURL?.absoluteString == address)
        var stale = hovered
        stale.copiedAt = stale.copiedAt.addingTimeInterval(-1)
        #expect(store.previewDetail(for: summary, hoverDetail: stale) == nil)
        #expect(store.selectedID == selected)

        store.selectedID = summary.id
        #expect(store.previewDetail(for: summary) == nil)
        await store.loadSelection()
        #expect(store.previewDetail(for: summary)?.previewURL?.absoluteString == address)
        await fixture.cleanUp()
    }

    @Test func hoveringLoadsFullTextAndImagesWithoutChangingPasteSelection() async throws {
        let fixture = try Fixture()
        await fixture.start()
        let fullText = String(repeating: "History content ", count: 80)
        await fixture.copy(fullText)
        fixture.pasteboard.clearContents()
        fixture.pasteboard.setData(try Self.smallPNG(width: 18), forType: .png)
        fixture.store.pollClipboard()
        await fixture.store.flush()
        await fixture.copy("Paste this")
        await fixture.restart()
        fixture.store.prepareForPresentation()
        let rows = fixture.store.items
        try #require(rows.count == 3)
        fixture.store.toggleSelectionMark()
        let selected = fixture.store.selectedIDs
        let marked = fixture.store.markedIDs
        #expect(rows[2].content.count < fullText.count)
        #expect(await fixture.store.loadHoverDetail(for: rows[2])?.content == fullText)
        await fixture.store.loadPreview(for: rows[1])
        #expect(fixture.store.previewImage?.size.width == 18)
        #expect(fixture.store.previewID == rows[1].id)
        #expect(fixture.store.selectedItem?.content == "Paste this")
        #expect(fixture.store.selectedIDs == selected)
        #expect(fixture.store.markedIDs == marked)
        await fixture.cleanUp()
    }

    @Test func previewUsesTheOriginalWithBoundedResolutionAndClearsOnSelectionChange() async throws {
        let fixture = try Fixture()
        await fixture.start()
        fixture.pasteboard.clearContents()
        fixture.pasteboard.setData(try Self.smallPNG(width: 2_000, height: 1_000), forType: .png)
        fixture.store.pollClipboard()
        await fixture.store.flush()
        let item = try #require(fixture.store.selectedItem)
        await fixture.store.loadThumbnail(for: item)
        await fixture.store.loadPreview(for: item)
        let thumbnail = try #require(fixture.store.thumbnails[item.id])
        let preview = try #require(fixture.store.previewImage)
        #expect(thumbnail.size.width == 480)
        #expect(preview.size.width == 1_600)
        #expect(preview.size.height == 800)
        await fixture.copy("Select text instead")
        fixture.store.selectedID = fixture.store.items.first?.id
        await fixture.store.loadPreview(for: fixture.store.selectedItem)
        #expect(fixture.store.previewID == nil)
        #expect(fixture.store.previewImage == nil)
        fixture.store.selectedID = item.id
        await fixture.store.loadPreview(for: item)
        fixture.store.delete(item.id)
        #expect(fixture.store.previewImage == nil)
        await fixture.cleanUp()
    }

    @Test func missingOriginalReportsPreviewFailureEvenWhenThumbnailExists() async throws {
        let fixture = try Fixture()
        await fixture.start()
        fixture.pasteboard.clearContents()
        fixture.pasteboard.setData(try Self.smallPNG(), forType: .png)
        fixture.store.pollClipboard()
        await fixture.store.flush()
        let item = try #require(fixture.store.selectedItem)
        let image = try #require(item.image)
        await fixture.store.loadThumbnail(for: item)
        try FileManager.default.removeItem(at: fixture.directory.appendingPathComponent("Images").appendingPathComponent(image.fileName))
        await fixture.store.loadPreview(for: item)
        #expect(fixture.store.thumbnails[item.id] != nil)
        #expect(fixture.store.previewImage == nil)
        #expect(fixture.store.missingPreviews.contains(item.id))
        #expect(fixture.store.unavailableItems.contains(item.id))
        #expect(!fixture.store.canCopySelection)
        await fixture.cleanUp()
    }

    @Test func imageBudgetRetainsTheNewestFiveHundredMegabytes() async throws {
        let fixture = try Fixture()
        let items = (0..<26).map { index in
            let hash = ClipboardItem.digest(Data("Image \(index)".utf8))
            return ClipboardItem(kind: .image, title: "Image \(index)", content: "8 × 6", source: .unknown,
                                 copiedAt: Date().addingTimeInterval(-Double(index)), fingerprint: "image:" + hash,
                                 image: ClipboardImage(fileName: hash + ".png", thumbnailName: hash + ".thumb.png",
                                                       byteCount: ClipboardLimits.imageBytes, thumbnailByteCount: 0, width: 8, height: 6))
        }
        try await ClipboardPersistence(directory: fixture.directory).save(ClipboardHistory(items: items))
        await fixture.start()
        #expect(fixture.store.items.count == 25)
        #expect(fixture.store.imageStorageBytes == ClipboardRetention.default.maximumImageBytes)
        #expect(fixture.store.items.last?.title == "Image 24")
        await fixture.cleanUp()
    }

    @Test func failedDeletionSaveKeepsMediaUntilRetrySucceeds() async throws {
        let fixture = try Fixture()
        await fixture.start()
        fixture.pasteboard.clearContents()
        fixture.pasteboard.setData(try Self.smallPNG(), forType: .png)
        fixture.store.pollClipboard()
        await fixture.store.flush()
        let item = try #require(fixture.store.items.first)
        let image = try #require(item.image)
        let historyURL = fixture.directory.appendingPathComponent("history.sqlite")
        let imageURL = fixture.directory.appendingPathComponent("Images").appendingPathComponent(image.fileName)
        let original = try Data(contentsOf: historyURL)
        try FileManager.default.removeItem(at: historyURL)
        try FileManager.default.createDirectory(at: historyURL, withIntermediateDirectories: false)
        fixture.store.delete(item.id)
        await fixture.store.flush()
        #expect(fixture.store.storageError != nil)
        #expect(fixture.store.toasts.current?.action == .retryStorage)
        #expect(FileManager.default.fileExists(atPath: imageURL.path))
        let text = String(repeating: "a", count: 900) + " unsaved tail"
        await fixture.copy(text)
        #expect(fixture.store.selectedItem?.content == text)
        try FileManager.default.removeItem(at: historyURL)
        try original.write(to: historyURL)
        await fixture.store.retryStorage()
        #expect(fixture.store.storageError == nil)
        #expect(!fixture.store.toasts.messages.contains { $0.source == .storage })
        #expect(!FileManager.default.fileExists(atPath: imageURL.path))
        #expect(fixture.store.items.count == 1)
        #expect(fixture.store.selectedItem?.content == text)
        #expect(await fixture.store.copySelection())
        #expect(fixture.pasteboard.string(forType: .string) == text)
        await fixture.cleanUp()
    }

    @Test func pendingImageImportsAreProtectedFromUnrelatedSaves() async throws {
        let fixture = try Fixture()
        let persistence = ClipboardPersistence(directory: fixture.directory)
        let item = try await persistence.importImage(Self.smallPNG(), source: .unknown, at: Date())
        let image = try #require(item.image)
        try await persistence.save(ClipboardHistory())
        #expect(try await persistence.imageData(image).isEmpty == false)
        try await persistence.save(ClipboardHistory(items: [item]))
        try await persistence.save(ClipboardHistory())
        await #expect(throws: ClipboardStorageError.self) { try await persistence.imageData(image) }
        await fixture.cleanUp()
    }

    @Test func revealingPreviewFilesChecksEveryOriginalWithoutWritingThePasteboard() async throws {
        let fixture = try Fixture()
        await fixture.start()
        let urls = ["First.txt", "Second.txt"].map { fixture.directory.appendingPathComponent($0) }
        for url in urls { try Data("File content".utf8).write(to: url) }
        fixture.pasteboard.clearContents()
        fixture.pasteboard.writeObjects(urls as [NSURL])
        fixture.store.pollClipboard()
        await fixture.store.flush()
        let item = try #require(fixture.store.items.first)
        await fixture.copy("Keep this selection")
        let selected = fixture.store.selectedID
        let changeCount = fixture.pasteboard.changeCount
        var revealed: [URL] = []
        try fixture.store.revealFiles(for: item) { revealed = $0 }
        #expect(revealed.map(\.lastPathComponent) == urls.map(\.lastPathComponent))
        try FileManager.default.removeItem(at: urls[0])
        #expect(throws: CocoaError.self) {
            try fixture.store.revealFiles(for: item) { _ in Issue.record("Revealed a partial group") }
        }
        #expect(fixture.store.unavailableItems.contains(item.id))
        #expect(fixture.store.selectedID == selected)
        #expect(fixture.pasteboard.changeCount == changeCount)
        await fixture.cleanUp()
    }

    @Test func multipleFilesRemainReferencesAndMissingOriginalsAreReported() async throws {
        let fixture = try Fixture()
        await fixture.start()
        let urls = ["First.txt", "Second.txt"].map { fixture.directory.appendingPathComponent($0) }
        for url in urls { try Data("File content".utf8).write(to: url) }
        fixture.pasteboard.clearContents()
        fixture.pasteboard.writeObjects(urls as [NSURL])
        fixture.store.pollClipboard()
        await fixture.store.flush()
        let item = try #require(fixture.store.items.first)
        #expect(item.kind == .file)
        #expect(item.files.count == 2)
        await fixture.restart()
        if case .files(let files) = await fixture.store.pinSelection()?.first?.content {
            #expect(files.map(\.name) == urls.map(\.lastPathComponent))
        } else { Issue.record("Expected a file group pin") }
        #expect(await fixture.store.copySelection())
        let copied = fixture.pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        #expect(copied?.count == 2)
        try FileManager.default.removeItem(at: urls[0])
        await fixture.store.refreshFileAvailability()
        #expect(fixture.store.unavailableItems.contains(item.id))
        #expect(await fixture.store.pinSelection() == nil)
        #expect(await fixture.store.copySelection() == false)
        #expect(fixture.store.copyError != nil)
        #expect(fixture.store.toasts.current?.source == .copy)
        #expect(fixture.store.toasts.current?.style == .error)
        fixture.store.delete(item.id)
        await fixture.store.flush()
        #expect(FileManager.default.fileExists(atPath: urls[1].path))
        await fixture.cleanUp()
    }

    @Test func deletingUnavailableFilesScansAllHistoryAndKeepsOriginalFiles() async throws {
        let fixture = try Fixture()
        let persistence = ClipboardPersistence(directory: fixture.directory)
        let originalURL = fixture.directory.appendingPathComponent("Readable.png")
        let originalData = Data("Readable file without an image preview".utf8)
        try originalData.write(to: originalURL)
        let readable = ClipboardFileAccess.capture(originalURL)
        let missing = ClipboardFile(path: fixture.directory.appendingPathComponent("Missing.txt").path, name: "Missing.txt")
        let now = Date()
        let unavailable = ClipboardItem(kind: .file, title: "Missing file", content: missing.path, source: .unknown,
                                        copiedAt: now.addingTimeInterval(-100), fingerprint: "missing", files: [missing])
        let partialGroup = ClipboardItem(kind: .file, title: "Partially missing group", content: "Group", source: .unknown,
                                         copiedAt: now.addingTimeInterval(-101), fingerprint: "group", files: [readable, missing])
        let available = ClipboardItem(kind: .file, title: "Readable file", content: readable.path, source: .unknown,
                                      copiedAt: now.addingTimeInterval(-102), fingerprint: "readable", files: [readable])
        let image = try await persistence.importImage(Self.smallPNG(), source: .unknown, at: now.addingTimeInterval(-103))
        let texts = (0..<55).map {
            ClipboardItem.text("Visible text \($0)", source: .unknown, at: now.addingTimeInterval(-Double($0)))
        }
        try await persistence.save(ClipboardHistory(items: texts + [unavailable, partialGroup, available, image]))
        await fixture.start()
        #expect(fixture.store.items.count == 50)
        #expect(!fixture.store.items.contains { $0.kind == .file })
        fixture.store.filter = .text
        fixture.store.query = "Visible"
        await fixture.store.flush()
        fixture.write("Keep the clipboard unchanged")
        let changeCount = fixture.pasteboard.changeCount

        await fixture.store.deleteUnavailableFiles()
        await fixture.store.flush()

        let expectedIDs = Set((texts + [available, image]).map(\.id))
        #expect(Set(try await persistence.load().items.map(\.id)) == expectedIDs)
        #expect(fixture.store.totalCount == expectedIDs.count)
        #expect(fixture.store.matchingCount == texts.count)
        #expect(fixture.store.filter == .text)
        #expect(fixture.store.query == "Visible")
        #expect(fixture.pasteboard.changeCount == changeCount)
        #expect(try Data(contentsOf: originalURL) == originalData)
        #expect(try await persistence.imageData(try #require(image.image)).isEmpty == false)
        #expect(!fixture.store.isDeletingUnavailableFiles)
        #expect(fixture.store.storageError == nil)
        let completion = try #require(fixture.store.toasts.current)
        #expect(completion.style == .success)
        #expect(completion.message == "Unavailable file entries removed.")
        await fixture.store.deleteUnavailableFiles()
        #expect(fixture.store.toasts.current?.id != completion.id)
        #expect(Set(try await persistence.load().items.map(\.id)) == expectedIDs)
        await fixture.restart()
        #expect(fixture.store.totalCount == expectedIDs.count)
        await fixture.cleanUp()
    }

    @Test func deletingUnavailableFilesRechecksAvailabilityAndReconcilesSelection() async throws {
        let fixture = try Fixture()
        await fixture.start()
        await fixture.copy("Keep this text")
        let textID = try #require(fixture.store.items.first?.id)
        let url = fixture.directory.appendingPathComponent("Restored.png")
        try Self.smallPNG().write(to: url)
        fixture.pasteboard.clearContents()
        #expect(fixture.pasteboard.writeObjects([url as NSURL]))
        fixture.store.pollClipboard()
        await fixture.store.flush()
        let file = try #require(fixture.store.items.first)
        fixture.store.selectedID = file.id
        try FileManager.default.removeItem(at: url)
        await fixture.store.refreshFileAvailability()
        #expect(fixture.store.unavailableItems.contains(file.id))
        try Self.smallPNG().write(to: url)

        await fixture.store.deleteUnavailableFiles()
        #expect(fixture.store.items.contains { $0.id == file.id })
        #expect(!fixture.store.unavailableItems.contains(file.id))
        await fixture.store.loadThumbnail(for: file)
        await fixture.store.loadPreview(for: file)
        #expect(fixture.store.previewID == file.id)
        try FileManager.default.removeItem(at: url)

        await fixture.store.deleteUnavailableFiles()
        #expect(fixture.store.items.map(\.id) == [textID])
        #expect(fixture.store.selectedID == textID)
        #expect(fixture.store.thumbnails[file.id] == nil)
        #expect(fixture.store.previewID == nil)
        #expect(!fixture.store.unavailableItems.contains(file.id))
        #expect(!fixture.store.missingPreviews.contains(file.id))
        await fixture.restart()
        #expect(fixture.store.items.map(\.id) == [textID])
        await fixture.cleanUp()
    }

    @Test func legacyHistoryLoadsWithoutFileAccessSettings() throws {
        let data = Data(#"{"version":1,"isPaused":false,"items":[]}"#.utf8)
        let history = try JSONDecoder().decode(ClipboardHistory.self, from: data)
        #expect(history.items.isEmpty)
        #expect(!history.isPaused)
    }

    @Test func legacyDatabaseFolderPermissionsAreIgnoredAndDroppedOnSave() async throws {
        let fixture = try Fixture()
        let persistence = ClipboardPersistence(directory: fixture.directory)
        let item = ClipboardItem.text("Keep this history", source: .unknown, at: Date())
        try await persistence.save(ClipboardHistory(items: [item]))
        var settings = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(ClipboardHistory())) as? [String: Any])
        settings["authorizedFolders"] = [["path": fixture.directory.path, "name": "Legacy folder",
                                           "bookmark": "AQID", "isSecurityScoped": true]]
        let database = try ClipboardDatabase(url: fixture.directory.appendingPathComponent("history.sqlite"))
        try database.execute("UPDATE settings SET payload = ? WHERE id = 1",
                             [.blob(try JSONSerialization.data(withJSONObject: settings))])
        await fixture.start()
        #expect(!fixture.store.isStorageBlocked)
        #expect(fixture.store.items.map(\.id) == [item.id])
        fixture.store.setPaused(true)
        await fixture.restart()
        #expect(fixture.store.isPaused)
        #expect(fixture.store.items.map(\.id) == [item.id])
        try database.query("SELECT payload FROM settings WHERE id = 1") {
            let saved = try #require(JSONSerialization.jsonObject(with: ClipboardDatabase.data($0, 0)) as? [String: Any])
            #expect(saved["authorizedFolders"] == nil)
        }
        await fixture.cleanUp()
    }

    @Test func unreadableImagePreviewDoesNotInvalidateAReadableFile() async throws {
        let fixture = try Fixture()
        await fixture.start()
        let url = fixture.directory.appendingPathComponent("Unsupported.png")
        let original = Data("Readable file without a decodable image".utf8)
        try original.write(to: url)
        fixture.pasteboard.clearContents()
        #expect(fixture.pasteboard.writeObjects([url as NSURL]))
        fixture.store.pollClipboard()
        await fixture.store.flush()
        await fixture.restart()
        let item = try #require(fixture.store.selectedItem)
        #expect(item.kind == .file)
        await fixture.store.loadThumbnail(for: item)
        await fixture.store.loadPreview(for: item)
        #expect(fixture.store.thumbnails[item.id] == nil)
        #expect(fixture.store.previewImage == nil)
        #expect(fixture.store.missingPreviews.contains(item.id))
        #expect(!fixture.store.unavailableItems.contains(item.id))
        if case .files(let files) = await fixture.store.pinSelection()?.first?.content {
            #expect(files.map(\.name) == [url.lastPathComponent])
        } else { Issue.record("Expected a file pin when the image preview is unavailable") }
        #expect(fixture.store.canCopySelection)
        #expect(await fixture.store.copySelection())
        let copied = fixture.pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        #expect(copied?.map { $0.resolvingSymlinksInPath() } == [url.resolvingSymlinksInPath()])
        #expect(try Data(contentsOf: url) == original)
        #expect(!FileManager.default.fileExists(atPath: fixture.directory.appendingPathComponent("Images").path))
        await fixture.cleanUp()
    }

    @Test func recopyingAnUnavailableFileRefreshesTheExistingEntry() async throws {
        let fixture = try Fixture()
        await fixture.start()
        let url = fixture.directory.appendingPathComponent("Original.png")
        try Self.smallPNG().write(to: url)
        fixture.pasteboard.clearContents()
        #expect(fixture.pasteboard.writeObjects([url as NSURL]))
        fixture.store.pollClipboard()
        await fixture.store.flush()
        let item = try #require(fixture.store.selectedItem)
        await fixture.store.loadPreview(for: item)
        #expect(fixture.store.previewImage != nil)
        try FileManager.default.removeItem(at: url)
        await fixture.store.refreshFileAvailability()
        #expect(fixture.store.unavailableItems.contains(item.id))
        #expect(fixture.store.missingPreviews.contains(item.id))
        #expect(!fixture.store.canCopySelection)

        try Self.smallPNG(width: 12, height: 10).write(to: url)
        fixture.pasteboard.clearContents()
        #expect(fixture.pasteboard.writeObjects([url as NSURL]))
        fixture.store.pollClipboard()
        await fixture.store.flush()
        let refreshed = try #require(fixture.store.selectedItem)
        #expect(refreshed.id == item.id)
        #expect(fixture.store.items.count == 1)
        #expect(!fixture.store.unavailableItems.contains(item.id))
        #expect(!fixture.store.missingPreviews.contains(item.id))
        #expect(fixture.store.canCopySelection)
        await fixture.store.loadThumbnail(for: refreshed)
        await fixture.store.loadPreview(for: refreshed)
        #expect(fixture.store.thumbnails[item.id] != nil)
        #expect(fixture.store.previewImage?.size == NSSize(width: 12, height: 10))
        #expect(await fixture.store.copySelection())
        await fixture.restart()
        #expect(fixture.store.items.count == 1)
        #expect(fixture.store.selectedItem?.id == item.id)
        #expect(fixture.store.canCopySelection)
        await fixture.cleanUp()
    }

    @Test func readOnlyScopedBookmarksPersistAndResolve() async throws {
        let fixture = try Fixture()
        let url = fixture.directory.appendingPathComponent("Bookmarked.txt")
        let original = Data("Bookmarked content".utf8)
        try original.write(to: url)
        let file = ClipboardFileAccess.capture(url)
        #expect(file.isSecurityScoped == true)
        #expect(file.bookmark != nil)
        let stored = try JSONDecoder().decode(ClipboardFile.self, from: JSONEncoder().encode(file))
        #expect(stored.isSecurityScoped == true)
        let data = try ClipboardFileAccess.withResolvedFiles([stored]) { urls, _ in
            try Data(contentsOf: #require(urls.first))
        }
        #expect(data == original)
        await fixture.cleanUp()
    }

    @Test func legacyBookmarksUpgradeWhenCopiedAndPersistTheUpgrade() async throws {
        let fixture = try Fixture()
        let url = fixture.directory.appendingPathComponent("Legacy.txt")
        try Data("Legacy content".utf8).write(to: url)
        let bookmark = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
        let legacy = ClipboardFile(path: url.path, name: url.lastPathComponent, bookmark: bookmark, byteCount: 14)
        let legacyData = try JSONEncoder().encode(legacy)
        #expect(!String(decoding: legacyData, as: UTF8.self).contains("isSecurityScoped"))
        let decoded = try JSONDecoder().decode(ClipboardFile.self, from: legacyData)
        #expect(decoded.isSecurityScoped == nil)
        let item = ClipboardItem(kind: .file, title: legacy.name, content: legacy.path, source: .unknown,
                                 copiedAt: Date(), fingerprint: "legacy-file", files: [decoded])
        try await ClipboardPersistence(directory: fixture.directory).save(ClipboardHistory(items: [item]))
        await fixture.start()
        #expect(await fixture.store.copySelection())
        await fixture.restart()
        #expect(fixture.store.items.first?.files.first?.isSecurityScoped == true)
        #expect(await fixture.store.copySelection())
        await fixture.cleanUp()
    }

    static func animatedGIF() throws -> Data {
        // A looping 1 × 1 GIF with one black frame and one white frame.
        let base64 = "R0lGODlhAQABAIAAAAAAAP///yH/C05FVFNDQVBFMi4wAwEAAAAh+QQACgAAACwAAAAA"
            + "AQABAAACAkQBACH5BAAKAAAALAAAAAABAAEAAAICTAEAOw=="
        return try #require(Data(base64Encoded: base64))
    }

    static func smallPNG(width: Int = 8, height: Int = 6, clearBottomLeft: Bool = false) throws -> Data {
        let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                                                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                                  isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let context = try #require(NSGraphicsContext(bitmapImageRep: bitmap))
        context.cgContext.setFillColor(NSColor(deviceRed: 0.2, green: 0.4, blue: 0.8, alpha: 1).cgColor)
        context.cgContext.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if clearBottomLeft { context.cgContext.clear(CGRect(x: 0, y: 0, width: 8, height: 8)) }
        return try #require(bitmap.representation(using: .png, properties: [:]))
    }
}

private typealias Fixture = ClipboardTestFixture

@MainActor
final class ClipboardTestFixture {
    let directory: URL
    let pasteboard = NSPasteboard.withUniqueName()
    var store: ClipboardStore
    let defaults: UserDefaults
    private let suite = "ClipboardStatisticsTests.\(UUID())"

    init(filterPreferences: ClipboardFilterPreferences? = nil) throws {
        let root = ProcessInfo.processInfo.environment["PASKET_TEST_DIRECTORY"] ?? NSTemporaryDirectory()
        directory = URL(fileURLWithPath: root, isDirectory: true).appendingPathComponent("pasket-tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defaults = try #require(UserDefaults(suiteName: suite))
        store = ClipboardStore(directory: directory, pasteboard: pasteboard, filterPreferences: filterPreferences,
                               statisticsDefaults: defaults, captureFilters: ClipboardCaptureFilters(defaults: defaults))
    }

    func start() async {
        await store.start()
        await store.flush()
    }

    func write(_ text: String) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    func copy(_ text: String) async {
        write(text)
        store.pollClipboard()
        await store.flush()
    }

    func restart() async {
        store.stop()
        await store.flush()
        store = ClipboardStore(directory: directory, pasteboard: pasteboard, filterPreferences: store.filterPreferences,
                               statisticsDefaults: defaults, captureFilters: ClipboardCaptureFilters(defaults: defaults))
        await start()
    }

    func cleanUp() async {
        store.stop()
        await store.flush()
        pasteboard.releaseGlobally()
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: directory)
    }
}
