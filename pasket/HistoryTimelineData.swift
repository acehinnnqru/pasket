import AppKit
import Observation

// A result has its own ordering, even when another window uses the same database.
// The paste panel can also have captures whose writes haven't published yet.
nonisolated struct HistoryNavigationIndex {
    let order: [UUID]
    let offsets: [UUID: Int]
    private let optimisticCount: Int

    init(references: [ClipboardHistoryReference], items: [ClipboardItem] = []) {
        let positions = Dictionary(uniqueKeysWithValues: references.enumerated().lazy.map { ($1.id, $0) })
        let optimistic = items.compactMap { positions[$0.id] == nil ? $0.id : nil }
        optimisticCount = optimistic.count
        order = optimistic + references.map(\.id)
        offsets = optimistic.isEmpty ? positions : Dictionary(uniqueKeysWithValues: order.enumerated().lazy.map { ($1, $0) })
    }

    func referenceOffset(for id: UUID) -> Int? {
        guard let offset = offsets[id], offset >= optimisticCount else { return nil }
        return offset - optimisticCount
    }

    func insertionPoint(for offset: Int, in items: [ClipboardItem]) -> Int {
        var low = 0, high = items.count
        while low < high {
            let mid = (low + high) / 2
            if (referenceOffset(for: items[mid].id) ?? -1) < offset { low = mid + 1 }
            else { high = mid }
        }
        return low
    }
}

// A viewport task may disappear during a drag. Finish each page once for all
// readers of that revision, including keyboard navigation and retry actions.
@MainActor @Observable
final class HistoryPages {
    private struct Request: Hashable {
        let revision: UUID
        let generation: Int
        let offset: Int
    }

    @ObservationIgnored private var pending: [Request: Task<Void, Never>] = [:]
    private(set) var isLoading = false

    func load(_ range: Range<Int>, references: [ClipboardHistoryReference], revision: UUID, generation: Int = 0,
              isLoaded: (UUID) -> Bool,
              read: @escaping @MainActor (ArraySlice<ClipboardHistoryReference>) async -> Void) async {
        let range = range.clamped(to: references.indices)
        guard !range.isEmpty else { return }
        let size = ClipboardHistoryLayout.pageSize
        let start = range.lowerBound / size * size
        for offset in stride(from: start, to: range.upperBound, by: size) {
            guard !Task.isCancelled else { return }
            let request = Request(revision: revision, generation: generation, offset: offset)
            if let task = pending[request] {
                await task.value
                continue
            }
            let page = references[offset..<min(offset + size, references.count)]
            if page.allSatisfy({ isLoaded($0.id) }) { continue }
            isLoading = true
            let task = Task {
                await read(page)
                pending[request] = nil
                isLoading = !pending.isEmpty
            }
            pending[request] = task
            await task.value
        }
    }

    func flush() async {
        while let task = pending.values.first { await task.value }
    }
}

// Only the image row observes its own result. Keep each window's eviction
// and invalidation independent of the other's filter, selection and lifetime.
@MainActor
final class HistoryThumbnails {
    @MainActor @Observable
    final class Entry {
        let copiedAt: Date
        var image: NSImage?
        var failed = false
        @ObservationIgnored var task: Task<Void, Never>?

        init(copiedAt: Date) { self.copiedAt = copiedAt }
    }

    private var entries: [UUID: Entry] = [:]
    private var order: [UUID] = []
    private let capacity: Int

    init(capacity: Int = 32) {
        precondition(capacity > 0)
        self.capacity = capacity
    }

    subscript(id: UUID) -> NSImage? { entries[id]?.image }

    func entry(for item: ClipboardItem, keeping focus: UUID?) -> Entry {
        let id = item.id
        if let entry = entries[id], entry.copiedAt == item.copiedAt {
            if order.last != id {
                order.removeAll { $0 == id }
                order.append(id)
            }
            return entry
        }
        entries[id]?.task?.cancel()
        let entry = Entry(copiedAt: item.copiedAt)
        entries[id] = entry
        order.removeAll { $0 == id }
        order.append(id)
        if order.count > capacity {
            let index = order.first == focus && capacity > 1 ? 1 : 0
            entries[order.remove(at: index)] = nil
        }
        return entry
    }

    func load(_ entry: Entry, read: @escaping @MainActor () async -> NSImage?) async {
        if let task = entry.task { await task.value; return }
        guard entry.image == nil, !Task.isCancelled else { return }
        let task = Task {
            defer { entry.task = nil }
            guard !Task.isCancelled else { return }
            let image = await read()
            guard !Task.isCancelled else { return }
            entry.image = image
            entry.failed = image == nil
        }
        entry.task = task
        await task.value
    }

    func remove(_ id: UUID) {
        guard let entry = entries.removeValue(forKey: id) else { return }
        entry.task?.cancel()
        entry.image = nil
        order.removeAll { $0 == id }
    }

    func removeAll(where shouldRemove: (UUID) -> Bool = { _ in true }) {
        for id in order where shouldRemove(id) { remove(id) }
    }
}
