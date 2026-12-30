import SwiftUI

struct ClipboardHistoryViewport<Row: View, Footer: View>: View {
    let layout: ClipboardHistoryLayout
    let selectedID: UUID?
    let revision: UUID
    let load: (Range<Int>) async -> Void
    var isSearchingHistory = false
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
        let visible = layout.visibleEntries(in: renderBounds.minY..<renderBounds.maxY)
        let items = layout.itemRange(in: visible)
        let rows = layout.entries[visible].map { entry in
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
                ZStack(alignment: .topLeading) {
                    ForEach(rows) { element in
                        let entry = element.entry
                        ViewportRow(version: rowVersion, entry: entry, build: row)
                            .equatable()
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .frame(height: entry.height)
                            .padding(.horizontal, ClipboardHistoryLayout.inset)
                            .offset(y: entry.y)
                    }
                }
                // Reserve the discovered index independently of loaded summary pages.
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .frame(height: layout.height, alignment: .topLeading)
                if canLoadBroaderMatches {
                    footer()
                        .frame(height: ClipboardHistoryLayout.footerHeight)
                }
            }
        }
        .scrollPosition($position)
        .onScrollGeometryChange(for: CGRect.self) { $0.visibleRect } action: { _, rect in
            viewport = rect
            // Keep half the overscan ahead of each edge. Selection and search
            // expansion still use the exact visible rect, including small moves.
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
