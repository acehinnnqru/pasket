import Foundation
import Observation

@MainActor @Observable
final class HistoryManagement {
    enum Period: String, CaseIterable {
        case all = "All Time", today = "Today", week = "Last 7 Days", month = "Last 30 Days"

        func start(at now: Date, calendar: Calendar = .current) -> Date? {
            guard self != .all else { return nil }
            let days = self == .today ? 1 : self == .week ? 7 : 30
            return calendar.date(byAdding: .day, value: 1 - days, to: calendar.startOfDay(for: now))
        }
    }

    struct Request: Equatable, Sendable {
        let query: String
        let filter: ClipboardFilter
        let source: HistorySourceKey?
        let since: Date?
        let revision: UUID
    }

    private struct SavedSearch {
        let query: String
        let focus: UUID?
        let anchor: UUID?
        let offset: Double
    }

    let store: ClipboardStore
    let viewport = HistoryViewportPosition()
    private var savedSearch: SavedSearch?
    var canReturnToSearch: Bool { savedSearch != nil && query.isEmpty }
    private(set) var restoredSearchOffset: Double?
    var query = "" { didSet { if query != oldValue { resetNavigation() } } }
    private(set) var resultQuery = ""
    private var jumpTarget: UUID?
    var timelineJumpID: UUID? { resultQuery.isEmpty ? jumpTarget : nil }
    var filter: ClipboardFilter = .all { didSet { if filter != oldValue { resetNavigation() } } }
    var source: HistorySourceKey? { didSet { if source != oldValue { resetNavigation() } } }
    var period: Period = .all { didSet { if period != oldValue { resetNavigation() } } }
    private(set) var references: [ClipboardHistoryReference] = []
    private(set) var summaries: [UUID: ClipboardItem] = [:]
    private(set) var layout = ClipboardHistoryLayout([])
    private(set) var revision = UUID()
    private(set) var checked = Set<UUID>()
    private(set) var focus: UUID? {
        didSet { if focus != oldValue { jumpTarget = nil } }
    }
    private var anchor: UUID?
    private var navigation = HistoryNavigationIndex(references: [])
    private let pages = HistoryPages()
    let thumbnails = HistoryThumbnails()
    private(set) var failedHistoryIDs: Set<UUID> = []
    private(set) var loading = true
    private(set) var busy = false
    var error: String?

    init(store: ClipboardStore) {
        self.store = store
    }

    func request(at date: Date) -> Request {
        Request(query: query, filter: filter, source: source, since: period.start(at: date),
                revision: store.historyCountsRevision)
    }

    func reload(_ request: Request) async {
        loading = true
        do {
            let snapshot = try await store.managementResults(request)
            try Task.checkCancellation()
            guard request == self.request(at: .now) else { return }
            resultQuery = request.query.trimmingCharacters(in: .whitespacesAndNewlines)
            references = snapshot.references
            navigation = HistoryNavigationIndex(references: references)
            thumbnails.removeAll { navigation.offsets[$0] == nil }
            summaries = Dictionary(uniqueKeysWithValues: snapshot.page.items.map { ($0.id, $0) })
            layout = ClipboardHistoryLayout(references, management: true)
            checked.formIntersection(navigation.order)
            if let savedSearch, !resultQuery.isEmpty {
                focus = savedSearch.focus
                anchor = savedSearch.anchor
                restoredSearchOffset = savedSearch.offset
                self.savedSearch = nil
            }
            if let anchor, layout.entry(for: anchor) == nil { self.anchor = nil }
            if focus.flatMap({ layout.entry(for: $0) }) == nil { focus = references.first?.id }
        } catch {
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription
            references = []
            thumbnails.removeAll()
            navigation = HistoryNavigationIndex(references: [])
            summaries = [:]
            layout = ClipboardHistoryLayout([])
            checked = []
            anchor = nil
            focus = nil
        }
        failedHistoryIDs = []
        revision = UUID()
        loading = false
    }

    func load(_ range: Range<Int>) async {
        let revision = revision
        await pages.load(range, references: references, revision: revision,
                         isLoaded: { summaries[$0] != nil }) { [self] references in
            guard revision == self.revision else { return }
            do {
                let page = try await store.historyPage(references)
                guard revision == self.revision else { return }
                guard let page else {
                    if !loading { await reload(request(at: .now)) }
                    return
                }
                summaries.merge(page) { _, new in new }
                failedHistoryIDs.subtract(references.map(\.id))
            } catch {
                guard revision == self.revision else { return }
                failedHistoryIDs.formUnion(references.map(\.id))
                self.error = error.localizedDescription
            }
        }
    }

