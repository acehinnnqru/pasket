import SwiftUI

struct HistoryManagementView: View {
    @Bindable var model: HistoryManagement
    let onClose: () -> Void
    @State private var choosingDate = false
    @State private var pendingDeletion: Set<UUID> = []
    @State private var confirmingDeletion = false
    @FocusState private var searching: Bool

    private let sidebarWidth: CGFloat = 196
    private var store: ClipboardStore { model.store }
    private var canAct: Bool {
        !model.loading && !model.busy && !model.checked.isEmpty && store.canToggleCollection && !store.isCopying
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider().opacity(0.5)
            HStack(spacing: 0) {
                HistoryFilters(store: store, filter: $model.filter, source: $model.source)
                    .padding(12)
                    .frame(width: sidebarWidth)
                    .background(Color.primary.opacity(0.028))
                Divider()
                history
                Divider()
                inspector
            }
        }
        .frame(minWidth: 940, minHeight: 520)
        .modifier(PasketSurface())
        .modifier(PasketPickerOverlay())
        .onWindowEscape {
            if choosingDate { choosingDate = false }
            else { onClose() }
        }
        .onKeyPress(.upArrow) { navigate(-1) }
        .onKeyPress(.downArrow) { navigate(1) }
        .alert(pendingDeletion.count == 1 ? "Delete this item from history?" : "Delete \(pendingDeletion.count) items from history?",
               isPresented: $confirmingDeletion) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                let ids = pendingDeletion
                Task { await model.delete(ids) }
            }
        } message: {
            Text("This cannot be undone. Original files are kept.")
        }
        .alert("Management", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("OK") { model.error = nil }
        } message: { Text(model.error ?? "") }
    }

    private func navigate(_ offset: Int) -> KeyPress.Result {
        guard !choosingDate else { return .ignored }
        model.move(offset)
        return .handled
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 10) {
                PasketWindowIcon.symbol("rectangle.3.group")
                Text("Management").font(.system(size: 16, weight: .medium))
            }
            .padding(.leading, 18)
            .frame(width: sidebarWidth, alignment: .leading)
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search history", text: $model.query)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .focused($searching)
                .accessibilityIdentifier("managementSearch")
            if !model.query.isEmpty || model.filter != .all || model.source != nil || model.period != .all {
                Button("Reset") {
                    model.query = ""
                    model.filter = .all
                    model.source = nil
                    model.period = .all
                }
                .buttonStyle(PasketButtonStyle())
                .help("Clear search and filters")
            }
            PasketPicker(title: "Copy date", selection: $model.period, isPresented: $choosingDate,
                         options: HistoryManagement.Period.allCases) { $0.rawValue }
                .accessibilityIdentifier("managementPeriod")
            Divider().frame(height: 18)
            if !store.isLoading && !store.isStorageBlocked {
                selectionControl
            }
            Button(action: exportSelection) {
                Label("Export…", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(PasketButtonStyle(isProminent: canAct))
            .disabled(!canAct)
            .accessibilityIdentifier("exportHistorySelection")
            Button(role: .destructive) {
                pendingDeletion = model.checked
                confirmingDeletion = true
            } label: {
                Label("Delete…", systemImage: "trash")
            }
            .buttonStyle(PasketButtonStyle())
            .disabled(!canAct)
            .accessibilityIdentifier("deleteHistorySelection")
            PasketCloseButton(title: "Close management", help: "Close Management (Esc)", action: onClose)
                .keyboardShortcut("w", modifiers: .command)
                .accessibilityIdentifier("closeManagement")
        }
        .padding(.trailing, 14)
        .padding(.vertical, 12)
        .overlay(alignment: .leading) {
            PasketWindowDragRegion()
                .frame(width: sidebarWidth)
                .help("Drag the header to move Management")
                .accessibilityIdentifier("managementWindowDragArea")
        }
    }

    private var selectionControl: some View {
        let total = model.references.count
        let selected = model.checked.count
        let totalText = total.formatted()
        let selectedText = selected.formatted()
        let summary = "\(selectedText) of \(totalText) selected"
        return Toggle(isOn: Binding(get: { total > 0 && selected == total }, set: { _ in model.toggleAll() })) {
            HStack(spacing: 6) {
                Text("Select All")
                ZStack(alignment: .leading) {
                    // Keep the checkbox under the pointer when selecting every match.
                    Text("\(totalText)/\(totalText)").hidden()
                    if model.loading || model.busy {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("\(selectedText)/\(totalText)")
                    }
                }
                .monospacedDigit()
                .foregroundStyle(.secondary)
            }
        }
        .toggleStyle(.checkbox)
        .controlSize(.small)
        .font(.system(size: 12))
        .fixedSize()
        .disabled(total == 0 || model.loading)
        .help("\(summary). Select or deselect all matching items.")
        .accessibilityLabel("Select All")
        .accessibilityValue(summary)
        .accessibilityIdentifier("managementSelectAll")
    }

    private func exportSelection() {
        guard canAct, let window = NSApp.keyWindow else { return }
        let ids = model.references.map(\.id).filter { model.checked.contains($0) }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Export"
        panel.message = "Create a folder with history.json and copied images. File entries include paths only."
        panel.beginSheetModal(for: window) { result in
            guard result == .OK, let directory = panel.url else { return }
            Task { @MainActor in
                if let folder = await model.export(ids, to: directory) {
                    NSWorkspace.shared.activateFileViewerSelecting([folder])
                }
            }
        }
    }

    @ViewBuilder
    private var history: some View {
        if store.isLoading {
            ProgressView("Loading history…").frame(maxWidth: .infinity)
        } else if store.isStorageBlocked {
            ContentUnavailableView("History unavailable", systemImage: "exclamationmark.triangle",
                                   description: Text(store.storageError ?? "Retry from Clipboard History."))
        } else {
            historyResults
                // Route arrow keys to the list. The current item already draws its focus outline.
                .focusable(!model.references.isEmpty)
                .focusEffectDisabled()
        }
    }

    private var historyResults: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let request = model.request(at: context.date)
            VStack(spacing: 0) {
                if model.references.isEmpty {
                    ContentUnavailableView(model.loading ? "Loading history…" : "No matching items", systemImage: "clock")
                } else {
                    ClipboardHistoryViewport(layout: model.layout, selectedID: model.focus, revision: model.revision,
                                             load: model.load, isSearchingHistory: !model.query.isEmpty,
                                             footer: { EmptyView() }) { entry in
                        switch entry.id {
                        case .day(let date): TimelineDateHeading(date: date, now: context.date)
                        case .batch(let time, let ids):
                            HistoryBatchHeader(time: time, ids: ids, isMarked: model.checked.isSuperset(of: ids)) {
                                model.toggleGroup(ids)
                            }
                        case .item(let id):
                            cell(id).modifier(TimelineRail())
                        case .images(let ids):
                            HStack(spacing: 8) {
                                ForEach(ids, id: \.self) { id in cell(id, tile: true) }
                                ForEach(ids.count..<3, id: \.self) { _ in Color.clear }
                            }
                            .modifier(TimelineRail())
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .task(id: request) { await model.reload(request) }
        }
    }

    @ViewBuilder
    private func cell(_ id: UUID, tile: Bool = false) -> some View {
        if let item = model.summaries[id] {
            ManagementRow(model: model, item: item, tile: tile)
        } else {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity)
        }
    }

    private var inspector: some View {
        Group {
            if let id = model.focus {
                ManagementPreview(store: store, id: id)
                    .id(id)
            } else {
                ContentUnavailableView("No Selection", systemImage: "doc.text")
            }
        }
        .frame(minWidth: 280, idealWidth: 340, maxWidth: 420, maxHeight: .infinity)
        .background(Color.primary.opacity(0.018))
    }
}

