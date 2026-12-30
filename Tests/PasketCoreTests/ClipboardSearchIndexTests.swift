import Foundation
import Testing
@testable import PasketCore

struct ClipboardSearchIndexTests {
    @Test func queryOnlyObserversAllowCapturesAfterOverlappingReads() throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "history.sqlite")
        try ClipboardDatabase(url: url).execute("CREATE TABLE items (content TEXT)")
        let observer = try ClipboardDatabase(url: url, queryOnly: true)
        #expect(try observer.integer("PRAGMA query_only") == 1)
        #expect(throws: ClipboardDatabaseError.self) {
            try observer.execute("INSERT INTO items VALUES ('unexpected')")
        }
        for i in 0..<5 {
            let version = try observer.integer("PRAGMA data_version")
            // A second index connection can close while a result read is pinned.
            do {
                let reader = try ClipboardDatabase(url: url)
                try reader.beginRead()
                let other = try ClipboardDatabase(url: url, queryOnly: true)
                #expect(try other.integer("SELECT COUNT(*) FROM items") == i)
                #expect(try reader.integer("SELECT COUNT(*) FROM items") == i)
            }
            let writer = try ClipboardDatabase(url: url)
            try writer.transaction {
                try writer.execute("INSERT INTO items VALUES (?)", [.text("Capture \(i)")])
            }
            #expect(try observer.integer("PRAGMA data_version") != version)
        }
        #expect(try observer.integer("SELECT COUNT(*) FROM items") == 5)
    }

    @Test func candidatesContainAllDirectMatchesAcrossWordsAndSearchLevels() throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let db = try ClipboardDatabase(url: directory.appending(path: "items.sqlite"))
        try db.execute("CREATE TABLE items (title TEXT, content TEXT, source_name TEXT, source_bundle TEXT, ocr_text TEXT)")
        let samples = [
            ["Project Note", "ab\ncd", "Safari", "com.apple.Safari", ""],
            ["LokiPhrase", "发布记录", "Terminal", "", "图像识别\n发布清单"],
            ["LP", "文档搜索", "预览", "", "OCR words"],
            ["IPv6", "a\0b", "école", "", ""],
            ["ＣＡＦＥ", "e\u{301}", "", "", "👩‍💻"],
            ["Alpha", "a\u{200b}bc", "", "", ""],
            ["", String(repeating: "x", count: 17_000) + "tail", "", "", ""]
        ]
        try db.transaction {
            for n in 0..<259 {
                let fields = n < samples.count ? samples[n] : ["Ordinary \(n)", "simple", "App", "", ""]
                try db.execute("INSERT INTO items VALUES(?, ?, ?, ?, ?)", fields.map { .text($0) })
            }
        }
        let index = try #require(try ClipboardSearchIndex(database: db))
        try index.readBatch()
        #expect(index.candidates(for: ClipboardSearch("partial")) == nil)
        while !index.ready { try index.readBatch() }
        for level in [ClipboardSearch.Level.literal, .initials, .fuzzy] {
            for query in ["note safari", "Project Note", "note note", "lp", "发布", "发布清单", "终端", "文搜",
                          "图像 terminal", "OCR", "cafe", "école", "ab", "abc", "a\0b", "👩‍💻", "I", "tail"] {
                let search = ClipboardSearch(query, level: level)
                guard let candidates = index.candidates(for: search) else { continue }
                for (offset, sample) in samples.enumerated() {
                    if search.rank(fields: Array(sample.prefix(4)), imageText: sample[4]) > 0 {
                        #expect(candidates.contains(offset + 1), "Missing \(query), \(level), row \(offset)")
                    }
                }
            }
        }
        let sparse = try #require(index.candidates(for: ClipboardSearch("发布清单", level: .literal)))
        #expect(sparse.contains(2))
        #expect(sparse.count < 10)
        #expect(index.candidates(for: ClipboardSearch("ordinary 258", level: .literal))?.contains(259) == true)
    }
}
