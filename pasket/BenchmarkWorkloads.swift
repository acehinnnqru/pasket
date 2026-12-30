#if PASKET_BENCHMARK
import AppKit

extension AppBenchmark {
    func seed() async throws {
        let persistence = ClipboardPersistence(directory: directory)
        let now = Date()
        var items: [ClipboardItem] = []
        for i in 0..<count {
            let source = ClipboardSource(name: "App \(i % 8)", bundleIdentifier: "example.app\(i % 8)")
            // Groups of five, spread across 35 days, all within the default age limit.
            let date = now.addingTimeInterval(-Double(i / 5 * (35 * 86400 * 5 / count) + i % 5 * 10))
            if i == 12 || i == 13 {
                items.append(try await persistence.importImage(png(i), source: source, at: date))
                continue
            }
            let text: String
            switch i % 10 {
            case 8: text = "https://example.com/releases/\(i)"
            case 9: text = "team\(i)@example.com"
            default:
                let body = String(repeating: "Review changes in the macOS client. 剪贴板测试记录。", count: i % 25 == 0 ? 32 : 2)
                text = "Project note \(i)\n" + body + (i % 20 == 0 ? "发布清单" : "")
            }
            items.append(.text(text, source: source, at: date))
        }
        try await persistence.save(ClipboardHistory(items: items, retention: ClipboardRetention(maximumItems: count)))
        store.copyStatistics.initializeIfNeeded(with: try await persistence.historicalCopyCounts())
    }

    func history() async throws {
        let geometry = try await measure("layout.timeline") {
            ClipboardHistoryLayout(store.resultReferences)
        }
        try check(geometry.entry(for: store.resultReferences[count - 1].id) != nil, "Last row")
        let facets = try await measure("history.facets") { try await store.historyFacets() }
        try check(facets.counts[.all] == count && facets.sources.count == 8, "Filter counts")
        try await measure("history.filter_links") {
            store.filter = .links
            await store.flush()
        }
        try check(store.matchingCount == (count + 1) / 10, "Type filter")
        store.filter = .all
        await store.flush()
        let last = store.resultReferences[count - 1].id
        try check(!store.items.contains { $0.id == last }, "Page already loaded")
        try await measure("history.jump_last_page") { await store.loadHistory(in: (count - 1)..<count) }
        try check(store.items.last?.id == last, "Loading distant page")
        let plan = try await measure("history.retention_preview") {
            await store.applyRetention(ClipboardRetention(maximumItems: count / 2))
        }
        try check(plan?.count == count - count / 2, "Retention confirmation")
        let ids = store.resultReferences.prefix(50).map(\.id)
        let folder = try await measure("management.export_50") { try await store.exportHistory(ids, to: directory) }
        let data = try Data(contentsOf: folder.appending(path: "history.json"))
        try check((try JSONSerialization.jsonObject(with: data) as? [Any])?.count == ids.count, "Export count")
        try FileManager.default.removeItem(at: folder)
    }

    func search() async throws {
        try await measure("search.body_hit") {
            store.query = "发布清单"
            await store.flush()
        }
        try check(store.matchingCount == (count + 19) / 20 && store.searchLevel == .literal, "Body search")
        let miss = "zzzzzzz"
        try await measure("search.miss") {
            store.query = miss
            await store.flush()
        }
        try check(store.matchingCount == 0 && store.searchLevel == .fuzzy, "Search fallback")
        store.query = ""
        await store.flush()
        // Independent reads isolate the cost of each pass on the same no-match query.
        let persistence = ClipboardPersistence(directory: directory)
        for level in [ClipboardSearch.Level.literal, .initials, .fuzzy] {
            let result = try await measure("snapshot.miss_\(level)") {
                try await persistence.resultSnapshot(query: miss, filter: .all, limit: 50, level: level)
            }
            try check(result.references.isEmpty && result.page.totalCount == count, "Search snapshot")
        }
    }

