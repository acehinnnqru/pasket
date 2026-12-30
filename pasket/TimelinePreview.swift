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

        var initialDelay: Duration {
            switch self {
            case .focus: .milliseconds(350)
            case .hover: .milliseconds(500)
            }
        }
    }

    struct Request: Equatable {
        // A quick reopen can start a new dwell on the same item before SwiftUI sees the dismissal.
        let id = UUID()
        let target: Target?
        let delay: Duration
    }

    private static let changeDelay = Duration.milliseconds(180)
    private(set) var visible: Target?
    private(set) var pending: Request?
    private var awaitingInitialFocus = false

    func displayedID(focus: UUID?, pinned: Bool) -> UUID? {
        pinned ? focus : visible?.id
    }

    // On reopening, focus may still belong to the previous search until results load.
    mutating func beginPresentation(focus: UUID?, loading: Bool) {
        cancelAutomatic()
        awaitingInitialFocus = true
        if !loading { resultsLoaded(focus: focus) }
    }

    mutating func resultsLoaded(focus: UUID?) {
        guard awaitingInitialFocus else { return }
        awaitingInitialFocus = false
        if let focus { move(to: .focus(focus)) }
    }

    mutating func move(to target: Target) {
        awaitingInitialFocus = false
        if visible?.id == target.id {
            visible = target
            pending = nil
        } else if pending?.target != target {
            pending = Request(target: target, delay: visible == nil ? target.initialDelay : Self.changeDelay)
        }
    }

    // A page load, a group action or a new capture can also move focus.
    mutating func focusChanged(to id: UUID?) {
        guard case .focus = pending?.target ?? visible else { return }
        if let id { move(to: .focus(id)) }
        else { cancelAutomatic() }
    }

    mutating func leave(_ id: UUID) {
        // A second exit event must not restart an in-progress dismissal.
        let target = pending == nil ? visible : pending?.target
        guard target == .hover(id) else { return }
        // Allow the pointer to cross the gap to the preview or enter another row.
        pending = visible == nil ? nil : Request(target: nil, delay: Self.changeDelay)
    }

    mutating func hoverPreview(_ hovering: Bool) {
        guard pending?.target == nil else { return }
        if hovering { pending = nil }
        else if case .hover(let id) = visible { leave(id) }
    }

    mutating func complete(_ request: Request) {
        guard request == pending else { return }
        visible = request.target
        pending = nil
    }

    mutating func cancelAutomatic() {
        awaitingInitialFocus = false
        pending = nil
        visible = nil
    }
}
