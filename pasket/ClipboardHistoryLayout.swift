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
    static let footerHeight: Double = 50
    static let rowHeight: Double = 36
    static let managementStripHeight: Double = 132
    static let spacing: Double = 3
    static let inset: Double = 8
    // Render one full-height image strip past each edge. Look further ahead for
    // summaries so a page usually arrives before its first button is built.
    static let overscan = managementStripHeight
    static let prefetch = 2 * overscan

    struct Entry: Identifiable {
        enum ID: Hashable {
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

    let management: Bool
    let entries: [Entry]
    let height: Double
    private let itemEntries: [UUID: Int]

    init(_ references: [ClipboardHistoryReference], calendar: Calendar = .current, management: Bool = false) {
        let signposter = HistoryPerformance.signposter
        let interval = signposter.beginInterval("History Layout Build", id: signposter.makeSignpostID(),
                                                "references=\(references.count)")
        defer { signposter.endInterval("History Layout Build", interval) }

        var entries: [Entry] = []
        var itemEntries: [UUID: Int] = [:]
        var y = Self.inset
        func append(_ id: Entry.ID, index: Int? = nil, height: Double, batch: Int? = nil) {
            entries.append(Entry(id: id, itemIndex: index, y: y, height: height, batchIndex: batch))
            y += height + Self.spacing
        }

        var day = Date.distantFuture
        var start = 0
        while start < references.count {
            let first = references[start].copiedAt
            if start == 0 || first < day {
                let newDay = calendar.startOfDay(for: first)
                append(.day(newDay), height: start == 0 ? 22 : 32)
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
            append(.batch(first, references[start..<end].map(\.id)), height: management ? 32 : Self.spacing)
            while start < end {
                if references[start].hasImagePreview {
                    var ids: [UUID] = []
                    let index = start
                    while start < end, ids.count < 3, references[start].hasImagePreview {
                        itemEntries[references[start].id] = entries.count
                        ids.append(references[start].id)
                        start += 1
                    }
                    append(.images(ids), index: index, height: management ? Self.managementStripHeight : 90, batch: batch)
                } else {
                    let id = references[start].id
                    itemEntries[id] = entries.count
                    append(.item(id), index: start, height: Self.rowHeight, batch: batch)
                    start += 1
                }
            }
        }
        self.management = management
        self.entries = entries
        self.itemEntries = itemEntries
        height = y - (entries.isEmpty ? 0 : Self.spacing) + Self.inset
    }

    struct Cache {
        private var cached: (revision: UUID, calendar: Calendar, layout: ClipboardHistoryLayout)?

        // Day headings are formatted separately, so midnight alone doesn't change the geometry.
        mutating func layout(for references: [ClipboardHistoryReference], revision: UUID,
                             calendar: Calendar = .current) -> ClipboardHistoryLayout {
            if let cached, cached.revision == revision, cached.calendar == calendar { return cached.layout }

            let layout = ClipboardHistoryLayout(references, calendar: calendar)
            cached = (revision, calendar, layout)
            return layout
        }
    }

    // Binary search avoids walking every reserved row during scrollbar drags.
    func visibleEntries(in viewport: Range<Double>, overscan: Double = Self.overscan) -> Range<Int> {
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
