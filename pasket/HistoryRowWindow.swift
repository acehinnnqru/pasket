import SwiftUI

// Both number keys and the list read the same slice, even between wheel events.
nonisolated struct HistoryRowWindow {
    static let maximumCapacity = 9
    static let pageStep = maximumCapacity / 2

    private(set) var capacity = maximumCapacity
    private(set) var first = 0

    mutating func reset() { first = 0 }

    func rows(in items: [ClipboardHistoryReference]) -> ArraySlice<ClipboardHistoryReference> {
        let start = min(first, max(0, items.count - capacity))
        return items[start..<min(items.count, start + capacity)]
    }

    mutating func resize(to slots: Int, selection: UUID?, in items: [ClipboardHistoryReference]) {
        let focused = rows(in: items).firstIndex { $0.id == selection }
        capacity = min(Self.maximumCapacity, max(1, slots))
        if let focused { reveal(focused, count: items.count) }
        else { scroll(by: 0, count: items.count) }
    }

    mutating func reveal(_ index: Int, count: Int) {
        first = min(first, max(0, count - capacity))
        if index < first { first = index }
        if index >= first + capacity { first = index - capacity + 1 }
    }

    mutating func center(_ index: Int, count: Int) {
        scroll(to: index - capacity / 2, count: count)
    }

    mutating func scroll(to index: Int, count: Int) {
        first = max(0, min(index, count - capacity))
    }

    mutating func scroll(by distance: Int, count: Int) {
        let end = max(0, count - capacity)
        scroll(to: min(first, end) + distance, count: count)
    }

    // Page the list and cursor together. A wheel gesture may have left the
    // selection outside the window. In that case start at the near edge.
    mutating func page(down: Bool, selection: UUID?, in items: [ClipboardHistoryReference]) -> UUID? {
        guard !items.isEmpty else { return nil }
        let visible = rows(in: items)
        let current = visible.firstIndex { $0.id == selection }
            ?? (down ? visible.startIndex : visible.endIndex - 1)
        let distance = down ? Self.pageStep : -Self.pageStep
        scroll(by: distance, count: items.count)
        return items[min(items.count - 1, max(0, current + distance))].id
    }
}

nonisolated struct HistoryWheelMotion {
    private var lastTime: TimeInterval?
    private var lastDirection = 0
    private var consecutiveTicks = 0
    private var remainder = 0.0

    mutating func steps(delta: Double, precise: Bool, time: TimeInterval, began: Bool = false) -> Int {
        guard delta != 0 else { return 0 }
        let direction = delta < 0 ? 1 : -1
        if began || direction != lastDirection || time - (lastTime ?? time) > 0.15 {
            consecutiveTicks = 0
            remainder = 0
        }
        lastTime = time
        lastDirection = direction

        if precise {
            // Trackpads already report accelerated distances. Keep sub-row motion
            // until it adds up to a deliberate step.
            remainder += abs(delta)
            let steps = Int(remainder / 32)
            remainder.formTruncatingRemainder(dividingBy: 32)
            return direction * min(steps, HistoryRowWindow.pageStep)
        }

        // One detent is one row. A sustained burst ramps up to four rows per tick.
        consecutiveTicks += 1
        return direction * min(HistoryRowWindow.pageStep, (consecutiveTicks + 1) / 2)
    }
}

// A background view keeps mouse clicks and hover on the SwiftUI row buttons.
// Listen only inside this list, leaving preview and settings scrolling native.
struct HistoryWheelMonitor: NSViewRepresentable {
    var onScroll: (Int) -> Void

    func makeNSView(context: Context) -> CaptureView { CaptureView() }

    func updateNSView(_ view: CaptureView, context: Context) {
        view.onScroll = onScroll
    }

    static func dismantleNSView(_ view: CaptureView, coordinator: ()) {
        view.stopMonitoring()
    }

