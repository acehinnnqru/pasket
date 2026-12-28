import Foundation
import OSLog

// Reserve rows and image strips without decoding payloads or loading thumbnails.
nonisolated struct ClipboardHistoryReference: Identifiable, Equatable, Sendable {
    let id: UUID
    let copiedAt: Date
    var hasImagePreview = false
}

nonisolated struct ClipboardHistoryLayout {
    static let pageSize = 50
    static let rowHeight: Double = 50
    static let spacing: Double = 3
    static let inset: Double = 8
    static let firstHeaderHeight: Double = 24
    static let headerHeight: Double = 38

    struct Entry: Identifiable {
        enum ID: Hashable {
            case header(ClipboardHistoryPeriod)
            case item(UUID)
            case day(Date)
            case batch(Date, [UUID])
            case images([UUID])
        }
        let id: ID
        let itemIndex: Int?
        let y: Double
        let height: Double
        var batchIndex: Int?
        var itemCount: Int {
            if case .images(let ids) = id { return ids.count }
            return itemIndex == nil ? 0 : 1
        }
        var maxY: Double { y + height }
    }

    let style: HistoryPanelLayout
    let entries: [Entry]
    let height: Double
    private let itemEntries: [UUID: Int]

    init(_ references: [ClipboardHistoryReference], at date: Date = .now,
         calendar: Calendar = .current, query: String = "", style: HistoryPanelLayout = .standard) {
        self.init(references, at: date, calendar: calendar,
                  isSearch: !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, style: style)
    }

    init(_ references: [ClipboardHistoryReference], at date: Date,
         calendar: Calendar = .current, isSearch: Bool, style: HistoryPanelLayout = .standard) {
        let signposter = HistoryPerformance.signposter
        let mode = isSearch ? "search" : "date"
        let interval = signposter.beginInterval("History Layout Build", id: signposter.makeSignpostID(),
                                                "references=\(references.count) mode=\(mode, privacy: .public)")
        defer { signposter.endInterval("History Layout Build", interval) }

        self.style = style
        var entries: [Entry] = []
        var itemEntries: [UUID: Int] = [:]
        var y = Self.inset
        func append(_ id: Entry.ID, index: Int? = nil, height: Double, batch: Int? = nil) {
            entries.append(Entry(id: id, itemIndex: index, y: y, height: height, batchIndex: batch))
            y += height + Self.spacing
        }

        if style == .timeline && !isSearch {
            var day = Date.distantFuture
            var start = 0
            while start < references.count {
                let first = references[start].copiedAt
                if start == 0 || first < day {
                    let newDay = calendar.startOfDay(for: first)
                    append(.day(newDay), height: start == 0 ? 28 : 40)
                    day = newDay
                }
                var end = start + 1
                while end < references.count {
                    let next = references[end].copiedAt
                    guard next >= day, first.timeIntervalSince(next) <= ClipboardRecentCopies.maximumAge,
                          references[end - 1].copiedAt.timeIntervalSince(next) <= ClipboardRecentCopies.maximumGap else { break }
                    end += 1
                }
                let batch = entries.count
                append(.batch(first, references[start..<end].map(\.id)), height: 32)
                while start < end {
                    if references[start].hasImagePreview {
                        var ids: [UUID] = []
                        let index = start
                        while start < end, ids.count < 3, references[start].hasImagePreview {
                            itemEntries[references[start].id] = entries.count
                            ids.append(references[start].id)
                            start += 1
                        }
                        append(.images(ids), index: index, height: 144, batch: batch)
                    } else {
                        let id = references[start].id
                        itemEntries[id] = entries.count
                        append(.item(id), index: start, height: 36, batch: batch)
                        start += 1
                    }
                }
            }
        } else {
            var previousPeriod: ClipboardHistoryPeriod?
            for (index, reference) in references.enumerated() {
                if style != .compact {
                    let period: ClipboardHistoryPeriod = isSearch ? .searchResults
                        : .period(for: reference.copiedAt, at: date, calendar: calendar)
                    if period != previousPeriod {
                        append(.header(period), height: previousPeriod == nil ? Self.firstHeaderHeight : Self.headerHeight)
                        previousPeriod = period
                    }
                }
                itemEntries[reference.id] = entries.count
                append(.item(reference.id), index: index, height: style == .standard ? Self.rowHeight : 42)
            }
        }
        self.entries = entries
        self.itemEntries = itemEntries
        height = y - (entries.isEmpty ? 0 : Self.spacing) + Self.inset
    }

    struct Cache {
        private enum Grouping: Equatable {
            case search
            case date(day: Date, calendar: Calendar)
        }

        private var cached: (revision: UUID, grouping: Grouping, layout: ClipboardHistoryLayout)?

        // The revision identifies the ordered references, independently of row summaries.
        mutating func layout(for references: [ClipboardHistoryReference], revision: UUID, at date: Date,
                             calendar: Calendar = .current, isSearch: Bool, style: HistoryPanelLayout = .standard) -> ClipboardHistoryLayout {
            let grouping: Grouping = isSearch ? .search : .date(day: calendar.startOfDay(for: date), calendar: calendar)
            if let cached, cached.revision == revision, cached.grouping == grouping, cached.layout.style == style { return cached.layout }

            let layout = ClipboardHistoryLayout(references, at: date, calendar: calendar, isSearch: isSearch, style: style)
            cached = (revision, grouping, layout)
            return layout
        }
    }

    // Binary search avoids walking every reserved row during scrollbar drags.
    func visibleEntries(in viewport: Range<Double>, overscan: Double = 200) -> Range<Int> {
        func lowerBound(_ predicate: (Entry) -> Bool) -> Int {
            var low = 0
            var high = entries.count
            while low < high {
                let middle = (low + high) / 2
                if predicate(entries[middle]) { high = middle } else { low = middle + 1 }
            }
            return low
        }
        let start = lowerBound { $0.maxY > viewport.lowerBound - overscan }
        let end = lowerBound { $0.y >= viewport.upperBound + overscan }
        return start..<max(start, end)
    }

    func itemRange(in entryRange: Range<Int>) -> Range<Int> {
        let visible = entries[entryRange]
        guard let first = visible.first(where: { $0.itemIndex != nil })?.itemIndex,
              let last = visible.last(where: { $0.itemIndex != nil }), let index = last.itemIndex else { return 0..<0 }
        return first..<(index + last.itemCount)
    }

    func entry(for id: UUID) -> Entry? { itemEntries[id].map { entries[$0] } }

    // Numbered navigation keeps each item in one slot, with its group in the time gutter.
    func batch(containing id: UUID) -> [UUID]? {
        guard let index = entry(for: id)?.batchIndex, case .batch(_, let ids) = entries[index].id else { return nil }
        return ids
    }

    func scrollOffset(revealing id: UUID, in viewport: Range<Double>) -> Double? {
        guard let entry = entry(for: id) else { return nil }
        if entry.y < viewport.lowerBound { return entry.y }
        if entry.maxY > viewport.upperBound { return max(0, entry.maxY - (viewport.upperBound - viewport.lowerBound)) }
        return nil
    }
}