    func retry(_ id: UUID) async {
        // An image strip can straddle a page boundary. Use this item's offset.
        guard let index = navigation.referenceOffset(for: id) else { return }
        await load(index..<(index + 1))
    }

    func loadThumbnail(for item: ClipboardItem, entry: HistoryThumbnails.Entry) async {
        await thumbnails.load(entry) { [store] in
            try? await store.historyImage(item, thumbnail: true)
        }
    }

    func rowState(for id: UUID) -> ClipboardSelection.RowState {
        let marked = checked.contains(id)
        return .init(selected: marked || focus == id, focused: focus == id, marked: marked)
    }

    func select(_ id: UUID, extend: Bool = false, toggle: Bool = false) {
        focus = id
        if extend, let anchor, let start = navigation.offsets[anchor],
           let end = navigation.offsets[id] {
            let range = navigation.order[min(start, end)...max(start, end)]
            checked = toggle ? checked.union(range) : Set(range)
        } else {
            anchor = id
            if toggle { toggleGroup([id]) }
        }
    }

    private func resetNavigation() {
        jumpTarget = nil
        savedSearch = nil
        restoredSearchOffset = nil
    }

    func jumpToTime(of id: UUID) {
        guard !loading, !resultQuery.isEmpty, !query.isEmpty, navigation.offsets[id] != nil else { return }
        let search = SavedSearch(query: query, focus: focus, anchor: anchor, offset: viewport.offset)
        select(id)
        query = ""
        savedSearch = search
        jumpTarget = id
    }

    func returnToSearch() {
        guard canReturnToSearch, let savedSearch else { return }
        query = savedSearch.query
        self.savedSearch = savedSearch
    }

    func move(_ delta: Int) {
        guard let focus, let current = navigation.offsets[focus],
              references.indices.contains(current + delta) else { return }
        select(references[current + delta].id)
    }

    func toggleGroup(_ ids: [UUID]) {
        if checked.isSuperset(of: ids) { checked.subtract(ids) }
        else { checked.formUnion(ids) }
    }

    func toggleAll() {
        checked = checked.count == references.count ? [] : Set(navigation.order)
    }

    func delete(_ ids: Set<UUID>) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            try await store.deleteFromManagement(ids)
            checked.subtract(ids)
        } catch {
            self.error = "Could not delete the selected items. \(error.localizedDescription)"
        }
    }

    func export(_ ids: [UUID], to directory: URL) async -> URL? {
        guard !busy else { return nil }
        busy = true
        defer { busy = false }
        do {
            return try await store.exportHistory(ids, to: directory)
        } catch {
            self.error = "Could not export the selected items. \(error.localizedDescription)"
            return nil
        }
    }
}

extension ClipboardPersistence {
    // Export portable data only. Never serialize bookmarks, fingerprints or internal storage paths.
    private struct ExportEntry: Encodable {
        let copiedAt: Date
        let source: ClipboardSource
        let kind: ClipboardKind
        let text: String?
        let image: String?
        let files: [String]?
    }

    func exportHistory(_ ids: [UUID], to parent: URL, maskPasswords: Bool) async throws -> URL {
        let folder = parent.appending(path: "Pasket \(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        do {
            let manifest = folder.appending(path: "history.json")
            try Data("[\n".utf8).write(to: manifest)
            let file = try FileHandle(forWritingTo: manifest)
            defer { try? file.close() }
            try file.seekToEnd()
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            for (index, id) in ids.enumerated() {
                try Task.checkCancellation()
                guard let item = try item(id) else { throw CocoaError(.fileReadNoSuchFile) }
                var imageName: String?
                if let image = item.image {
                    let name = id.uuidString + (image.isGIF ? ".gif" : ".png")
                    try imageData(image).write(to: folder.appending(path: name))
                    imageName = name
                }
                let text = maskPasswords ? item.passwordMask ?? item.content : item.content
                let entry = ExportEntry(copiedAt: item.copiedAt, source: item.source, kind: item.kind,
                                        text: item.image == nil && item.files.isEmpty ? text : nil, image: imageName,
                                        files: item.files.isEmpty ? nil : item.files.map(\.path))
                if index > 0 { try file.write(contentsOf: Data(",\n".utf8)) }
                try file.write(contentsOf: encoder.encode(entry))
                // Let captures and panel reads run between large images.
                await Task.yield()
            }
            try file.write(contentsOf: Data("\n]\n".utf8))
            try file.synchronize()
            return folder
        } catch {
            try? manager.removeItem(at: folder)
            throw error
        }
    }
}