private struct ManagementRow: View {
    let model: HistoryManagement
    let item: ClipboardItem
    let tile: Bool
    @State private var thumbnail: NSImage?
    @State private var unavailable = false

    var body: some View {
        let title = model.store.captureFilters.displayTitle(for: item)
        let sourceDescription = model.store.syncPreferences.sourceDescription(for: item)
        let checked = model.checked.contains(item.id)
        let focused = model.focus == item.id
        let check = Toggle("Select \(title)", isOn: Binding(get: { checked }, set: { _ in
            let flags = NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags
            model.select(item.id, extend: flags.contains(.shift), toggle: true)
        })).toggleStyle(.checkbox).labelsHidden()
        HStack(spacing: 6) {
            Button {
                let flags = NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags
                model.select(item.id, extend: flags.contains(.shift), toggle: flags.contains(.command))
            } label: {
                HistoryRow(item: item, title: title, sourceDescription: sourceDescription,
                           isSelected: checked || focused, isFocused: focused,
                           isMarked: checked, pasteFeedback: 0, number: nil, thumbnail: thumbnail,
                           isUnavailable: unavailable, tile: tile ? .management : nil, query: model.query)
            }
            .buttonStyle(HistoryRowButtonStyle())
            .accessibilityLabel("\(title), \(sourceDescription)")
            .accessibilityAddTraits(checked ? .isSelected : [])
            if !tile { check }
        }
        .overlay(alignment: .bottomTrailing) {
            if tile {
                check.padding(2)
                    .background(.regularMaterial, in: PasketShape.compact)
                    .padding(8)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
        .task(id: item.copiedAt) {
            guard item.hasImagePreview else { return }
            thumbnail = try? await model.store.managementImage(item, thumbnail: true)
            unavailable = thumbnail == nil
        }
    }
}

private struct ManagementPreview: View {
    let store: ClipboardStore
    let id: UUID
    @State private var item: ClipboardItem?
    @State private var image: NSImage?
    @State private var unavailable = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let item {
                let sourceDescription = store.syncPreferences.sourceDescription(for: item)
                HStack(spacing: 8) {
                    HistorySourceIcon(source: HistorySourceKey(item.source), symbol: "app")
                        .frame(width: 18, height: 18)
                    Text(sourceDescription).font(.system(size: 13, weight: .medium)).lineLimit(1)
                        .help(sourceDescription)
                    Spacer()
                    Text(item.kind.title).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Text(item.copiedAt.formatted(date: .long, time: .standard))
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                Divider()
                if let image {
                    Image(nsImage: image).resizable().scaledToFit()
                    if let info = item.image {
                        Text("\(info.width) × \(info.height)").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                } else if !item.hasImagePreview {
                    ScrollView {
                        ClipboardTextPreview(text: item.content, mask: store.captureFilters.maskPasswords ? item.passwordMask : nil)
                    }
                }
            }
            if unavailable {
                Text("Preview unavailable").foregroundStyle(.secondary)
            } else if item == nil || (item?.hasImagePreview == true && image == nil) {
                ProgressView().controlSize(.small)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(18)
        .task(id: store.historyCountsRevision) {
            let current = try? await store.managementItem(id)
            guard !Task.isCancelled else { return }
            item = current
            unavailable = current == nil
            if let current, current.hasImagePreview {
                let preview = try? await store.managementImage(current, thumbnail: false)
                guard !Task.isCancelled else { return }
                image = preview
                unavailable = image == nil
            }
        }
    }
}
