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

    let store: ClipboardStore
    var query = ""
    var filter: ClipboardFilter = .all
    var source: HistorySourceKey?
    var period: Period = .all
    private(set) var references: [ClipboardHistoryReference] = []
    private(set) var summaries: [UUID: ClipboardItem] = [:]
    private(set) var layout = ClipboardHistoryLayout([], style: .timeline)
    private(set) var revision = UUID()
    private(set) var checked = Set<UUID>()
    private(set) var focus: UUID?
    private var anchor: UUID?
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
            references = snapshot.references
            summaries = Dictionary(uniqueKeysWithValues: snapshot.page.items.map { ($0.id, $0) })
            layout = ClipboardHistoryLayout(references, at: .now, isSearch: !query.isEmpty,
                                            style: .timeline, management: true)
            checked.formIntersection(references.map(\.id))
            if let anchor, layout.entry(for: anchor) == nil { self.anchor = nil }
            if focus.flatMap({ layout.entry(for: $0) }) == nil { focus = references.first?.id }
            revision = UUID()
        } catch {
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription
            references = []
            summaries = [:]
            layout = ClipboardHistoryLayout([], style: .timeline)
            checked = []
            anchor = nil
            focus = nil
        }
        loading = false
    }

    func load(_ range: Range<Int>) async {
        let ids = references[range.clamped(to: references.indices)].map(\.id).filter { summaries[$0] == nil }
        guard !ids.isEmpty else { return }
        let revision = revision
        do {
            let page = try await store.managementSummaries(ids)
            guard !Task.isCancelled, revision == self.revision else { return }
            summaries.merge(page) { _, new in new }
        } catch {
            if !Task.isCancelled, revision == self.revision { self.error = error.localizedDescription }
        }
    }

    func select(_ id: UUID, extend: Bool = false, toggle: Bool = false) {
        focus = id
        if extend, let anchor, let start = references.firstIndex(where: { $0.id == anchor }),
           let end = references.firstIndex(where: { $0.id == id }) {
            let range = references[min(start, end)...max(start, end)].map(\.id)
            checked = toggle ? checked.union(range) : Set(range)
        } else {
            anchor = id
            if toggle { toggleGroup([id]) }
        }
    }

    func move(_ delta: Int) {
        guard let current = references.firstIndex(where: { $0.id == focus }),
              references.indices.contains(current + delta) else { return }
        select(references[current + delta].id)
    }

    func toggleGroup(_ ids: [UUID]) {
        if checked.isSuperset(of: ids) { checked.subtract(ids) }
        else { checked.formUnion(ids) }
    }

    func toggleAll() {
        checked = checked.count == references.count ? [] : Set(references.map(\.id))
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
