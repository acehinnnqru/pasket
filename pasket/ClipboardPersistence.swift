import CoreGraphics
import Foundation
import ImageIO
import OSLog
import UniformTypeIdentifiers

nonisolated enum ClipboardMutation: Sendable {
    case upsert(ClipboardItem, sync: ClipboardSyncTarget? = nil)
    case touch(UUID, Date)
    case delete(UUID)
    case deleteFingerprint(String)
    case deleteUnavailableFiles
    case clear
    case completeImageImport(UUID)
    case settings(isPaused: Bool)
    case maintenance
}

nonisolated struct ClipboardPage: Sendable {
    var items: [ClipboardItem]
    var matchingCount: Int
    var totalCount: Int
    var imageBytes: Int
    var textBytes: Int
}

nonisolated struct ClipboardResultSnapshot: Sendable {
    var references: [ClipboardHistoryReference]
    var page: ClipboardPage
    #if PASKET_BENCHMARK
    var matcherEvaluations = 0
    #endif
}

nonisolated struct ClipboardOCRStatus: Equatable, Sendable {
    var isEnabled = false
    var unindexedCount = 0
    var backfillTotal = 0
    var backfillRemaining = 0
    var isBackfillPaused = false
}

nonisolated struct ClipboardOCRJob: Sendable {
    let id: UUID
    let imageURL: URL
    let isBackfill: Bool
    fileprivate let token: String
}

nonisolated enum ClipboardOCRResult: Sendable {
    case text(String)
    case unavailable
    case failed
}

nonisolated enum ClipboardStorageError: LocalizedError {
    case unsupportedVersion, invalidImage, largeImage, invalidHistory, missingImage, imageBudget, invalidRetention

    var errorDescription: String? {
        switch self {
        case .unsupportedVersion: "This history was created by a newer version of Pasket. It has been left unchanged."
        case .invalidImage: "This image could not be saved."
        case .largeImage: "Image not saved: the limit is 20 MB and 40 million pixels."
        case .invalidHistory: "The history file is damaged. It has been left unchanged."
        case .missingImage: "This saved image is unavailable. You can delete its history entry."
        case .imageBudget: "Image not saved: the image and its thumbnail exceed your image storage limit. Existing history has been kept."
        case .invalidRetention: "History limits must be positive whole numbers or Unlimited."
        }
    }
}

