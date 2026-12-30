import Foundation
import SQLite3

// Owned by ClipboardPersistence. Each bucket is a bitmap of records containing
// a character or adjacent pair. Collisions only add candidates. The database's
// regular matcher still checks the complete fields, including OCR.
nonisolated final class ClipboardSearchIndex {
    private static let buckets = 2_048
    private static let batchSize = 128
    private static let maxFieldBytes = 16 * 1_024
    // Skip small histories and cap the bitmaps at 16 MiB.
    static let supportedCounts = batchSize...65_536
    private let database: ClipboardDatabase
    private let version: Int
    private let words: Int
    private var bits: [UInt64]
    private var unchecked: [UInt64]
    private var rowIDs: [Int] = []
    private(set) var ready = false

    init?(database: ClipboardDatabase) throws {
        self.database = database
        version = try database.integer("PRAGMA data_version")
        let count = try database.integer("SELECT COUNT(*) FROM items")
        guard Self.supportedCounts.contains(count) else { return nil }
        words = (count + 63) / 64
        bits = .init(repeating: 0, count: Self.buckets * words)
        unchecked = .init(repeating: 0, count: words)
        rowIDs.reserveCapacity(count)
    }

    // This connection never writes. All writes, even from another store, change
    // its data_version. Replacing the database file also invalidates its rowids.
    var isCurrent: Bool {
        !database.hasMoved && (try? database.integer("PRAGMA data_version")) == version
    }

    // Release the read lock after each batch so a foreground write need not
    // wait for the entire history to be indexed.
    func readBatch() throws {
        guard !ready else { return }
        let start = rowIDs.count
        let predicate = rowIDs.last == nil ? "" : " WHERE rowid > ?"
        let values: [ClipboardDatabase.Value] = rowIDs.last.map { [.integer($0)] } ?? []
        try database.query("""
            SELECT rowid, title, content, source_name, source_bundle, ocr_text FROM items
            """ + predicate + " ORDER BY rowid LIMIT \(Self.batchSize)", values) { row in
            try Task.checkCancellation()
            let word = rowIDs.count / 64
            guard word < words else { throw CancellationError() }
            let flag = UInt64(1) << (rowIDs.count % 64)
            rowIDs.append(ClipboardDatabase.int(row, 0))
            for column: Int32 in 1...5 {
                guard sqlite3_column_bytes(row, column) <= Self.maxFieldBytes,
                      Self.visit(ClipboardDatabase.text(row, column), pairs: true, { bucket in
                          bits[bucket * words + word] |= flag
                      }) else {
                    unchecked[word] |= flag
                    break
                }
            }
        }
        ready = rowIDs.count - start < Self.batchSize
    }

    // Only prune for simple ASCII and Han text. Keep arbitrary Unicode, NULs,
    // combining marks and locale-sensitive forms on the original search path.
    // Punctuation breaks pairs and is left for the full matcher.
    private static func visit(_ text: String, pairs: Bool, _ add: (Int) -> Void) -> Bool {
        var previous: Int?
        for scalar in text.unicodeScalars {
            let value = Int(scalar.value)
            let key: Int
            switch value {
            case 65...90: key = value + 32
            case 97...122, 48...57, 0x4e00...0x9fff: key = value
            case 9...13, 32...126, 0x3001, 0x3002, 0xff0c, 0xff1a:
                previous = nil
                continue
            default: return false
            }
            add(key % buckets)
            if pairs, let previous { add((previous * 131 + key) % buckets) }
            previous = key
        }
        return true
    }

    func candidates(for search: ClipboardSearch) -> [Int]? {
        guard ready, !search.isEmpty else { return nil }
        var keys: Set<Int> = []
        guard Self.visit(search.query, pairs: search.level == .literal, { keys.insert($0) }),
              !keys.isEmpty else { return nil }
        var matches = [UInt64](repeating: .max, count: words)
        for key in keys {
            let base = key * words
            for word in 0..<words { matches[word] &= bits[base + word] }
        }
        var result: [Int] = []
        for word in 0..<words {
            var flags = matches[word] | unchecked[word]
            while flags != 0 {
                result.append(rowIDs[word * 64 + flags.trailingZeroBitCount])
                flags &= flags - 1
            }
        }
        return result
    }
}
