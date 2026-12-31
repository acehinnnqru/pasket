import SwiftUI
import UniformTypeIdentifiers

// Only this modifier observes pending hover changes. The panel reads the visible preview.
struct TimelinePreviewDelay: ViewModifier {
    let preview: TimelinePreview
    let enabled: Bool
    let historyWindows: HistoryWindows?
    @Environment(\.pasketReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let request = enabled ? preview.pending : nil
        content.task(id: request) {
            historyWindows?.cancelPreviewFadeOut()
            guard let request else { return }
            do {
                try await Task.sleep(for: request.delay)
                try Task.checkCancellation()
                guard preview.pending == request else { return }
                if request.target == nil, !reduceMotion, let historyWindows {
                    // A new dwell invalidates completion of the previous fade.
                    historyWindows.fadeOutPreview { preview.complete(request) }
                } else {
                    preview.complete(request)
                }
            } catch {}
        }
    }
}

// The history panel and Management share counts and keep separate searches and filters.
struct HistoryFilters: View {
    private typealias Choice = HistoryFilterChoice

    struct Menu {
        let controlHeight: CGFloat
        let onDismiss: () -> Void
    }

    let store: ClipboardStore
    @Binding var filter: ClipboardFilter
    @Binding var source: HistorySourceKey?
    var menu: Menu?
    @State private var counts: [ClipboardFilter: Int]?
    @State private var apps: [HistoryFacets.Source] = []
    @State private var failed = false
    @State private var highlight: Choice?
    @FocusState private var focused: Bool
    @Environment(\.historyNormalMode) private var normalMode
    @Environment(\.historyKeymap) private var keymap

    private var currentChoice: Choice {
        let choice = highlight ?? .type(filter)
        // The selected app may still be loading or have lost its last entry.
        if case .app(let id?) = choice, !apps.contains(where: { $0.id == id }) { return .app(nil) }
        return choice
    }

    private func perform(_ shortcut: HistoryFilterShortcut) {
        switch shortcut {
        case .types: highlight = .type(filter)
        case .apps: highlight = .app(source)
        case .select(let type): select(.type(type))
        }
    }

    private func move(_ offset: Int) {
        highlight = currentChoice.moved(by: offset, sources: apps, withinColumn: normalMode)
    }

    private func select(_ choice: Choice) {
        switch choice {
        case .type(let value): filter = value
        case .app(let value): source = source == value ? nil : value
        }
        menu?.onDismiss()
    }

