import SwiftUI

struct HistorySidebar: View {
    let store: ClipboardStore
    var onSelect: () -> Void
    @State private var facets: HistoryFacets?
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(nsImage: PasketMenuIcon.image)
                    .resizable().scaledToFit().frame(width: 22, height: 22)
                Text("Timeline").font(.system(size: 15, weight: .semibold))
            }
            .padding(.horizontal, 9)
            .frame(height: 54)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    heading("Content")
                    ForEach(ClipboardFilter.allCases) { filter in
                        sidebarButton(filter.title, symbol: filter.symbol,
                                      count: facets.map { $0.counts[filter, default: 0] },
                                      active: store.filter == filter) {
                            store.filter = filter
                        }
                        .accessibilityIdentifier("historyType-\(filter.rawValue)")
                    }
                    Divider().opacity(0.5).padding(.vertical, 10)
                    heading("Source app")
                    sidebarButton("All Apps", symbol: "square.grid.2x2", count: nil,
                                  active: store.sourceFilter == nil) {
                        store.sourceFilter = nil
                    }
                    .accessibilityIdentifier("historyAllSources")
                    ForEach(facets?.sources ?? []) { source in
                        sidebarButton(source.name, symbol: "app", count: source.count, source: source.id,
                                      active: store.sourceFilter == source.id) {
                            store.sourceFilter = store.sourceFilter == source.id ? nil : source.id
                        }
                    }
                    if failed {
                        Text("Source counts unavailable").foregroundStyle(.secondary)
                            .font(.system(size: 11)).padding(9)
                    }
                }
            }
            .focusable(false)
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
        .frame(width: 184)
        .background(Color.primary.opacity(0.028))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Timeline filters")
        .task(id: store.visibleCountsRevision) {
            guard store.visibleCountsRevision != nil else { return }
            do {
                let result = try await store.historyFacets()
                try Task.checkCancellation()
                facets = result
                failed = false
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.system(size: 12, weight: .medium))
            .foregroundStyle(.secondary).padding(.horizontal, 9).padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func sidebarButton(_ title: String, symbol: String, count: Int?, source: HistorySourceKey? = nil,
                               active: Bool, action: @escaping () -> Void) -> some View {
        Button {
            action()
            onSelect()
        } label: {
            HStack(spacing: 8) {
                HistorySourceIcon(source: source, symbol: symbol)
                    .frame(width: 16, height: 16).accessibilityHidden(true)
                Text(title).lineLimit(1)
                Spacer(minLength: 0)
                if let count {
                    Text(count.formatted()).font(.system(size: 11)).monospacedDigit()
                        .foregroundStyle(.secondary).fixedSize()
                }
            }
            .frame(minHeight: 18)
        }
        .buttonStyle(PasketButtonStyle(isActive: active))
        .focusable(false)
        .accessibilityAddTraits(active ? .isSelected : [])
        .help(title)
    }
}

private struct HistorySourceIcon: View {
    let source: HistorySourceKey?
    let symbol: String
    @State private var icon: NSImage?

    var body: some View {
        Group {
            if let icon {
                Image(nsImage: icon).resizable().scaledToFit()
            } else {
                Image(systemName: symbol)
            }
        }
        .task(id: source) {
            guard case .bundle(let id) = source,
                  let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return }
            icon = NSWorkspace.shared.icon(forFile: url.path)
        }
    }
}

struct HistoryBatchHeader: View {
    let time: Date
    let ids: [UUID]
    let isMarked: Bool
    let toggle: () -> Void

    var body: some View {
        HStack(spacing: 9) {
            Circle().fill(Color.accentColor).frame(width: 8, height: 8)
                .frame(width: 16)
            Text(time, format: .dateTime.hour().minute())
                .font(.system(size: 12, weight: .medium)).monospacedDigit()
            Text(ids.count == 1 ? "1 item" : "\(ids.count) items")
                .font(.system(size: 12)).foregroundStyle(.secondary)
            Spacer()
            if ids.count > 1 {
                Button(isMarked ? "Deselect Group" : "Select Group", action: toggle)
                    .buttonStyle(PasketButtonStyle(isActive: isMarked))
                    .controlSize(.small).focusable(false)
                    .accessibilityIdentifier("toggleTimelineGroup")
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 4)
    }
}

struct TimelineRail: ViewModifier {
    var visible = true

    func body(content: Content) -> some View {
        content
            .padding(.leading, visible ? 32 : 0)
            .background(alignment: .leading) {
                if visible {
                    Rectangle().fill(Color.secondary.opacity(0.22)).frame(width: 1)
                        .padding(.leading, 16).padding(.vertical, -ClipboardHistoryLayout.spacing / 2)
                }
            }
    }
}

// Inline group controls leave every numbered position available to the keyboard.
struct HistoryBatchTime: View {
    let reference: ClipboardHistoryReference
    let ids: [UUID]
    let isMarked: Bool
    let toggle: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            VStack(alignment: .trailing, spacing: 1) {
                Text(reference.copiedAt, format: .dateTime.month().day()).foregroundStyle(.secondary)
                Text(reference.copiedAt, format: .dateTime.hour().minute())
            }
            .font(.system(size: 11)).monospacedDigit()
            .frame(width: 66, alignment: .trailing)
            Group {
                if ids.first == reference.id {
                    if ids.count > 1 {
                        Button(action: toggle) {
                            Image(systemName: isMarked ? "checkmark.circle.fill" : "circle.dotted")
                                .frame(width: 14, height: 16)
                        }
                        .buttonStyle(PasketButtonStyle(isActive: isMarked))
                        .controlSize(.small).focusable(false)
                        .help(isMarked ? "Deselect group" : "Select group of \(ids.count) items")
                        .accessibilityLabel(isMarked ? "Deselect group" : "Select group of \(ids.count) items")
                    } else {
                        Circle().fill(Color.accentColor).frame(width: 8, height: 8)
                    }
                } else {
                    Rectangle().fill(Color.secondary.opacity(0.22)).frame(width: 1)
                        .padding(.vertical, -ClipboardHistoryLayout.spacing / 2)
                }
            }
            .frame(width: 32)
        }
    }
}
