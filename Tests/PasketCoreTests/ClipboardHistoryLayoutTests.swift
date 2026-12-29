import Foundation
import Testing
@testable import PasketCore

struct ClipboardHistoryLayoutTests {
    @Test func fullDocumentGeometryIncludesUnloadedRowsAndDateHeaders() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 10, day: 20, hour: 12)))
        let ages = [0, 0, 1, 4, 20, 40]
        let references = try ages.map { age in
            ClipboardHistoryReference(id: UUID(), copiedAt: try #require(calendar.date(byAdding: .day, value: -age, to: now)))
        }
        let layout = ClipboardHistoryLayout(references, calendar: calendar)
        let headers = layout.entries.compactMap { entry -> Date? in
            if case .day(let day) = entry.id { return day }
            return nil
        }
        let days = Set(references.map { calendar.startOfDay(for: $0.copiedAt) })
        #expect(headers == days.sorted(by: >))
        // Two insets, five day headers, five groups, six rows and fifteen gaps.
        #expect(layout.height == 442)
        #expect(layout.entries.compactMap(\.itemIndex) == Array(references.indices))
        #expect(Set(layout.entries.map(\.id)).count == layout.entries.count)
        for (first, second) in zip(layout.entries, layout.entries.dropFirst()) {
            #expect(second.y - first.maxY == ClipboardHistoryLayout.spacing)
        }
    }

    @Test func draggingNearTheEndCreatesOnlyNearbyRows() throws {
        let references = (0..<10_000).map { _ in ClipboardHistoryReference(id: UUID(), copiedAt: .now) }
        let layout = ClipboardHistoryLayout(references)
        let target = try #require(layout.entry(for: references[9_950].id))
        let visible = layout.visibleEntries(in: target.y..<(target.y + 500))
        let range = layout.itemRange(in: visible)
        #expect(range.contains(9_950))
        #expect(range.lowerBound > 9_900)
        #expect(visible.count < 25)
        let bottom = layout.visibleEntries(in: (layout.height - 500)..<layout.height)
        #expect(layout.itemRange(in: bottom).upperBound == 10_000)
        #expect(layout.visibleEntries(in: (-1000)..<(-900), overscan: 0).isEmpty)
        #expect(layout.visibleEntries(in: (layout.height + 1)..<(layout.height + 100), overscan: 0).isEmpty)
        #expect(ClipboardHistoryLayout([]).itemRange(in: 0..<0).isEmpty)
    }

    @Test func keyboardRevealsTargetsWithoutMovingAnAlreadyVisibleRow() throws {
        let references = (0..<100).map { _ in ClipboardHistoryReference(id: UUID(), copiedAt: .now) }
        let layout = ClipboardHistoryLayout(references)
        let entry = try #require(layout.entry(for: references[70].id))
        #expect(layout.scrollOffset(revealing: references[70].id, in: 0..<500) == entry.maxY - 500)
        #expect(layout.scrollOffset(revealing: references[70].id, in: entry.y..<(entry.y + 500)) == nil)
        #expect(layout.scrollOffset(revealing: references[0].id, in: entry.y..<(entry.y + 500))
            == layout.entry(for: references[0].id)?.y)
    }

    @Test func cachedLayoutFollowsIndexRevision() {
        let now = Date.now
        let first = ClipboardHistoryReference(id: UUID(), copiedAt: now)
        let second = ClipboardHistoryReference(id: UUID(), copiedAt: now)
        let revision = UUID()
        var cache = ClipboardHistoryLayout.Cache()

        let original = cache.layout(for: [first], revision: revision)
        #expect(original.entry(for: first.id)?.itemIndex == 0)
        let replaced = cache.layout(for: [second], revision: UUID())
        #expect(replaced.entry(for: first.id) == nil)
        #expect(replaced.entry(for: second.id)?.itemIndex == 0)
    }

    @Test func cachedDateGroupsFollowLocalDayAndTimeZone() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        let midnight = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 5)))
        let first = ClipboardHistoryReference(id: UUID(), copiedAt: midnight)
        let second = ClipboardHistoryReference(id: UUID(), copiedAt: midnight.addingTimeInterval(-1))
        let revision = UUID()
        var cache = ClipboardHistoryLayout.Cache()

        let utc = cache.layout(for: [first, second], revision: revision, calendar: calendar)
        #expect(utc.entries.first?.id == .day(midnight))
        #expect(utc.batch(containing: first.id) == [first.id])
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: -7 * 3_600))
        let shifted = cache.layout(for: [first, second], revision: revision, calendar: calendar)
        #expect(shifted.entries.first?.id == .day(calendar.startOfDay(for: midnight)))
        #expect(shifted.batch(containing: first.id) == [first.id, second.id])
    }
}
