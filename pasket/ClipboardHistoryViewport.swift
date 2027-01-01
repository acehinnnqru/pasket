import SwiftUI

// Read once when leaving search. Recording scroll events must not redraw the panel.
@MainActor final class HistoryViewportPosition {
    var offset = 0.0 // Points in a scroll view, first row index in numbered mode.
}

struct ClipboardHistoryViewport<Row: View, Footer: View>: View {
    let layout: ClipboardHistoryLayout
    let selectedID: UUID?
    let revision: UUID
    let load: (Range<Int>) async -> Void
    var isSearchingHistory = false
    var jumpID: UUID?
    var viewportPosition: HistoryViewportPosition?
    var restoreOffset: Double?
    var reuseSearchRows = false
    var canLoadBroaderMatches = false
    var isLoadingBroaderMatches = false
    var loadBroaderMatches: () async -> Void = {}
    @ViewBuilder var footer: () -> Footer
    @ViewBuilder var row: (ClipboardHistoryLayout.Entry) -> Row
    // A new viewport from the parent can carry different row data and actions
    // even for the same revision (e.g. a placeholder was just populated).
    private let rowVersion = UUID()
    @State private var viewport = CGRect(x: 0, y: 0, width: TimelineFrames.defaultWidth, height: TimelineFrames.height)
    @State private var renderBounds = CGRect(x: 0, y: 0, width: TimelineFrames.defaultWidth, height: TimelineFrames.height)
    @State private var position = ScrollPosition(edge: .top)
    @State private var isUserScrolling = false
    @State private var expansionRequested = false

    private struct LoadRequest: Equatable {
        let revision: UUID
        let pages: Range<Int>
    }

    // The panel can replace a text result in place. Management, headers and
    // image strips retain their own identities and item-specific state.
    private enum RenderID: Hashable {
        case entry(ClipboardHistoryLayout.Entry.ID)
        case result(Int)
    }

    private struct RenderEntry: Identifiable {
        let id: RenderID
        let entry: ClipboardHistoryLayout.Entry
    }

    // The index already knows every row's position and the document size.
    // Measuring the entire stack when just one row enters is unnecessary.
    private struct DocumentLayout: Layout {
        let rows: [RenderEntry]
        let height: CGFloat

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            let width = proposal.width ?? TimelineFrames.defaultWidth
            return CGSize(width: width.isFinite ? width : TimelineFrames.defaultWidth, height: height)
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            let inset = ClipboardHistoryLayout.inset
            let width = max(0, bounds.width - 2 * inset)
            for (view, row) in zip(subviews, rows) {
                let entry = row.entry
                view.place(at: CGPoint(x: bounds.minX + inset, y: bounds.minY + entry.y + entry.height / 2),
                           anchor: .leading, proposal: ProposedViewSize(width: width, height: entry.height))
            }
        }
    }

    // Reuse rows only across local scroll updates. Dependencies read inside
    // the builder continue to update the row through SwiftUI observation.
    private struct ViewportRow: View, Equatable {
        let version: UUID
        let entry: ClipboardHistoryLayout.Entry
        let build: (ClipboardHistoryLayout.Entry) -> Row

        nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.version == rhs.version && lhs.entry.id == rhs.entry.id
        }

        var body: some View { build(entry) }
    }

    var body: some View {
        #if PASKET_BENCHMARK
        let _ = RenderProbe.active?.viewportBodies += 1
        let _ = RenderProbe.active?.scroll = { [binding = $position] y in
            binding.wrappedValue.scrollTo(y: y)
        }
        #endif
        let bounds: Range<Double> = renderBounds.minY..<renderBounds.maxY
        let visible = layout.visibleEntries(in: bounds)
        let items = layout.itemRange(in: layout.visibleEntries(in: bounds, overscan: ClipboardHistoryLayout.prefetch))
        let rows = layout.entries[visible].compactMap { entry -> RenderEntry? in
            // The panel reserves the group gap but draws the time in its first row.
            if !layout.management, case .batch = entry.id { return nil }
            if reuseSearchRows, isSearchingHistory, case .item = entry.id, let index = entry.itemIndex {
                return RenderEntry(id: .result(index), entry: entry)
            }
            return RenderEntry(id: .entry(entry.id), entry: entry)
        }
        let pageSize = ClipboardHistoryLayout.pageSize
        // Keep task identity stable while moving within the same batch of summaries.
        let pages = items.isEmpty ? 0..<0 : (items.lowerBound / pageSize)..<((items.upperBound - 1) / pageSize + 1)
        ScrollView {
            VStack(spacing: 0) {
                DocumentLayout(rows: rows, height: layout.height) {
                    ForEach(rows) { element in
                        ViewportRow(version: rowVersion, entry: element.entry, build: row)
                            .equatable()
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                if canLoadBroaderMatches {
                    footer()
                        .frame(height: ClipboardHistoryLayout.footerHeight)
                }
            }
        }
        .scrollPosition($position)
        .onAppear { viewportPosition?.offset = viewport.minY }
        .onScrollGeometryChange(for: CGRect.self) { $0.visibleRect } action: { _, rect in
            viewport = rect
            viewportPosition?.offset = rect.minY
            // Keep half the extra rows ahead of each edge between updates.
            // Reveal and search expansion still use the exact visible rectangle.
            if rect.height != renderBounds.height || abs(rect.minY - renderBounds.minY) >= ClipboardHistoryLayout.overscan / 2 {
                renderBounds = rect
            }
            #if PASKET_BENCHMARK
            RenderProbe.active?.offset = rect.minY
            #endif
            if isUserScrolling, rect.maxY >= layout.height { requestExpansion() }
        }
        .onScrollPhaseChange { _, phase in
            isUserScrolling = phase == .interacting || phase == .decelerating
            if phase == .interacting {
                expansionRequested = false
                if viewport.maxY >= layout.height { requestExpansion() }
            }
        }
        .task(id: LoadRequest(revision: revision, pages: pages)) {
            await load((pages.lowerBound * pageSize)..<(pages.upperBound * pageSize))
        }
        .focusable(false)
        .onChange(of: selectedID) { revealSelection() }
        // A wider search can move the same selected item to another page.
        .onChange(of: selectedID.flatMap { layout.entry(for: $0)?.y }) {
            if isSearchingHistory && !isUserScrolling { revealSelection() }
        }
        .onChange(of: renderBounds.height) { revealSelection() }
        .onChange(of: jumpID) {
            guard let jumpID, jumpID == selectedID, let entry = layout.entry(for: jumpID) else { return }
            let offset = entry.y + (entry.height - viewport.height) / 2
            position.scrollTo(y: max(0, min(offset, layout.height - viewport.height)))
        }
        // Restore after focus changes because the user may have scrolled away from the selection.
        .onChange(of: restoreOffset) {
            guard let restoreOffset else { return }
            let height = layout.height + (canLoadBroaderMatches ? ClipboardHistoryLayout.footerHeight : 0)
            position.scrollTo(y: max(0, min(restoreOffset, height - viewport.height)))
        }
    }

    private func revealSelection() {
        if let selectedID,
           let offset = layout.scrollOffset(revealing: selectedID, in: viewport.minY..<viewport.maxY) {
            position.scrollTo(y: offset)
        }
    }

    private func requestExpansion() {
        guard canLoadBroaderMatches, !isLoadingBroaderMatches, !expansionRequested else { return }
        expansionRequested = true
        Task {
            await loadBroaderMatches()
        }
    }
}