    private func capture(_ name: String) async throws {
        let before = store.copyStatistics.totalCount
        try await measure("capture." + name) {
            store.pollClipboard()
            await store.flush()
        }
        try check(store.copyStatistics.totalCount == before + 1, "Capturing " + name)
    }

    func clipboard(_ i: Int) async throws {
        let text = "Clipboard benchmark \(i)"
        for operation in ["text", "duplicate"] {
            board.clearContents()
            try check(board.setString(text, forType: .string), "Writing test text")
            try await capture(operation)
            try check(store.items.first?.content == text, "Captured text")
        }
        let item = store.items[0]
        let copied = try await measure("copy.text") {
            store.selectedID = store.items.first?.id
            let copied = await store.copySelection()
            await store.flush()
            return copied
        }
        try check(copied && board.string(forType: .string) == text, "Copying text")
        let target = ClipboardPasteController.Target(processIdentifier: 0, isActive: { true }, isTerminated: { false })
        try check(store.pasteQueue.start([item]), "Starting queue")
        let advanced = try await measure("queue.simulated_paste") {
            let delivered = await store.pasteQueue.advance(copy: { id, isCurrent in
                await store.copyItem(id, isCurrent: isCurrent) ? store.copiedChangeCount : nil
            }, paste: { change in
                await controller.pasteController.paste(to: target, invocationKeyCode: nil, expectedChangeCount: change) {}
            })
            await store.flush()
            return delivered
        }
        try check(advanced && !store.pasteQueue.isActive, "Delivering queued item")
        try await measure("management.delete_one") { try await store.deleteFromManagement([item.id]) }
        try check(store.totalCount == count - 1, "Deleting test entry")
        let file = directory.appending(path: "sample-\(i).txt")
        try Data(text.utf8).write(to: file)
        board.clearContents()
        try check(board.writeObjects([file as NSURL]), "Writing test file")
        try await capture("file")
        try check(store.items.first?.files.first?.name == file.lastPathComponent && store.totalCount == count, "Captured file")
    }

    func images(_ i: Int) async throws {
        if i == 0 {
            board.clearContents()
            try check(board.setData(try png(999), forType: .png), "Writing second image")
            store.pollClipboard()
            await store.flush()
        }
        let data = try png(1000 + i)
        board.clearContents()
        try check(board.setData(data, forType: .png), "Writing test image")
        try await capture("png")
        guard let item = store.items.first, let image = item.image,
              let other = store.items.dropFirst().first(where: { $0.image?.width == 1280 }) else {
            throw ClipboardStorageError.invalidImage
        }
        let thumbnail = try await measure("image.thumbnail") { try await store.managementImage(item, thumbnail: true) }
        try check(thumbnail?.size.width == 480, "Thumbnail")
        try await measure("image.preview") { await store.loadPreview(for: item) }
        try check(store.previewID == item.id && store.previewImage != nil, "Image preview")
        let url = directory.appending(path: "Images").appending(path: image.fileName)
        let result = try await measure("image.ocr") { await ClipboardImageOCR.recognize(url) }
        guard case .text(let text) = result, !text.isEmpty else { throw ClipboardStorageError.invalidImage }
        store.select(item.id)
        store.select(other.id, command: true)
        let merged = try await measure("image.merge_pair") {
            await store.copySelection(mergeLayout: .horizontal)
        }
        try check(merged && store.items.first?.image?.width == 2572 && board.data(forType: .png) != nil, "Image merge")
    }

    private func png(_ index: Int) throws -> Data {
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1280, pixelsHigh: 720,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 32),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { throw ClipboardStorageError.invalidImage }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: 1280, height: 720).fill()
        for line in 1...9 {
            "Pasket Benchmark  \(index)   Project note  \(line)".draw(at: NSPoint(x: 50, y: line * 68),
                withAttributes: [.font: NSFont.systemFont(ofSize: 36), .foregroundColor: NSColor.black])
        }
        guard let data = bitmap.representation(using: .png, properties: [:]) else { throw ClipboardStorageError.invalidImage }
        return data
    }
}
#endif