    var body: some View {
        Group {
            if let menu {
                HStack(alignment: .top, spacing: 8) {
                    types.frame(width: normalMode ? 208 : 178)
                    Divider()
                    VStack(alignment: .leading, spacing: rowSpacing) {
                        heading("Source app", .apps)
                        ScrollViewReader { reader in
                            ScrollView { sources }
                                .focusable(false)
                                .onChange(of: currentChoice) { _, choice in
                                    if case .app = choice { reader.scrollTo(choice) }
                                }
                        }
                        .frame(height: PasketPickerLayout.optionsHeight(optionCount: ClipboardFilter.allCases.count,
                                                                        controlHeight: menu.controlHeight))
                    }
                    .frame(width: 208)
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(PasketShape.menuInset)
                .focusable()
                .focusEffectDisabled()
                .focused($focused)
                .task {
                    // Let the search field finish resigning its editor before taking focus.
                    if !normalMode { await Task.yield() }
                    if !Task.isCancelled { focused = true }
                }
                .historyMenuKeys(enabled: normalMode, map: keymap, items: HistoryFilterShortcut.all,
                                 key: { $0.key(in: keymap) }, move: move, select: perform)
                .onKeyPress(.upArrow) { move(-1); return .handled }
                .onKeyPress(.downArrow) { move(1); return .handled }
                .onKeyPress(.rightArrow) { perform(.apps); return .handled }
                .onKeyPress(.leftArrow) { perform(.types); return .handled }
                .onKeyPress(.return) { select(currentChoice); return .handled }
                .onExitCommand(perform: menu.onDismiss)
            } else {
                ScrollView {
                    types
                    Divider().padding(.vertical, 10)
                    sources
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Timeline filters")
        .task(id: menu == nil ? store.historyCountsRevision : store.visibleCountsRevision) {
            guard !store.isLoading, !store.isStorageBlocked,
                  menu == nil || store.visibleCountsRevision != nil else { return }
            do {
                let result = try await store.historyFacets()
                try Task.checkCancellation()
                counts = result.counts
                apps = result.sources
                failed = false
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }

    private var rowSpacing: CGFloat { menu == nil ? 3 : PasketPickerLayout.optionGap }
    private var contentInset: CGFloat { menu == nil ? 9 : PasketPickerLayout.contentInset }

    private var types: some View {
        VStack(alignment: .leading, spacing: rowSpacing) {
            heading("Content", .types)
            ForEach(ClipboardFilter.allCases) { type in
                filterButton(.type(type), type.title, count: counts?[type, default: 0], active: filter == type)
                    .accessibilityIdentifier("historyType-\(type.rawValue)")
            }
        }
    }

    private var sources: some View {
        LazyVStack(alignment: .leading, spacing: rowSpacing) {
            if menu == nil { heading("Source app", .apps) }
            filterButton(.app(nil), "All Apps", count: nil, active: source == nil)
                .accessibilityIdentifier("historyAllSources")
            ForEach(apps) { app in
                filterButton(.app(app.id), app.name, count: app.count, active: source == app.id)
            }
            if failed {
                Text("Source counts unavailable").foregroundStyle(.secondary)
                    .font(.system(size: 11)).padding(.horizontal, contentInset).padding(.vertical, 9)
            }
        }
    }

    private func heading(_ title: String, _ shortcut: HistoryFilterShortcut) -> some View {
        let key = normalMode ? shortcut.key(in: keymap) : nil
        return HStack(spacing: 6) {
            Text(title).font(.system(size: 12, weight: .medium))
            if let key { ShortcutKeycap(key: key).accessibilityHidden(true) }
        }
        .foregroundStyle(.secondary)
        .frame(minHeight: normalMode ? ShortcutKeycap.height : nil)
        .padding(.horizontal, contentInset)
        .padding(.bottom, normalMode ? 0 : 4)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityHint(key.map { "Press \($0) to focus this column" } ?? "")
    }

    private func filterButton(_ choice: Choice, _ title: String, count: Int?, active: Bool) -> some View {
        let label = HStack(spacing: 8) {
            Group {
                switch choice {
                case .type(let type): Image(systemName: type.symbol)
                case .app(nil): Image(systemName: "square.grid.2x2")
                case .app(let key?): HistorySourceIcon(source: key)
                }
            }
            .frame(width: 16, height: 16).accessibilityHidden(true)
            Text(title).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            if let count {
                Text(count.formatted()).font(.system(size: 11)).monospacedDigit()
                    .foregroundStyle(Color.secondary).fixedSize()
            }
            if normalMode, case .type(let type) = choice,
               let key = HistoryFilterShortcut.select(type).key(in: keymap) {
                ShortcutKeycap(key: key).foregroundStyle(Color.secondary)
            }
        }
        return Group {
            if let menu {
                let highlighted = currentChoice == choice
                PasketPickerOption(isHighlighted: highlighted, isSelected: active,
                                   controlHeight: menu.controlHeight, action: { select(choice) }) {
                    label
                }
                .overlay {
                    if normalMode, highlighted {
                        PasketShape.control.strokeBorder(Color.accentColor.opacity(0.65))
                            .allowsHitTesting(false)
                    }
                }
                .onHover { if $0 { highlight = choice } }
            } else {
                Button { select(choice) } label: { label.frame(minHeight: 18) }
                    .buttonStyle(PasketButtonStyle(isActive: active))
                    .focusable()
                    .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .id(choice)
        .help(title)
    }
}

struct HistorySourceIcon: View {
    let source: HistorySourceKey
    @State private var icon: NSImage?

    private static let genericIcon = NSWorkspace.shared.icon(for: .applicationBundle)

    // A page of history can contain many copies from the same application.
    private static let icons: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 64
        return cache
    }()

    var body: some View {
        Image(nsImage: icon ?? Self.genericIcon).resizable().scaledToFit()
            .task(id: source) { icon = Self.image(for: source) }
    }

    private static func image(for source: HistorySourceKey) -> NSImage? {
        guard case .bundle(let id) = source else { return nil }
        if let cached = icons.object(forKey: id as NSString) { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        icons.setObject(image, forKey: id as NSString)
        return image
    }
}

// Both windows use the same ordered entries. The panel puts group actions in
// the time gutter, while Management reserves a header above each group.
struct HistoryTimeline<Cell: View, Footer: View>: View {
    let layout: ClipboardHistoryLayout
    let now: Date
    let focus: UUID?
    let marks: Set<UUID>
    let revision: UUID
    let isSearchingHistory: Bool
    let load: (Range<Int>) async -> Void
    let toggle: ([UUID]) -> Void
    var canExpand = false
    var expanding = false
    var expand: () async -> Void = {}
    @ViewBuilder var footer: () -> Footer
    @ViewBuilder var cell: (_ id: UUID, _ tile: Bool) -> Cell

    var body: some View {
        ClipboardHistoryViewport(layout: layout, selectedID: focus, revision: revision, load: load,
                                 isSearchingHistory: isSearchingHistory, reuseSearchRows: !layout.management,
                                 canLoadBroaderMatches: canExpand, isLoadingBroaderMatches: expanding,
                                 loadBroaderMatches: expand, footer: footer) { entry in
            switch entry.id {
            case .day(let date):
                TimelineDateHeading(date: date, now: now)
            case .batch(let time, let ids):
                HistoryBatchHeader(time: time, ids: ids, isMarked: marks.isSuperset(of: ids)) { toggle(ids) }
            case .item(let id):
                row(entry) { cell(id, false) }
            case .images(let ids):
                row(entry) {
                    HStack(spacing: 8) {
                        ForEach(ids, id: \.self) { id in
                            cell(id, true).frame(width: layout.management ? nil : 115)
                        }
                        if layout.management {
                            ForEach(ids.count..<3, id: \.self) { _ in Color.clear }
                        } else {
                            Spacer(minLength: 0)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func row<Content: View>(_ entry: ClipboardHistoryLayout.Entry, @ViewBuilder content: () -> Content) -> some View {
        if layout.management {
            content().modifier(TimelineRail())
        } else {
            content().modifier(TimelineStamp(entry: entry, layout: layout, marks: marks, focus: focus, toggle: toggle))
        }
    }
}

nonisolated struct HistoryButtonInputs: Equatable {
    let commands: UUID
    let item: ClipboardItem
    let selection: ClipboardSelection.RowState
    var number: String? = nil
    let tile: Bool
    var feedback = 0
    let query: String
}

// Keep the window's actions outside the label. A change to another row's
// selection doesn't rebuild this button. Masking and device names stay live.
struct HistoryButtonContent<Content: View>: View, Equatable {
    let inputs: HistoryButtonInputs
    let store: ClipboardStore
    var management: HistoryManagement?
    @ViewBuilder let content: (HistoryRow) -> Content

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool { lhs.inputs == rhs.inputs }

    // Keep the displayed entry alive even if a very tall window shows more
    // images than the cache retains. Completion only updates this child.
    private struct ThumbnailContent: View {
        let entry: HistoryThumbnails.Entry
        let draw: (HistoryThumbnails.Entry) -> Content

        var body: some View { draw(entry) }
    }

    var body: some View {
        #if PASKET_BENCHMARK
        let _ = RenderProbe.active?.buttonBuilds += 1
        #endif
        let item = inputs.item
        if item.hasImagePreview {
            let cache = management?.thumbnails ?? store.thumbnails
            let entry = cache.entry(for: item, keeping: management?.focus ?? store.selectedID)
            ThumbnailContent(entry: entry) { content(label($0)) }
                .task(id: ObjectIdentifier(entry)) {
                    if let management {
                        await management.loadThumbnail(for: item, entry: entry)
                    } else {
                        await store.loadThumbnail(for: item, entry: entry)
                    }
                }
        } else {
            content(label(nil))
        }
    }

    private func label(_ thumbnail: HistoryThumbnails.Entry?) -> HistoryRow {
        let item = inputs.item
        let selection = inputs.selection
        let unavailable = management == nil
            ? (item.kind == .file || item.kind == .image) && store.unavailableItems.contains(item.id)
            : thumbnail?.failed == true
        return HistoryRow(item: item, title: store.captureFilters.displayTitle(for: item),
                          source: store.syncPreferences.sourceLabel(for: item),
                          isSelected: selection.selected, isFocused: selection.focused, isMarked: selection.marked,
                          pasteFeedback: inputs.feedback, number: inputs.number, thumbnail: thumbnail?.image,
                          isUnavailable: unavailable,
                          tile: inputs.tile ? (management == nil ? .timeline : .management) : nil, query: inputs.query)
    }
}

struct HistoryRowRetry: View {
    var number: String?
    let retry: () -> Void

    var body: some View {
        Button(action: retry) {
            HStack(spacing: 6) {
                Text("Retry loading history")
                if let number { ShortcutKeycap(key: number) }
            }
        }
        .buttonStyle(PasketButtonStyle())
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
                                .pasketButtonIcon()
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

struct TimelineDateHeading: View {
    let date: Date
    let now: Date

    var body: some View {
        let calendar = Calendar.current
        let today = calendar.isDate(date, inSameDayAs: now)
        let yesterday = calendar.isDateInYesterday(date)
        return HStack(spacing: 12) {
            Text(today ? "Today" : yesterday ? "Yesterday" : date.formatted(date: .abbreviated, time: .omitted))
                .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                .help(date.formatted(date: .long, time: .omitted))
            Rectangle().fill(Color.secondary.opacity(0.18)).frame(height: 1)
        }
        .padding(.horizontal, 9)
        .accessibilityAddTraits(.isHeader)
    }
}

struct TimelineStamp: ViewModifier {
    let entry: ClipboardHistoryLayout.Entry
    let layout: ClipboardHistoryLayout
    let marks: Set<UUID>
    let focus: UUID?
    let toggle: ([UUID]) -> Void
    @State private var hover = false

    func body(content: Content) -> some View {
        if let group = entry.batchIndex, case .batch(let date, let ids) = layout.entries[group].id {
            let first = ids.first.flatMap { layout.entry(for: $0)?.y } == entry.y
            let last = ids.last.flatMap { layout.entry(for: $0)?.y } == entry.y
            let active = first && marks.isSuperset(of: ids)
            let focused = first && (focus.map { ids.contains($0) } ?? false)
            let label = ids.count == 1 ? (active ? "Unmark item" : "Mark for pasting")
                                        : (active ? "Deselect Group" : "Select Group")
            let count = ids.count == 1 ? "1 item" : "\(ids.count) items"
            HStack(spacing: 4) {
                ZStack(alignment: .topTrailing) {
                    if !(first && last) {
                        // Center the rail under the 14-point marker inside the small button's 9-point inset.
                        Rectangle().fill(.secondary.opacity(0.22)).frame(width: 1)
                            .padding(.top, first ? 26 : -ClipboardHistoryLayout.spacing / 2)
                            .padding(.bottom, last ? entry.height / 2 : -ClipboardHistoryLayout.spacing / 2)
                            .frame(width: 32)
                    }
                    if first {
                        Button { toggle(ids) } label: {
                            HStack(spacing: 8) {
                                Text(date, format: .dateTime.hour().minute())
                                    .monospacedDigit().lineLimit(1)
                                ZStack {
                                    if active || hover {
                                        Image(systemName: active ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(Color.accentColor)
                                    } else {
                                        Circle().fill(focused ? Color.accentColor : Color.secondary.opacity(0.55))
                                            .frame(width: 7, height: 7)
                                    }
                                }.pasketButtonIcon()
                            }
                            .foregroundStyle(.secondary)
                        }
                        .buttonStyle(PasketButtonStyle(isActive: active))
                        .frame(height: 36, alignment: .center)
                        .controlSize(.small)
                        .focusable(false)
                        .onHover { hover = $0 }
                        .accessibilityIdentifier("toggleTimelineGroup")
                        .accessibilityLabel(label)
                        .accessibilityValue("\(date.formatted(date: .omitted, time: .shortened)), \(count)")
                        .help("\(label) · \(count)")
                    }
                }
                .frame(width: 96, height: entry.height, alignment: .topTrailing)
                content
            }.padding(.trailing, 8)
        } else { content }
    }
}

struct MarkableHistoryCell<Row: View>: View {
    let order: Int?
    let tile: Bool
    let hasMarks: Bool
    let isSearching: Bool
    let toggle: () -> Void
    @ViewBuilder let row: () -> Row
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 4) {
            row()
            if !tile { mark }
        }
        .overlay(alignment: .bottomTrailing) {
            if tile { mark.padding(4) }
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }

    private var mark: some View {
        let visible = hovering || hasMarks || order != nil
        return Button(action: toggle) {
            ZStack {
                if let order {
                    Circle().fill(Color.accentColor)
                    Text(order.formatted()).monospacedDigit().fontWeight(.semibold)
                        .foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.5).padding(2)
                } else {
                    Circle().strokeBorder(.secondary, lineWidth: 1.25)
                }
            }
            .frame(width: 18, height: 18)
            .opacity(visible ? 1 : 0)
        }
        .buttonStyle(PasketButtonStyle())
        .allowsHitTesting(visible)
        .controlSize(.small).focusable(false)
        .disabled(isSearching)
        .accessibilityLabel(order == nil ? "Mark for pasting" : "Unmark item")
        .accessibilityValue(order.map { "Paste position \($0)" } ?? "")
        .help(order == nil ? "Mark for pasting" : "Remove from selection")
    }
}
