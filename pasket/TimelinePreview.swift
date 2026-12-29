import Foundation

// Only automatic previews have transient state. The saved pin follows focus,
// including when multiple rows have been marked.
nonisolated struct TimelinePreview {
    enum Target: Equatable {
        case hover(UUID), focus(UUID)

        var id: UUID {
            switch self {
            case .hover(let id), .focus(let id): id
            }
        }
    }

    struct Request: Equatable {
        let target: Target?
        let delay: Duration
    }

    private(set) var visible: Target?
    private(set) var pending: Request?

    func displayedID(focus: UUID?, pinned: Bool) -> UUID? {
        pinned ? focus : visible?.id
    }

    mutating func move(to target: Target) {
        if visible?.id == target.id {
            visible = target
            pending = nil
        } else {
            pending = Request(target: target, delay: visible == nil ? .seconds(1) : .milliseconds(180))
        }
    }

    // A page load, a group action or a new capture can also move focus.
    mutating func focusChanged(to id: UUID?) {
        guard case .focus = pending?.target ?? visible else { return }
        if let id { move(to: .focus(id)) }
        else { cancelAutomatic() }
    }

    mutating func leave(_ id: UUID) {
        guard (pending?.target ?? visible) == .hover(id) else { return }
        // Allow the pointer to cross the gap to the preview or enter another row.
        pending = visible == nil ? nil : Request(target: nil, delay: .milliseconds(180))
    }

    mutating func hoverPreview(_ hovering: Bool) {
        guard case .hover = visible, pending?.target == nil else { return }
        pending = hovering ? nil : Request(target: nil, delay: .milliseconds(180))
    }

    mutating func complete(_ request: Request) {
        guard request == pending else { return }
        visible = request.target
        pending = nil
    }

    mutating func cancelAutomatic() {
        pending = nil
        visible = nil
    }
}
