import Foundation
import SQLite3

nonisolated struct ClipboardDatabaseError: LocalizedError {
    let message: String
    var errorDescription: String? { "History database error: \(message)" }
}

// Connections are owned and used only by ClipboardPersistence's actor.
nonisolated final class ClipboardDatabase {
    private var handle: OpaquePointer?
    #if PASKET_BENCHMARK
    private(set) var searchMatcher: ClipboardSearch.Matcher?
    #endif
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(url: URL, queryOnly: Bool = false) throws {
        // Mixing read-only and writable file handles can fail the next
        // BEGIN IMMEDIATE with SQLITE_IOERR_LOCK (EBADF) on macOS.
        let flags = queryOnly ? SQLITE_OPEN_READWRITE : SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE
        guard sqlite3_open_v2(url.path, &handle, flags, nil) == SQLITE_OK else {
            let error = failure()
            sqlite3_close(handle)
            handle = nil
            throw error
        }
        // The optional search index can fall back immediately on contention.
        if queryOnly {
            try execute("PRAGMA query_only = ON")
        } else {
            sqlite3_busy_timeout(handle, 2_000)
        }
    }

    func setSearch(_ search: ClipboardSearch) throws {
        let matcher = ClipboardSearch.Matcher(search)
        #if PASKET_BENCHMARK
        searchMatcher = matcher
        #endif
        let retained = Unmanaged.passRetained(matcher).toOpaque()
        // SQLite owns this query's matcher until the connection closes (also on registration failure).
        guard sqlite3_create_function_v2(handle, "pasket_search_rank", 5, SQLITE_UTF8, retained, { context, _, values in
            guard let values else { sqlite3_result_int(context, 0); return }
            guard let data = sqlite3_user_data(context) else { sqlite3_result_int(context, 0); return }
            let matcher = Unmanaged<ClipboardSearch.Matcher>.fromOpaque(data).takeUnretainedValue()
            #if PASKET_BENCHMARK
            matcher.evaluations += 1
            #endif
            func string(_ value: OpaquePointer?) -> String {
                guard let bytes = sqlite3_value_text(value) else { return "" }
                return String(decoding: UnsafeBufferPointer(start: bytes, count: Int(sqlite3_value_bytes(value))), as: UTF8.self)
            }
            let rank = matcher.rank(fieldCount: 4, field: { string(values[$0]) }, imageText: { string(values[4]) })
            sqlite3_result_double(context, rank)
        }, nil, nil, { data in
            if let data { Unmanaged<ClipboardSearch.Matcher>.fromOpaque(data).release() }
        }) == SQLITE_OK else {
            throw failure()
        }
        sqlite3_progress_handler(handle, 128, { _ in Task.isCancelled ? 1 : 0 }, nil)
    }

    deinit { sqlite3_close(handle) }

    var hasMoved: Bool {
        var moved: Int32 = 0
        return sqlite3_file_control(handle, "main", SQLITE_FCNTL_HAS_MOVED, &moved) != SQLITE_OK || moved != 0
    }

    // A result read has a dedicated connection. Pin the database snapshot
    // before validating an index built on another connection. Closing this
    // connection at the end of the read releases the snapshot.
    func beginRead() throws {
        try execute("BEGIN")
        _ = try integer("PRAGMA user_version")
    }

    enum Value {
        case text(String), integer(Int), real(Double), blob(Data)
    }

    func execute(_ sql: String, _ values: [Value] = []) throws {
        try query(sql, values) { _ in }
    }

    func query(_ sql: String, _ values: [Value] = [], row: (OpaquePointer) throws -> Void) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw failure() }
        defer { sqlite3_finalize(statement) }
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            let result: Int32
            switch value {
            case .text(let string):
                result = string.utf8CString.withUnsafeBufferPointer {
                    sqlite3_bind_text(statement, index, $0.baseAddress, Int32($0.count - 1), transient)
                }
            case .integer(let integer): result = sqlite3_bind_int64(statement, index, Int64(integer))
            case .real(let double): result = sqlite3_bind_double(statement, index, double)
            case .blob(let data):
                result = data.withUnsafeBytes { sqlite3_bind_blob(statement, index, $0.baseAddress, Int32($0.count), transient) }
            }
            guard result == SQLITE_OK else { throw failure() }
        }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: try row(statement)
            case SQLITE_DONE: return
            case SQLITE_INTERRUPT where Task.isCancelled: throw CancellationError()
            default: throw failure()
            }
        }
    }

    func integer(_ sql: String, _ values: [Value] = []) throws -> Int {
        var result = 0
        try query(sql, values) { result = Int(sqlite3_column_int64($0, 0)) }
        return result
    }

    static func text(_ statement: OpaquePointer, _ column: Int32) -> String {
        guard let bytes = sqlite3_column_text(statement, column) else { return "" }
        return String(decoding: UnsafeBufferPointer(start: bytes, count: Int(sqlite3_column_bytes(statement, column))), as: UTF8.self)
    }

    static func int(_ statement: OpaquePointer, _ column: Int32) -> Int {
        Int(sqlite3_column_int64(statement, column))
    }

    static func real(_ statement: OpaquePointer, _ column: Int32) -> Double {
        sqlite3_column_double(statement, column)
    }

    static func data(_ statement: OpaquePointer, _ column: Int32) -> Data {
        guard let bytes = sqlite3_column_blob(statement, column) else { return Data() }
        return Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, column)))
    }

    func transaction(_ body: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE")
        do {
            try body()
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    private func failure() -> ClipboardDatabaseError {
        ClipboardDatabaseError(message: handle.map { String(cString: sqlite3_errmsg($0)) } ?? "Could not open history.")
    }
}