actor ClipboardPersistence {
    private enum OCRState: Int {
        case unindexed, new, backfill, indexed, unavailable, failed
    }

    let directory: URL
    private var committedImageNames: Set<String> = []
    private var pendingImages: [UUID: Set<String>] = [:]
    private var mediaDirectory: URL { directory.appendingPathComponent("Images", isDirectory: true) }
    private var historyURL: URL { directory.appendingPathComponent("history.json") }
    private var databaseURL: URL { directory.appendingPathComponent("history.sqlite") }
    private var hasOpenedDatabase = false
    private var searchIndex: ClipboardSearchIndex?
    private var indexBuild: Task<Void, Never>?

    init(directory: URL) { self.directory = directory }

    static func applicationDirectory() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Pasket", isDirectory: true)
    }

    func load() throws -> ClipboardHistory {
        let database = try openDatabase()
        var history = try settings(in: database)
        try database.query("SELECT payload FROM items ORDER BY copied_at DESC, position DESC, id") {
            history.items.append(try JSONDecoder().decode(ClipboardItem.self, from: ClipboardDatabase.data($0, 0)))
        }
        return history
    }

    func loadSettings() throws -> ClipboardHistory {
        try settings(in: openDatabase())
    }

    func historicalCopyCounts(timeZone: TimeZone = .current) throws -> [String: Int] {
        var counts: [String: Int] = [:]
        // Read legacy dates before importing, since import can enforce saved retention limits.
        if !FileManager.default.fileExists(atPath: databaseURL.path),
           FileManager.default.fileExists(atPath: historyURL.path) {
            let history = try JSONDecoder().decode(ClipboardHistory.self, from: Data(contentsOf: historyURL))
            try validate(history)
            for item in history.items {
                counts[HistoryStatistics.dayKey(item.copiedAt, timeZone: timeZone), default: 0] += 1
            }
            return counts
        }
        // Scan dates only, across the entire database rather than the visible page.
        let database = try openDatabase()
        try database.query("SELECT copied_at FROM items") { row in
            let date = Date(timeIntervalSinceReferenceDate: ClipboardDatabase.real(row, 0))
            counts[HistoryStatistics.dayKey(date, timeZone: timeZone), default: 0] += 1
        }
        return counts
    }

    // Full snapshots are used by importers and fixtures; normal collection uses apply(_:).
    func save(_ history: ClipboardHistory) throws {
        try validate(history)
        let database = try openDatabase()
        try database.transaction {
            try database.execute("DELETE FROM items")
            try resetImageOCRBackfill(in: database)
            for item in history.items.reversed() { try upsert(item, in: database) }
            try writeSettings(history, in: database)
            try enforceLimits(in: database)
        }
        for item in history.items { pendingImages[item.id] = nil }
        try didCommit(in: database)
    }

    func apply(_ mutations: [ClipboardMutation]) throws {
        let database = try openDatabase()
        try database.transaction {
            for mutation in mutations {
                switch mutation {
                case .upsert(let item, let sync): try upsert(item, in: database, isCapture: true, sync: sync)
                case .touch(let id, let date):
                    if var item = try item(id, in: database) {
                        item.copiedAt = date
                        try upsert(item, in: database)
                    }
                case .delete(let id): try database.execute("DELETE FROM items WHERE id = ?", [.text(id.uuidString)])
                case .deleteFingerprint(let fingerprint):
                    try database.execute("DELETE FROM items WHERE fingerprint = ?", [.text(fingerprint)])
                case .deleteUnavailableFiles:
                    for id in try unavailableFileIDs(in: database) {
                        try database.execute("DELETE FROM items WHERE id = ?", [.text(id)])
                    }
                case .clear:
                    try database.execute("DELETE FROM items")
                    try resetImageOCRBackfill(in: database)
                case .completeImageImport: break
                case let .settings(paused):
                    var history = try settings(in: database)
                    history.isPaused = paused
                    try writeSettings(history, in: database)
                case .maintenance: break
                }
            }
            try enforceLimits(in: database)
        }
        for mutation in mutations {
            switch mutation {
            case .completeImageImport(let id): pendingImages[id] = nil
            case .upsert(let item, _): pendingImages[item.id] = nil
            default: break
            }
        }
        try didCommit(in: database)
    }

    func item(_ id: UUID) throws -> ClipboardItem? { try item(id, in: openDatabase()) }

    func imageOCRStatus() throws -> ClipboardOCRStatus {
        try imageOCRStatus(in: openDatabase())
    }

    func setImageOCREnabled(_ enabled: Bool) throws -> ClipboardOCRStatus {
        let database = try openDatabase()
        try database.transaction {
            try database.execute("UPDATE image_ocr_settings SET is_enabled = ? WHERE id = 1",
                                 [.integer(enabled ? 1 : 0)])
            if !enabled {
                try resetImageOCRBackfill(in: database)
                try database.execute("""
                    UPDATE items SET ocr_state = 0, ocr_token = '', ocr_text = ''
                    WHERE ocr_state != 0
                    """)
            }
        }
        return try imageOCRStatus(in: database)
    }

    func startImageOCRBackfill() throws -> ClipboardOCRStatus {
        let database = try openDatabase()
        try database.transaction {
            let current = try imageOCRStatus(in: database)
            guard current.isEnabled, current.backfillRemaining == 0, current.unindexedCount > 0 else { return }
            try database.execute("""
                UPDATE items SET ocr_state = \(OCRState.backfill.rawValue), ocr_token = hex(randomblob(16))
                WHERE \(Self.unindexedImagePredicate)
                """)
            let total = try database.integer("SELECT changes()")
            try database.execute("UPDATE image_ocr_settings SET backfill_total = ?, backfill_paused = 0 WHERE id = 1",
                                 [.integer(total)])
        }
        return try imageOCRStatus(in: database)
    }

    func setImageOCRBackfillPaused(_ paused: Bool) throws -> ClipboardOCRStatus {
        let database = try openDatabase()
        try database.execute("UPDATE image_ocr_settings SET backfill_paused = ? WHERE id = 1 AND is_enabled = 1",
                             [.integer(paused ? 1 : 0)])
        return try imageOCRStatus(in: database)
    }

    func nextImageOCRJob(includeBackfill: Bool) throws -> ClipboardOCRJob? {
        let database = try openDatabase()
        let backfill = includeBackfill
            ? try database.integer("SELECT backfill_paused FROM image_ocr_settings WHERE id = 1") == 0
            : false
        let pending = backfill ? "\(OCRState.new.rawValue), \(OCRState.backfill.rawValue)" : "\(OCRState.new.rawValue)"
        var job: ClipboardOCRJob?
        try database.query("""
            SELECT id, image_name, ocr_token, ocr_state FROM items
            WHERE \(Self.staticImagePredicate) AND ocr_state IN (\(pending))
            ORDER BY ocr_state, copied_at DESC, position DESC, id LIMIT 1
            """) { row in
            let fileName = ClipboardDatabase.text(row, 1)
            guard let id = UUID(uuidString: ClipboardDatabase.text(row, 0)),
                  fileName.hasSuffix(".png"), isManagedImageName(fileName), !fileName.hasSuffix(".thumb.png") else {
                throw ClipboardStorageError.invalidHistory
            }
            job = ClipboardOCRJob(id: id, imageURL: mediaDirectory.appendingPathComponent(fileName),
                                  isBackfill: ClipboardDatabase.int(row, 3) == OCRState.backfill.rawValue,
                                  token: ClipboardDatabase.text(row, 2))
        }
        return job
    }

    func finishImageOCR(_ result: ClipboardOCRResult, for job: ClipboardOCRJob) throws -> Bool {
        try Task.checkCancellation()
        let database = try openDatabase()
        let readable = FileManager.default.isReadableFile(atPath: job.imageURL.path)
        let state: OCRState
        let text: String
        switch result {
        case .text(let recognized) where readable:
            state = .indexed
            // Bound searchable text from unusually dense screenshots.
            text = String(decoding: recognized.utf8.prefix(16 * 1024), as: UTF8.self)
        case .failed where readable:
            state = .failed
            text = ""
        case .unavailable where readable:
            // A recopy can restore the file while recognition is reading it. Leave the job queued.
            return false
        default:
            state = .unavailable
            text = ""
        }
        try database.execute("""
            UPDATE items SET ocr_state = ?, ocr_token = '', ocr_text = ?
            WHERE id = ? AND ocr_token = ? AND image_name = ?
            """, [.integer(state.rawValue), .text(text), .text(job.id.uuidString),
                  .text(job.token), .text(job.imageURL.lastPathComponent)])
        return try database.integer("SELECT changes()") > 0
    }

    func invalidateImageOCR(id: UUID, image: ClipboardImage) throws -> Bool {
        guard !image.isGIF, validImageNames(image), !hasImage(image) else { return false }
        let database = try openDatabase()
        try database.execute("""
            UPDATE items SET ocr_state = \(OCRState.unavailable.rawValue), ocr_token = '', ocr_text = ''
            WHERE id = ? AND image_name = ? AND ocr_state != \(OCRState.unavailable.rawValue)
                AND (SELECT is_enabled FROM image_ocr_settings WHERE id = 1) = 1
            """, [.text(id.uuidString), .text(image.fileName)])
        return try database.integer("SELECT changes()") > 0
    }

    private static let staticImagePredicate = "kind = 'image' AND image_name GLOB '*.png'"
    private static let unindexedImagePredicate = """
        \(staticImagePredicate) AND ocr_state IN (\(OCRState.unindexed.rawValue), \(OCRState.failed.rawValue))
        """

    private func resetImageOCRBackfill(in database: ClipboardDatabase) throws {
        try database.execute("UPDATE image_ocr_settings SET backfill_total = 0, backfill_paused = 0 WHERE id = 1")
    }

    private func imageOCRStatus(in database: ClipboardDatabase) throws -> ClipboardOCRStatus {
        var status = ClipboardOCRStatus()
        try database.query("SELECT is_enabled, backfill_total, backfill_paused FROM image_ocr_settings WHERE id = 1") {
            status.isEnabled = ClipboardDatabase.int($0, 0) == 1
            status.backfillTotal = ClipboardDatabase.int($0, 1)
            status.isBackfillPaused = ClipboardDatabase.int($0, 2) == 1
        }
        guard status.isEnabled else { return status }
        status.unindexedCount = try database.integer("SELECT COUNT(*) FROM items WHERE " + Self.unindexedImagePredicate)
        if status.backfillTotal > 0 {
            status.backfillRemaining = try database.integer("""
                SELECT COUNT(*) FROM items WHERE \(Self.staticImagePredicate) AND ocr_state = \(OCRState.backfill.rawValue)
                """)
        }
        status.isBackfillPaused = status.backfillRemaining > 0 && status.isBackfillPaused
        return status
    }

    func historyFacets() throws -> HistoryFacets {
        let database = try openDatabase()
        var facets = HistoryFacets()
        try database.query("""
            SELECT kind, has_image_preview, source_name, source_bundle, COUNT(*)
            FROM items GROUP BY kind, has_image_preview, source_name, source_bundle
            ORDER BY MAX(copied_at) DESC
            """) { row in
            try Task.checkCancellation()
            guard let kind = ClipboardKind(rawValue: ClipboardDatabase.text(row, 0)) else { return }
            let source = ClipboardSource(name: ClipboardDatabase.text(row, 2),
                                         bundleIdentifier: ClipboardDatabase.text(row, 3))
            facets.add(kind: kind, hasImagePreview: ClipboardDatabase.int(row, 1) != 0,
                       source: source, count: ClipboardDatabase.int(row, 4))
        }
        return facets
    }

    func page(query: String = "", filter: ClipboardFilter = .all, source: HistorySourceKey? = nil,
              limit: Int = 50, offset: Int = 0,
              level: ClipboardSearch.Level = .fuzzy) throws -> ClipboardPage {
        let database = try openDatabase()
        let (clause, values, ordering) = try resultQuery(query, filter: filter, source: source, level: level, in: database)
        var items: [ClipboardItem] = []
        try database.query("SELECT summary FROM items" + clause + " ORDER BY " + ordering + " LIMIT ? OFFSET ?",
                           values + [.integer(max(0, limit)), .integer(max(0, offset))]) {
            items.append(try JSONDecoder().decode(ClipboardItem.self, from: ClipboardDatabase.data($0, 0)))
        }
        return ClipboardPage(items: items, matchingCount: try database.integer("SELECT COUNT(*) FROM items" + clause, values),
                             totalCount: try database.integer("SELECT COUNT(*) FROM items"),
                             imageBytes: try database.integer("SELECT COALESCE(SUM(image_bytes), 0) FROM items"),
                             textBytes: try database.integer("SELECT COALESCE(SUM(text_bytes), 0) FROM items"))
    }

    // Index and summaries are read in one actor turn, using exactly the same ordering as pages.
    func resultSnapshot(query: String, filter: ClipboardFilter, source: HistorySourceKey? = nil, limit: Int,
                        retainingIDs: Set<UUID> = [], level: ClipboardSearch.Level = .fuzzy,
                        since: Date? = nil) throws -> ClipboardResultSnapshot {
        let signposter = HistoryPerformance.signposter
        let interval = signposter.beginInterval("History Result Snapshot", id: signposter.makeSignpostID())
        var references: [ClipboardHistoryReference] = []
        var completed = false
        defer {
            let failure = Task.isCancelled ? "cancelled" : "failed"
            let status = completed ? "complete" : failure
            signposter.endInterval("History Result Snapshot", interval,
                                   "count=\(references.count, privacy: .public) status=\(status, privacy: .public)")
        }
        let database = try openDatabase()
        let (clause, values, ordering) = try resultQuery(query, filter: filter, source: source, level: level,
                                                         since: since, in: database)
        try database.query("SELECT id, copied_at, has_image_preview FROM items" + clause + " ORDER BY " + ordering, values) { row in
            try Task.checkCancellation()
            guard let id = UUID(uuidString: ClipboardDatabase.text(row, 0)) else {
                throw ClipboardStorageError.invalidHistory
            }
            references.append(ClipboardHistoryReference(id: id,
                copiedAt: Date(timeIntervalSinceReferenceDate: ClipboardDatabase.real(row, 1)),
                hasImagePreview: ClipboardDatabase.int(row, 2) != 0))
        }
        // The index is already unique and ordered. Only walk the tail for retained rows.
        var requested = references.prefix(max(0, limit)).map(\.id)
        if !retainingIDs.isEmpty {
            requested += references.dropFirst(requested.count).compactMap { retainingIDs.contains($0.id) ? $0.id : nil }
        }
        let summaries = try summaries(for: requested, in: database)
        var page = ClipboardPage(items: requested.compactMap { summaries[$0] }, matchingCount: references.count,
                                 totalCount: 0, imageBytes: 0, textBytes: 0)
        try database.query("SELECT COUNT(*), COALESCE(SUM(image_bytes), 0), COALESCE(SUM(text_bytes), 0) FROM items") {
            page.totalCount = ClipboardDatabase.int($0, 0)
            page.imageBytes = ClipboardDatabase.int($0, 1)
            page.textBytes = ClipboardDatabase.int($0, 2)
        }
        scheduleSearchIndex(count: page.totalCount)
        completed = true
        #if PASKET_BENCHMARK
        return ClipboardResultSnapshot(references: references, page: page,
                                       matcherEvaluations: database.searchMatcher?.evaluations ?? 0)
        #else
        return ClipboardResultSnapshot(references: references, page: page)
        #endif
    }

    // Coalesce bursts of captures. Search remains available while the index
    // is cold or being refreshed, and no text index is written to disk.
    private func scheduleSearchIndex(count: Int) {
        guard searchIndex?.isCurrent != true else { return }
        searchIndex = nil
        guard ClipboardSearchIndex.supportedCounts.contains(count), indexBuild == nil else { return }
        indexBuild = Task(priority: .utility) { [weak self] in
            do { try await Task.sleep(for: .milliseconds(200)) }
            catch { return }
            await self?.buildSearchIndex()
        }
    }

    private func buildSearchIndex() async {
        defer { if !Task.isCancelled { indexBuild = nil } }
        guard !Task.isCancelled,
              let database = try? ClipboardDatabase(url: databaseURL, queryOnly: true),
              let index = try? ClipboardSearchIndex(database: database) else { return }
        do {
            while !index.ready {
                guard index.isCurrent else { return }
                try index.readBatch()
                await Task.yield()
            }
            if !Task.isCancelled, index.isCurrent { searchIndex = index }
        } catch {
            // A failed optional index never blocks a database search.
            return
        }
    }

    // Diagnostics may wait for a warm read. Interactive queries never wait.
    func waitForSearchIndex() async -> Bool {
        await indexBuild?.value
        return searchIndex?.isCurrent == true
    }

    func summaries(for ids: [UUID]) throws -> [UUID: ClipboardItem] {
        try summaries(for: ids, in: openDatabase())
    }

    private func summaries(for requested: [UUID], in database: ClipboardDatabase) throws -> [UUID: ClipboardItem] {
        var summaries: [UUID: ClipboardItem] = [:]
        // Bound parameter counts even when a large selected range has been loaded.
        for start in stride(from: 0, to: requested.count, by: 500) {
            try Task.checkCancellation()
            let ids = requested[start..<min(start + 500, requested.count)]
            let placeholders = Array(repeating: "?", count: ids.count).joined(separator: ",")
            try database.query("SELECT summary FROM items WHERE id IN (" + placeholders + ")",
                               ids.map { .text($0.uuidString) }) { row in
                let item = try JSONDecoder().decode(ClipboardItem.self, from: ClipboardDatabase.data(row, 0))
                summaries[item.id] = item
            }
        }
        return summaries
    }

    private func resultQuery(_ query: String, filter: ClipboardFilter, source: HistorySourceKey?, level: ClipboardSearch.Level,
                             since: Date? = nil, in database: ClipboardDatabase)
        throws -> (String, [ClipboardDatabase.Value], String) {
        let search = ClipboardSearch(query, level: level)
        var predicates: [String] = []
        var values: [ClipboardDatabase.Value] = []
        let ocrField = filter == .all || filter == .images ? "ocr_text" : "NULL"
        let rank = "pasket_search_rank(title, content, source_name, source_bundle, \(ocrField))"
        if let since {
            predicates.append("copied_at >= ?")
            values.append(.real(since.timeIntervalSinceReferenceDate))
        }
        switch source {
        case .bundle(let bundle):
            predicates.append("source_bundle = ?")
            values.append(.text(bundle))
        case .name(let name):
            predicates.append("source_bundle = '' AND source_name = ?")
            values.append(.text(name))
        case nil: break
        }
        if filter == .images { predicates.append("has_image_preview = 1") }
        else if let kind = filter.kind { predicates.append("kind = ?"); values.append(.text(kind.rawValue)) }
        if !search.isEmpty {
            if let searchIndex {
                try database.beginRead()
                if searchIndex.isCurrent, let ids = searchIndex.candidates(for: search) {
                    // One binding regardless of history size. SQLite can
                    // fetch sparse candidates by rowid before calling Swift.
                    predicates.append("rowid IN (SELECT value FROM json_each(?))")
                    values.append(.text(String(decoding: try JSONEncoder().encode(ids), as: UTF8.self)))
                }
            }
            try database.setSearch(search)
            predicates.append(rank + " > 0")
        }
        let clause = predicates.isEmpty ? "" : " WHERE " + predicates.joined(separator: " AND ")
        return (clause, values, "copied_at DESC, position DESC, id")
    }

    private func validate(_ history: ClipboardHistory) throws {
        guard history.version == 1 else { throw ClipboardStorageError.unsupportedVersion }
        guard history.retention?.isValid != false else { throw ClipboardStorageError.invalidRetention }
        guard Set(history.items.map(\.id)).count == history.items.count,
              history.items.allSatisfy({ item in
                  if let image = item.image {
                      return item.kind == .image && validImageNames(image) && image.byteCount >= 0
                          && image.byteCount <= ClipboardLimits.imageBytes && image.thumbnailByteCount >= 0
                          && image.thumbnailByteCount <= ClipboardLimits.imageBytes
                  }
                  if item.kind == .image { return false }
                  if item.kind == .file { return !item.files.isEmpty }
                  // The text limit applies at capture time. Saved entries can exceed the current limit.
                  return true
              }) else { throw ClipboardStorageError.invalidHistory }
    }

    private func openDatabase() throws -> ClipboardDatabase {
        if hasOpenedDatabase, !FileManager.default.fileExists(atPath: databaseURL.path) {
            throw CocoaError(.fileNoSuchFile)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let database = try ClipboardDatabase(url: databaseURL)
        let version = try database.integer("PRAGMA user_version")
        guard version <= 3 else { throw ClipboardStorageError.unsupportedVersion }
        guard version >= 0 else { throw ClipboardStorageError.invalidHistory }
        if version == 0 {
            guard try database.integer("SELECT COUNT(*) FROM sqlite_master WHERE type = 'table'") == 0 else {
                throw ClipboardStorageError.invalidHistory
            }
            var history = ClipboardHistory()
            if FileManager.default.fileExists(atPath: historyURL.path) {
                history = try JSONDecoder().decode(ClipboardHistory.self, from: Data(contentsOf: historyURL))
                try validate(history)
            }
            try database.transaction {
                try database.execute("""
                    CREATE TABLE items (
                        id TEXT PRIMARY KEY, fingerprint TEXT NOT NULL UNIQUE, kind TEXT NOT NULL,
                        title TEXT NOT NULL, content TEXT NOT NULL, source_name TEXT NOT NULL, source_bundle TEXT NOT NULL,
                        copied_at REAL NOT NULL, position INTEGER NOT NULL, has_image_preview INTEGER NOT NULL,
                        text_bytes INTEGER NOT NULL, image_bytes INTEGER NOT NULL,
                        image_name TEXT NOT NULL, thumbnail_name TEXT NOT NULL, summary BLOB NOT NULL, payload BLOB NOT NULL
                    )
                    """)
                try database.execute("CREATE INDEX items_recency ON items(copied_at DESC, position DESC, id)")
                try database.execute("CREATE INDEX items_kind_recency ON items(kind, copied_at DESC, position DESC, id)")
                try database.execute("CREATE TABLE settings (id INTEGER PRIMARY KEY CHECK(id = 1), payload BLOB NOT NULL)")
                try addImageOCRSchema(in: database)
                for item in history.items.reversed() { try upsert(item, in: database) }
                try writeSettings(history, in: database)
                try enforceLimits(in: database)
                try database.execute("PRAGMA user_version = 2")
            }
        } else if version == 1 {
            try database.transaction {
                try addImageOCRSchema(in: database)
                try database.execute("PRAGMA user_version = 2")
            }
        }
        if version < 3 {
            try database.transaction {
                // Only IDs survive consumption. A local edit or deletion must never
                // cause an older iCloud file to be imported again. The folder
                // column scopes pending operations to the local iCloud account ID.
                try database.execute("""
                    CREATE TABLE IF NOT EXISTS sync_events (
                        id TEXT PRIMARY KEY, folder TEXT, item_id TEXT UNIQUE,
                        copied_at REAL, uploaded INTEGER NOT NULL DEFAULT 0
                    )
                    """)
                try database.execute("CREATE INDEX IF NOT EXISTS sync_folder ON sync_events(folder) WHERE folder IS NOT NULL")
                try database.execute("PRAGMA user_version = 3")
            }
        }
        // Only collect media after the schema and any legacy import have committed.
        if !hasOpenedDatabase {
            _ = try settings(in: database)
            try didCommit(in: database)
        }
        hasOpenedDatabase = true
        return database
    }

    private func addImageOCRSchema(in database: ClipboardDatabase) throws {
        try database.execute("ALTER TABLE items ADD COLUMN ocr_state INTEGER NOT NULL DEFAULT 0")
        try database.execute("ALTER TABLE items ADD COLUMN ocr_token TEXT NOT NULL DEFAULT ''")
        try database.execute("ALTER TABLE items ADD COLUMN ocr_text TEXT NOT NULL DEFAULT ''")
        try database.execute("""
            CREATE TABLE image_ocr_settings (
                id INTEGER PRIMARY KEY CHECK(id = 1),
                is_enabled INTEGER NOT NULL DEFAULT 0,
                backfill_total INTEGER NOT NULL DEFAULT 0,
                backfill_paused INTEGER NOT NULL DEFAULT 0
            )
            """)
        try database.execute("INSERT INTO image_ocr_settings(id) VALUES (1)")
        try database.execute("""
            CREATE INDEX items_image_ocr_queue ON items(ocr_state, copied_at DESC, position DESC, id)
            WHERE \(Self.staticImagePredicate)
            """)
    }

    private func settings(in database: ClipboardDatabase) throws -> ClipboardHistory {
        var history: ClipboardHistory?
        try database.query("SELECT payload FROM settings WHERE id = 1") {
            history = try JSONDecoder().decode(ClipboardHistory.self, from: ClipboardDatabase.data($0, 0))
        }
        guard let history else { throw ClipboardStorageError.invalidHistory }
        try validate(history)
        return history
    }

    private func writeSettings(_ history: ClipboardHistory, in database: ClipboardDatabase) throws {
        let settings = ClipboardHistory(isPaused: history.isPaused, retention: history.retention)
        try validate(settings)
        try database.execute("INSERT OR REPLACE INTO settings(id, payload) VALUES(1, ?)", [.blob(try JSONEncoder().encode(settings))])
    }

    private func item(_ id: UUID, in database: ClipboardDatabase) throws -> ClipboardItem? {
        var item: ClipboardItem?
        try database.query("SELECT payload FROM items WHERE id = ?", [.text(id.uuidString)]) {
            item = try JSONDecoder().decode(ClipboardItem.self, from: ClipboardDatabase.data($0, 0))
        }
        return item
    }

    @discardableResult
    private func upsert(_ incoming: ClipboardItem, in database: ClipboardDatabase, isCapture: Bool = false,
                        sync: ClipboardSyncTarget? = nil, skipIncomingPasswords: Bool = false) throws -> ClipboardItem? {
        var item = incoming
        try database.query("SELECT id, summary FROM items WHERE fingerprint = ?", [.text(item.fingerprint)]) {
            guard let id = UUID(uuidString: ClipboardDatabase.text($0, 0)) else { throw ClipboardStorageError.invalidHistory }
            item.id = id
            // A duplicate outside the loaded history page must retain its confidential marker.
            if isCapture, item.isConcealed != true, item.kind != .file, item.kind != .image,
               try JSONDecoder().decode(ClipboardItem.self, from: ClipboardDatabase.data($0, 1)).isConcealed == true {
                item.isConcealed = true
            }
        }
        // Check after merging the marker, including for duplicates outside the loaded page.
        guard !skipIncomingPasswords || item.passwordMask == nil else { return nil }
        try validate(ClipboardHistory(items: [item]))
        if item.id != incoming.id {
            // Refreshed bookmarks can make two previously distinct paths converge.
            try database.execute("DELETE FROM items WHERE id = ?", [.text(incoming.id.uuidString)])
        }
        let position = try database.integer("SELECT COALESCE(MAX(position), 0) + 1 FROM items")
        var summary = item
        summary.content = String(item.content.prefix(500))
        if summary.content.utf8.count < item.content.utf8.count {
            summary.summaryPasswordMask = item.passwordMask
        }
        let encoder = JSONEncoder()
        let queuesOCR = isCapture && item.image?.isGIF == false
            ? try database.integer("SELECT is_enabled FROM image_ocr_settings WHERE id = 1") == 1
            : false
        let replaceOCR = """
            items.fingerprint != excluded.fingerprint OR items.image_name != excluded.image_name
            OR (excluded.ocr_state = \(OCRState.new.rawValue) AND items.ocr_state IN (
                \(OCRState.unindexed.rawValue), \(OCRState.unavailable.rawValue), \(OCRState.failed.rawValue)))
            """
        try database.execute("""
            INSERT INTO items(id, fingerprint, kind, title, content, source_name, source_bundle, copied_at, position,
                has_image_preview, text_bytes, image_bytes, image_name, thumbnail_name, summary, payload, ocr_state, ocr_token)
            VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                fingerprint=excluded.fingerprint, kind=excluded.kind, title=excluded.title, content=excluded.content,
                source_name=excluded.source_name, source_bundle=excluded.source_bundle, copied_at=excluded.copied_at,
                position=excluded.position, has_image_preview=excluded.has_image_preview,
                text_bytes=excluded.text_bytes, image_bytes=excluded.image_bytes,
                image_name=excluded.image_name, thumbnail_name=excluded.thumbnail_name,
                summary=excluded.summary, payload=excluded.payload,
                ocr_state=CASE WHEN \(replaceOCR) THEN excluded.ocr_state ELSE items.ocr_state END,
                ocr_token=CASE WHEN \(replaceOCR) THEN excluded.ocr_token ELSE items.ocr_token END,
                ocr_text=CASE WHEN \(replaceOCR) THEN '' ELSE items.ocr_text END
            """, [.text(item.id.uuidString), .text(item.fingerprint), .text(item.kind.rawValue), .text(item.title), .text(item.content),
                  .text(item.source.name), .text(item.source.bundleIdentifier ?? ""), .real(item.copiedAt.timeIntervalSinceReferenceDate),
                  .integer(position), .integer(item.hasImagePreview ? 1 : 0), .integer(item.textByteCount), .integer(item.imageByteCount),
                  .text(item.image?.fileName ?? ""), .text(item.image?.thumbnailName ?? ""),
                  .blob(try encoder.encode(summary)), .blob(try encoder.encode(item)),
                  .integer(queuesOCR ? OCRState.new.rawValue : OCRState.unindexed.rawValue),
                  .text(queuesOCR ? UUID().uuidString : "")])
        if isCapture {
            // A fresh capture supersedes the previous copy. A local paste (.touch)
            // only changes recency and must not publish anything.
            try database.execute("UPDATE sync_events SET item_id = NULL WHERE item_id = ?", [.text(item.id.uuidString)])
            if let sync, ClipboardSyncRecord.canSend(item, skipPasswords: sync.skipPasswords) {
                try database.execute("""
                    INSERT INTO sync_events(id, folder, item_id, copied_at) VALUES(?, ?, ?, ?)
                    """, [.text(UUID().uuidString), .text(sync.accountID.uuidString), .text(item.id.uuidString),
                          .real(item.copiedAt.timeIntervalSinceReferenceDate)])
            }
        }
        return item
    }

    private func enforceLimits(in database: ClipboardDatabase) throws {
        guard let retention = try settings(in: database).retention else { return }
        try delete(retentionPlan(retention, in: database, now: Date()), in: database)
    }

    private func unavailableFileIDs(in database: ClipboardDatabase) throws -> Set<String> {
        var ids: Set<String> = []
        try database.query("SELECT payload FROM items WHERE kind = ?", [.text(ClipboardKind.file.rawValue)]) {
            let item = try JSONDecoder().decode(ClipboardItem.self, from: ClipboardDatabase.data($0, 0))
            if !ClipboardFileAccess.areAvailable(item.files) { ids.insert(item.id.uuidString) }
        }
        return ids
    }

    func previewRetention(_ retention: ClipboardRetention, now: Date = Date()) throws -> ClipboardRetentionPlan {
        guard retention.isValid else { throw ClipboardStorageError.invalidRetention }
        return try retentionPlan(retention, in: openDatabase(), now: now)
    }

    // The preview is checked again inside the same transaction that saves settings and deletes rows.
    // Even a different set of victims with the same count and size requires another confirmation.
    func applyRetention(_ retention: ClipboardRetention, confirmed: ClipboardRetentionPlan? = nil,
                        now: Date = Date()) throws -> ClipboardRetentionResult {
        guard retention.isValid else { throw ClipboardStorageError.invalidRetention }
        let database = try openDatabase()
        var result = ClipboardRetentionResult.applied
        try database.transaction {
            let plan = try retentionPlan(retention, in: database, now: now)
            if plan.count > 0, plan != confirmed {
                result = .confirmationRequired(plan)
                return
            }
            var history = try settings(in: database)
            history.retention = retention
            try writeSettings(history, in: database)
            try delete(plan, in: database)
        }
        if case .applied = result { try didCommit(in: database) }
        return result
    }

    private func retentionPlan(_ retention: ClipboardRetention, in database: ClipboardDatabase,
                               now: Date) throws -> ClipboardRetentionPlan {
        var entries: [ClipboardRetentionEntry] = []
        try database.query("""
            SELECT id, copied_at, text_bytes, image_bytes,
                length(payload) + length(summary) + length(CAST(content AS BLOB))
                + length(CAST(title AS BLOB)) + length(CAST(source_name AS BLOB))
                + length(CAST(source_bundle AS BLOB)) + length(CAST(fingerprint AS BLOB)) + length(CAST(ocr_text AS BLOB)),
                image_name, thumbnail_name
            FROM items ORDER BY copied_at DESC, position DESC, id
            """) { row in
            entries.append(ClipboardRetentionEntry(
                id: ClipboardDatabase.text(row, 0), copiedAt: Date(timeIntervalSinceReferenceDate: ClipboardDatabase.real(row, 1)),
                textBytes: ClipboardDatabase.int(row, 2), imageBytes: ClipboardDatabase.int(row, 3),
                recordBytes: ClipboardDatabase.int(row, 4), imageName: ClipboardDatabase.text(row, 5),
                thumbnailName: ClipboardDatabase.text(row, 6)))
        }
        let cutoff = retention.maximumAgeDays.map { now.addingTimeInterval(-Double($0) * 86_400) }
        var remainingText = retention.maximumTextBytes ?? Int.max
        var remainingImages = retention.maximumImageBytes ?? Int.max
        var remainingItems = retention.maximumItems ?? Int.max
        var textExceeded = false
        var imagesExceeded = false
        var deleted: [ClipboardRetentionEntry] = []
        var survivingImages: Set<String> = []
        for entry in entries {
            var remove = cutoff.map { entry.copiedAt < $0 } ?? false
            if !remove, entry.textBytes > 0 {
                textExceeded = textExceeded || entry.textBytes > remainingText
                remove = textExceeded
                if !remove { remainingText -= entry.textBytes }
            }
            if !remove, entry.imageBytes > 0 {
                imagesExceeded = imagesExceeded || entry.imageBytes > remainingImages
                remove = imagesExceeded
                if !remove { remainingImages -= entry.imageBytes }
            }
            if !remove {
                remove = remainingItems == 0
                if !remove { remainingItems -= 1 }
            }
            if remove { deleted.append(entry) }
            else if !entry.imageName.isEmpty {
                survivingImages.insert(entry.imageName)
                survivingImages.insert(entry.thumbnailName)
            }
        }
        // Database records contain bookmarks and metadata, never the referenced original file bytes.
        // Shared or in-flight image files will not be released by this cleanup.
        let pending = pendingImages.values.reduce(into: Set<String>()) { $0.formUnion($1) }
        var countedImages = survivingImages.union(pending)
        var bytes = 0
        for entry in deleted {
            bytes += entry.recordBytes
            for name in [entry.imageName, entry.thumbnailName] where isManagedImageName(name) {
                if countedImages.insert(name).inserted,
                   let size = try? mediaDirectory.appendingPathComponent(name).resourceValues(forKeys: [.fileSizeKey]).fileSize {
                    bytes += size
                }
            }
        }
        return ClipboardRetentionPlan(settings: retention, entries: deleted, estimatedBytes: bytes)
    }

    private func delete(_ plan: ClipboardRetentionPlan, in database: ClipboardDatabase) throws {
        for entry in plan.entries {
            try database.execute("DELETE FROM items WHERE id = ?", [.text(entry.id)])
        }
    }

    private func didCommit(in database: ClipboardDatabase) throws {
        // Start the quiet period over after a write, even during a batch build.
        indexBuild?.cancel()
        indexBuild = nil
        searchIndex = nil
        var names: Set<String> = []
        try database.query("SELECT image_name, thumbnail_name FROM items WHERE image_name != ''") {
            names.insert(ClipboardDatabase.text($0, 0))
            names.insert(ClipboardDatabase.text($0, 1))
        }
        committedImageNames = names
        try cleanImages()
        // Reclaim substantial free space without compacting the database on every copy.
        let pageSize = try database.integer("PRAGMA page_size")
        let freePages = try database.integer("PRAGMA freelist_count")
        let totalPages = try database.integer("PRAGMA page_count")
        if freePages > 0, freePages >= totalPages / 4, freePages * pageSize >= 4 * ClipboardRetention.mebibyte {
            try database.execute("VACUUM")
        }
    }

    func importImage(_ data: Data, source: ClipboardSource, at date: Date) throws -> ClipboardItem {
        guard data.count <= ClipboardLimits.imageBytes else { throw ClipboardStorageError.largeImage }
        guard let imageSource = CGImageSourceCreateWithData(data as CFData, nil),
              let (width, height) = imageDimensions(imageSource) else { throw ClipboardStorageError.invalidImage }
        guard width <= ClipboardLimits.imagePixels / height else { throw ClipboardStorageError.largeImage }
        let fullSizeOptions: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                              kCGImageSourceThumbnailMaxPixelSize: max(width, height),
                                              kCGImageSourceCreateThumbnailWithTransform: true,
                                              kCGImageSourceShouldCache: false]
        guard let image = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, fullSizeOptions as CFDictionary)
        else { throw ClipboardStorageError.invalidImage }
        let isGIF = CGImageSourceGetType(imageSource) as String? == UTType.gif.identifier
        let original = isGIF ? data : try Self.encodePNG(image)
        return try storeImage(original, image: image, imageSource: imageSource, isGIF: isGIF, source: source, at: date)
    }

    private func storeImage(_ original: Data, image: CGImage, imageSource: CGImageSource,
                            isGIF: Bool, source: ClipboardSource, at date: Date) throws -> ClipboardItem {
        guard original.count <= ClipboardLimits.imageBytes else { throw ClipboardStorageError.largeImage }

        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                      kCGImageSourceThumbnailMaxPixelSize: 480,
                                      kCGImageSourceCreateThumbnailWithTransform: true]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, options as CFDictionary)
        else { throw ClipboardStorageError.invalidImage }
        let thumbnailData = try Self.encodePNG(thumbnail)

        let hash = ClipboardItem.digest(original)
        let payload = ClipboardImage(fileName: hash + (isGIF ? ".gif" : ".png"), thumbnailName: hash + ".thumb.png",
                                     byteCount: original.count, thumbnailByteCount: thumbnailData.count, width: image.width, height: image.height)
        if FileManager.default.fileExists(atPath: databaseURL.path),
           let budget = try settings(in: openDatabase()).retention?.maximumImageBytes,
           payload.byteCount + payload.thumbnailByteCount > budget {
            throw ClipboardStorageError.imageBudget
        }
        let item = ClipboardItem(kind: .image, title: "Image · \(image.width) × \(image.height)", content: "\(image.width) × \(image.height)",
                                 source: source, copiedAt: date, fingerprint: "image:" + hash, image: payload)
        try FileManager.default.createDirectory(at: mediaDirectory, withIntermediateDirectories: true)
        try original.write(to: mediaDirectory.appendingPathComponent(payload.fileName), options: .atomic)
        try thumbnailData.write(to: mediaDirectory.appendingPathComponent(payload.thumbnailName), options: .atomic)
        pendingImages[item.id] = [payload.fileName, payload.thumbnailName]
        return item
    }

    nonisolated static func encodePNG(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { throw ClipboardStorageError.invalidImage }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw ClipboardStorageError.invalidImage }
        return data as Data
    }

    func imageData(_ image: ClipboardImage, thumbnail: Bool = false) throws -> Data {
        guard validImageNames(image) else { throw ClipboardStorageError.invalidHistory }
        let url = mediaDirectory.appendingPathComponent(thumbnail ? image.thumbnailName : image.fileName)
        guard FileManager.default.fileExists(atPath: url.path) else { throw ClipboardStorageError.missingImage }
        return try Data(contentsOf: url)
    }

    func mergedImage(_ items: [ClipboardItem], layout: ClipboardImageMergeLayout,
                     style: ClipboardImageMergeStyle) throws
        -> (item: ClipboardItem, png: Data, files: [ClipboardFile]) {
        guard ClipboardBatch.canMergeImages(items) else { throw ClipboardStorageError.invalidImage }
        return try ClipboardFileAccess.withResolvedFiles(items.compactMap(\.imageFile)) { urls, updated in
            var files = urls.makeIterator()
            let originals = try items.map { item -> URL in
                if let image = item.image {
                    guard validImageNames(image) else { throw ClipboardStorageError.invalidHistory }
                    return mediaDirectory.appendingPathComponent(image.fileName)
                }
                guard let url = files.next() else { throw ClipboardStorageError.missingImage }
                return url
            }
            // Measure first so even a sparse grid is bounded before allocating its bitmap.
            let sizes = try originals.map { url in
                try Task.checkCancellation()
                guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
                      let size = imageDimensions(source) else { throw ClipboardStorageError.invalidImage }
                guard size.width <= ClipboardLimits.imagePixels / size.height else { throw ClipboardStorageError.largeImage }
                return size
            }
            let background = style.background
            let canvas = try layout.canvas(for: sizes, background: background)
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: nil, width: canvas.width, height: canvas.height,
                                          bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { throw ClipboardStorageError.invalidImage }
            let bounds = CGRect(x: 0, y: 0, width: canvas.width, height: canvas.height)
            context.clear(bounds)
            if style.roundedCorners {
                // Clip the whole composition, including the gradient and shadows.
                let radius = min(32, bounds.width / 2, bounds.height / 2)
                context.addPath(CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil))
                context.clip()
            }
            if background != .transparent {
                guard let gradient = CGGradient(colorsSpace: space, colors: background.colors as CFArray,
                                                locations: nil) else { throw ClipboardStorageError.invalidImage }
                context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: bounds.maxY),
                                           end: CGPoint(x: bounds.maxX, y: 0), options: [])
                // Let each source image's alpha channel define its silhouette and shadow.
                context.setShadow(offset: CGSize(width: 0, height: -4), blur: 10, color: CGColor(gray: 0, alpha: 0.22))
            }
            for (url, frame) in zip(originals, canvas.frames) {
                try Task.checkCancellation()
                try autoreleasepool {
                    let image = try previewImage(at: url, maxPixelSize: Int(max(frame.width, frame.height)))
                    guard image.width == Int(frame.width), image.height == Int(frame.height)
                    else { throw ClipboardStorageError.invalidImage }
                    context.draw(image, in: frame)
                }
            }
            guard let image = context.makeImage() else { throw ClipboardStorageError.invalidImage }
            let png = try Self.encodePNG(image)
            guard let imageSource = CGImageSourceCreateWithData(png as CFData, nil)
            else { throw ClipboardStorageError.invalidImage }
            let source = ClipboardSource(name: "Pasket", bundleIdentifier: Bundle.main.bundleIdentifier)
            var item = try storeImage(png, image: image, imageSource: imageSource, isGIF: false, source: source, at: .now)
            item.title = "Merged Image · \(item.content)"
            return (item, png, updated)
        }
    }

    func previewImage(_ image: ClipboardImage, thumbnail: Bool = false) throws -> CGImage {
        guard validImageNames(image) else { throw ClipboardStorageError.invalidHistory }
        let url = mediaDirectory.appendingPathComponent(thumbnail ? image.thumbnailName : image.fileName)
        return try previewImage(at: url, maxPixelSize: thumbnail ? 480 : 1_600)
    }

    func previewImageFile(_ file: ClipboardFile, thumbnail: Bool = false, includeAnimation: Bool = true) throws
        -> (image: CGImage, file: ClipboardFile, animatedData: Data?) {
        try ClipboardFileAccess.withResolvedFiles([file]) { urls, updated in
            let url = urls[0]
            let image = try previewImage(at: url, maxPixelSize: thumbnail ? 480 : 1_600)
            let animatedData = thumbnail || !includeAnimation ? nil : (try? animatedGIFData(at: url))
            return (image, updated[0], animatedData)
        }
    }

    private func animatedGIFData(at url: URL) throws -> Data? {
        guard url.pathExtension.lowercased() == "gif" else { return nil }
        let resources = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard resources.isRegularFile == true, let size = resources.fileSize, size <= ClipboardLimits.imageBytes else { return nil }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let data = try file.read(upToCount: ClipboardLimits.imageBytes + 1),
              data.count <= ClipboardLimits.imageBytes,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(source) as String? == UTType.gif.identifier,
              CGImageSourceGetCount(source) > 1,
              let (width, height) = imageDimensions(source), width <= ClipboardLimits.imagePixels / height
        else { return nil }
        return data
    }

    private func imageDimensions(_ source: CGImageSource) -> (width: Int, height: Int)? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { return nil }
        // ImageIO applies the orientation when decoding the first frame.
        if let orientation = properties[kCGImagePropertyOrientation] as? Int, (5...8).contains(orientation) {
            return (height, width)
        }
        return (width, height)
    }

    private func previewImage(at url: URL, maxPixelSize: Int) throws -> CGImage {
        guard FileManager.default.fileExists(atPath: url.path) else { throw ClipboardStorageError.missingImage }
        let options: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options as CFDictionary),
              let preview = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { throw ClipboardStorageError.invalidImage }
        return preview
    }

    func hasImage(_ image: ClipboardImage) -> Bool {
        validImageNames(image) && FileManager.default.isReadableFile(atPath: mediaDirectory.appendingPathComponent(image.fileName).path)
    }

    func discardImportedImage(_ item: ClipboardItem) throws {
        pendingImages[item.id] = nil
        try cleanImages()
    }

    private func cleanImages() throws {
        guard FileManager.default.fileExists(atPath: mediaDirectory.path) else { return }
        let names = committedImageNames.union(pendingImages.values.reduce(into: Set<String>()) { $0.formUnion($1) })
        for file in try FileManager.default.contentsOfDirectory(at: mediaDirectory, includingPropertiesForKeys: nil) {
            // Only remove files owned by this storage format.
            if isManagedImageName(file.lastPathComponent), !names.contains(file.lastPathComponent) {
                try FileManager.default.removeItem(at: file)
            }
        }
    }

    private func validImageNames(_ image: ClipboardImage) -> Bool {
        image.fileName.range(of: #"\A[a-f0-9]{64}\.(?:gif|png)\z"#, options: .regularExpression) != nil
            && image.thumbnailName == image.fileName.dropLast(4) + ".thumb.png"
    }

    private func isManagedImageName(_ name: String) -> Bool {
        name.range(of: #"\A[a-f0-9]{64}\.(?:gif|png|thumb\.png)\z"#, options: .regularExpression) != nil
    }
}

extension ClipboardPersistence {
    struct SyncPlan: Sendable {
        var uploads = [UUID]()
        var removals = [UUID]()
        var downloads = Set<UUID>()
    }

    func syncPlan(in accountID: UUID, candidates: [UUID] = []) throws -> SyncPlan {
        var plan = SyncPlan()
        let database = try openDatabase()
        try database.query("""
            SELECT e.id, i.id IS NULL
            FROM sync_events e LEFT JOIN items i ON e.item_id = i.id
            WHERE e.folder = ? AND (e.uploaded = 0 OR i.id IS NULL)
            """, [.text(accountID.uuidString)]) { row in
            guard let id = UUID(uuidString: ClipboardDatabase.text(row, 0)) else { return }
            if ClipboardDatabase.int(row, 1) != 0 { plan.removals.append(id) }
            else { plan.uploads.append(id) }
        }
        // Only look up files still present, regardless of how many events were
        // previously consumed, removed by retention, or seen on another account.
        plan.downloads = Set(candidates)
        for start in stride(from: 0, to: candidates.count, by: 500) {
            try Task.checkCancellation()
            let ids = candidates[start..<min(start + 500, candidates.count)]
            let placeholders = Array(repeating: "?", count: ids.count).joined(separator: ",")
            try database.query("SELECT id FROM sync_events WHERE id IN (" + placeholders + ")",
                               ids.map { .text($0.uuidString) }) { row in
                if let id = UUID(uuidString: ClipboardDatabase.text(row, 0)) { plan.downloads.remove(id) }
            }
        }
        return plan
    }

    func outgoingRecord(_ id: UUID, deviceID: UUID, skipPasswords: Bool) throws -> ClipboardSyncRecord? {
        var result: ClipboardSyncRecord?
        var skipped = false
        try openDatabase().query("""
            SELECT i.payload, e.copied_at FROM sync_events e
            JOIN items i ON i.id = e.item_id WHERE e.id = ? AND e.uploaded = 0
            """, [.text(id.uuidString)]) { row in
            let item = try JSONDecoder().decode(ClipboardItem.self, from: ClipboardDatabase.data(row, 0))
            guard ClipboardSyncRecord.canSend(item, skipPasswords: skipPasswords) else {
                skipped = true
                return
            }
            result = ClipboardSyncRecord(
                copiedAt: Date(timeIntervalSinceReferenceDate: ClipboardDatabase.real(row, 1)),
                source: item.source, deviceID: deviceID,
                text: item.image == nil ? item.content : nil, image: try item.image.map { try imageData($0) },
                isConcealed: item.isConcealed)
        }
        // If filtering changed while offline, never replay a skipped upload later.
        if skipped { try didRemoveUpload(id) }
        return result
    }

    func didUpload(_ id: UUID) throws {
        try openDatabase().execute("""
            UPDATE sync_events SET uploaded = 1, copied_at = NULL WHERE id = ?
            """, [.text(id.uuidString)])
    }

    func didRemoveUpload(_ id: UUID) throws {
        try openDatabase().execute("""
            UPDATE sync_events SET folder = NULL, item_id = NULL, copied_at = NULL WHERE id = ?
            """, [.text(id.uuidString)])
    }

    // Import through the same image validation, deduplication, OCR and retention paths
    // as local copies. No pasteboard write, local copy event or new upload is generated.
    func receive(_ record: ClipboardSyncRecord, id: UUID, skipPasswords: Bool, excludedApps: Set<String>) throws -> ClipboardItem? {
        let database = try openDatabase()
        let key = [ClipboardDatabase.Value.text(id.uuidString)]
        try Task.checkCancellation()
        guard try database.integer("SELECT COUNT(*) FROM sync_events WHERE id = ?", key) == 0 else { return nil }
        let history = try settings(in: database)
        guard !history.isPaused else { return nil }
        let limits = history.retention ?? .default
        var importedImage: ClipboardItem?
        defer {
            if let importedImage {
                pendingImages[importedImage.id] = nil
                try? cleanImages()
            }
        }
        var saved: ClipboardItem?
        try database.transaction {
            try database.execute("INSERT INTO sync_events(id) VALUES(?)", key)
            guard record.source.name.utf8.count <= 1_024, (record.source.bundleIdentifier?.utf8.count ?? 0) <= 1_024,
                  record.copiedAt.timeIntervalSinceNow <= 300,
                  record.copiedAt >= Date.distantPast,
                  !excludedApps.contains(record.source.bundleIdentifier?.lowercased() ?? "") else { return }
            if let days = limits.maximumAgeDays, record.copiedAt.timeIntervalSinceNow < -Double(days) * 86_400 { return }
            var item: ClipboardItem
            switch (record.text, record.image) {
            case (let text?, nil):
                guard text.utf8.count <= ClipboardLimits.imageBytes, text.dropFirst(limits.maximumTextCharacters).isEmpty,
                      text.utf8.count <= (limits.maximumTextBytes ?? Int.max),
                      text.contains(where: { !$0.isWhitespace }) else { return }
                item = ClipboardItem.text(text, source: record.source, at: record.copiedAt)
                item.isConcealed = record.isConcealed
            case (nil, let data?):
                guard record.isConcealed != true else { return }
                do {
                    item = try importImage(data, source: record.source, at: record.copiedAt)
                    importedImage = item
                } catch ClipboardStorageError.imageBudget { return }
            default: throw ClipboardSyncError.invalidRecord
            }
            guard try database.integer("SELECT COUNT(*) FROM items WHERE fingerprint = ? AND copied_at >= ?",
                                       [.text(item.fingerprint), .real(item.copiedAt.timeIntervalSinceReferenceDate)]) == 0
            else { return }
            item.deviceID = record.deviceID
            try Task.checkCancellation()
            saved = try upsert(item, in: database, isCapture: true, skipIncomingPasswords: skipPasswords)
            if saved != nil { try enforceLimits(in: database) }
        }
        if saved != nil { try didCommit(in: database) }
        return saved
    }
}
