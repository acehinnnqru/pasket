import Foundation

nonisolated struct ClipboardSelection {
    private(set) var ids: Set<UUID> = []
    private(set) var focusedID: UUID?
    private(set) var anchorID: UUID?
    private var rangeBase: Set<UUID>?
    private var addsRange = false
    private(set) var markedIDs: Set<UUID> = []

    // Keep unrelated focus and mark changes out of a row's display inputs.
    struct RowState: Equatable {
        let selected: Bool
        let focused: Bool
        let marked: Bool
    }

    func rowState(for id: UUID) -> RowState {
        let selected = ids.contains(id)
        return RowState(selected: selected, focused: focusedID == id,
                        marked: markedIDs.contains(id) || (markedIDs.isEmpty && ids.count > 1 && selected))
    }

    mutating func selectMarked(_ orderedIDs: [UUID]) {
        guard let first = orderedIDs.first else { return }
        selectOnly(first)
        ids = Set(orderedIDs)
        markedIDs = ids
    }

    mutating func toggleMark() {
        guard let focusedID else { return }
        if !markedIDs.insert(focusedID).inserted { markedIDs.remove(focusedID) }
        ids = markedIDs.union([focusedID])
        anchorID = focusedID
        rangeBase = nil
    }

    mutating func move(to id: UUID, in order: [UUID], extending: Bool = false,
                       indexOf: ((UUID) -> Int?)? = nil) {
        let position = indexOf ?? order.firstIndex(of:)
        let marks = markedIDs.filter { position($0) != nil }
        select(id, in: order, shift: extending, indexOf: position)
        markedIDs = marks
        ids.formUnion(marks)
    }

    mutating func focus(_ id: UUID) {
        if ids.contains(id) { focusedID = id }
    }

    mutating func selectOnly(_ id: UUID?) {
        markedIDs = []
        ids = Set(id.map { [$0] } ?? [])
        focusedID = id
        anchorID = id
        rangeBase = nil
    }

    mutating func select(_ id: UUID, in order: [UUID], command: Bool = false, shift: Bool = false,
                         indexOf: ((UUID) -> Int?)? = nil) {
        let position = indexOf ?? order.firstIndex(of:)
        guard let end = position(id) else { return }
        markedIDs = []
        if shift, let anchorID, let start = position(anchorID) {
            if rangeBase == nil || addsRange != command {
                rangeBase = command ? ids : []
                addsRange = command
            }
            ids = (rangeBase ?? []).union(order[min(start, end)...max(start, end)])
            focusedID = id
        } else if command {
            if !ids.insert(id).inserted { ids.remove(id) }
            focusedID = ids.contains(id) ? id : order.first(where: { ids.contains($0) })
            anchorID = id
            rangeBase = nil
        } else {
            selectOnly(id)
        }
        markedIDs = ids
    }

    mutating func reconcile(with order: [UUID], fallback: UUID? = nil) {
        markedIDs.formIntersection(order)
        ids.formIntersection(order)
        rangeBase = rangeBase.map { $0.intersection(order) }
        if ids.isEmpty {
            selectOnly(fallback)
        } else {
            if focusedID.map({ ids.contains($0) }) != true {
                focusedID = order.first(where: { ids.contains($0) })
            }
            if anchorID.map({ order.contains($0) }) != true {
                anchorID = focusedID
                rangeBase = nil
            }
        }
    }
}