    final class CaptureView: NSView {
        var onScroll: ((Int) -> Void)?
        private var motion = HistoryWheelMotion()
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopMonitoring()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, let window = self.window, event.window === window,
                      window.attachedSheet == nil, !self.isHiddenOrHasHiddenAncestor,
                      self.visibleRect.contains(self.convert(event.locationInWindow, from: nil)) else { return event }
                self.handleScroll(event)
                return nil
            }
        }

        func handleScroll(_ event: NSEvent) {
            // Stop on finger lift so a number key always hits the row the user saw.
            guard event.momentumPhase.isEmpty, abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX) else { return }
            let steps = motion.steps(delta: event.scrollingDeltaY, precise: event.hasPreciseScrollingDeltas,
                                     time: event.timestamp, began: event.phase.contains(.began))
            if steps != 0 { onScroll?(steps) }
        }

        func stopMonitoring() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            motion = HistoryWheelMotion()
        }
    }
}

struct HistoryRowList<Row: View, Footer: View>: View {
    let items: [ClipboardHistoryReference]
    let selectedID: UUID?
    let revision: UUID
    var jumpID: UUID?
    var viewportPosition: HistoryViewportPosition?
    var restoreOffset: Double?
    @Binding var window: HistoryRowWindow
    let acceptsScroll: Bool
    let load: (Range<Int>) async -> Void
    let canExpand: Bool
    let expand: () async -> Void
    @ViewBuilder var footer: () -> Footer
    @ViewBuilder var row: (ClipboardHistoryReference, Int) -> Row

    private struct LoadRequest: Equatable {
        let revision: UUID
        let pages: Range<Int>
    }

    var body: some View {
        let visible = window.rows(in: items)
        let spacing = ClipboardHistoryLayout.spacing
        let capacity = window.capacity
        let minimum: Double = 30
        let pageSize = ClipboardHistoryLayout.pageSize
        // Prefetch a screen on each side, keeping the task stable within a summary page.
        let start = max(0, visible.startIndex - capacity) / pageSize
        let end = (min(items.count, visible.endIndex + capacity) + pageSize - 1) / pageSize
        VStack(spacing: spacing) {
            GeometryReader { geometry in
                let height = max(0, (geometry.size.height + spacing) / Double(capacity) - spacing)
                VStack(spacing: spacing) {
                    ForEach(Array(visible.enumerated()), id: \.element.id) { offset, item in
                        row(item, offset + 1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .frame(height: height)
                    }
                }
            }
            .onGeometryChange(for: Int.self) { geometry in
                Int((geometry.size.height + spacing) / (minimum + spacing))
            } action: { slots in
                window.resize(to: slots, selection: selectedID, in: items)
            }
            // Keep all number positions stable when reaching the end of a search.
            if canExpand { footer() }
        }
        .padding(ClipboardHistoryLayout.inset)
        .background {
            if acceptsScroll { HistoryWheelMonitor(onScroll: scroll) }
        }
        .accessibilityScrollAction { edge in
            if edge == .bottom { scroll(capacity) }
            if edge == .top { scroll(-capacity) }
        }
        .onChange(of: selectedID, initial: true) {
            if let index = items.firstIndex(where: { $0.id == selectedID }) {
                window.reveal(index, count: items.count)
            }
        }
        .onChange(of: items.count) { window.scroll(by: 0, count: items.count) }
        .onChange(of: jumpID) {
            if let jumpID, jumpID == selectedID, let index = items.firstIndex(where: { $0.id == jumpID }) {
                window.center(index, count: items.count)
            }
        }
        .onChange(of: restoreOffset) {
            if let restoreOffset { window.scroll(to: Int(restoreOffset), count: items.count) }
        }
        .onChange(of: visible.startIndex, initial: true) {
            viewportPosition?.offset = Double(visible.startIndex)
        }
        .task(id: LoadRequest(revision: revision, pages: start..<end)) {
            await load((start * pageSize)..<(end * pageSize))
        }
    }

    private func scroll(_ distance: Int) {
        guard acceptsScroll else { return }
        let atEnd = window.rows(in: items).endIndex == items.count
        window.scroll(by: distance, count: items.count)
        if canExpand, distance > 0, atEnd { Task { await expand() } }
    }
}
