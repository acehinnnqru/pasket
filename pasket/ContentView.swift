import AppKit
import Carbon.HIToolbox
import SwiftUI

struct ContentView: View {
    @Bindable var store: ClipboardStore
    @Bindable var shortcuts: GlobalShortcutManager
    @Bindable var pasteController: ClipboardPasteController
    var onDismiss: () -> Void
    var onPreviewOpened: () -> Void = {}
    var onPasteCopiedItem: (UInt32?) -> Void
    var onOpenSettings: () -> Void
    var onOpenManagement: () -> Void = {}
    var onPin: () -> Void = {}
    var onSaveImage: (ClipboardImage) -> Void = { _ in }
    var imageSavePreferences: ClipboardImageSavePreferences?
    var onStartPasteQueue: ([ClipboardItem], UInt32?) -> Void = { _, _ in }
    var onPasteNext: (UInt32?) -> Void = { _ in }
    var onRelaunch: () -> Void = {}
    let appearance: AppearancePreferences
    var historyWindows: HistoryWindows?
    // A new root can supply different commands even when the same history is visible.
    private let commandVersion = UUID()
    @State private var isCompactTimeline = false
    @State private var timelinePreview = TimelinePreview()
    @State private var hoverDetail: ClipboardItem?

    private struct PreviewIdentity: Hashable {
        let id: UUID
        let copiedAt: Date
        let presentation: UUID
    }

    private func identity(of item: ClipboardItem) -> PreviewIdentity {
        PreviewIdentity(id: item.id, copiedAt: item.copiedAt, presentation: store.presentationID)
    }

    private struct PreviewTextSelection {
        let preview: PreviewIdentity
        let text: String
    }

    private struct VisualSession {
        let target: PreviewIdentity
        var selection: HistoryVisualSelection?
        var pending: [HistoryVisualCommand] = []
    }

    private var selectionIdentity: PreviewIdentity? {
        store.selectedItem.map(identity)
    }

    private var previewSummary: ClipboardItem? {
        guard store.isPresented, keyboardMode != .visual else { return nil }
        guard !isDialogPresented,
              let id = timelinePreview.displayedID(focus: store.selectedID, pinned: appearance.keepTimelinePreviewOpen)
        else { return nil }
        return store.filteredItems.first(where: { $0.id == id })
    }

    private var previewIdentity: PreviewIdentity? {
        previewSummary.map(identity)
    }

    private var hoverSummary: ClipboardItem? {
        guard let item = previewSummary, item.id != store.selectedID, !item.hasImagePreview else { return nil }
        return item
    }

    private enum HistoryMenu { case filter, options, more }
    private static let searchTrailingInset: CGFloat = 14

    @FocusState private var searchFocused: Bool
    @State private var editingPresentation: UUID?
    @State private var wasEditingSearch = false
    @State private var visual: VisualSession?
    @State private var rowWindow = HistoryRowWindow()
    @State private var previewTextSelection: PreviewTextSelection?
    @State private var presentedMenu: HistoryMenu?
    @State private var filterControlFrame: CGRect = .zero
    @State private var moreControlFrame: CGRect = .zero
    @State private var isConfirmingClear = false
    @State private var showsSearchProgress = false
    @State private var pendingDeletion: Set<UUID> = []
    @State private var isConfirmingDeletion = false
    @State private var pasteFeedback = 0
    @State private var isOptionHeld = false
    @State private var pasteControlFrame: CGRect = .zero
    @State private var textSeparator: ClipboardTextSeparator = .newline
    @State private var mergeLayout: ClipboardImageMergeLayout?
    @State private var mergeStyle = ClipboardImageMergeStyle()
    @State private var reversePasteOrder = true
    @AppStorage("hasShownReversePasteOrderHint") private var hasShownReversePasteOrderHint = false
    @State private var isShowingQueueSetup = false
    @State private var isShowingShare = false
    @State private var pendingQueueItems: [ClipboardItem] = []
    @State private var pendingQueuePresentationID: UUID?
    @State private var startsQueueAfterSetup = false

    private var isMenuPresented: Bool { presentedMenu != nil }
    private var activeVisual: VisualSession? {
        guard let visual, shortcuts.vimModeEnabled, store.isPresented,
              visual.target == selectionIdentity, store.canSelectText else { return nil }
        return visual
    }
    private var keyboardMode: HistoryKeyboardMode {
        if activeVisual != nil { return .visual }
        return HistoryKeyboardMode(enabled: shortcuts.vimModeEnabled, presentation: store.presentationID,
                                   editing: editingPresentation)
    }
    private var isNormalMode: Bool { keyboardMode == .normal }
    private var canNavigate: Bool { searchFocused || (isNormalMode && selectedPreviewText == nil) }
    private var keymap: HistoryKeymap {
        shortcuts.activeHistoryKeymap(queueActive: store.pasteQueue.isActive)
    }
    private var pagingCommands: [HistoryCommand] {
        guard isNormalMode, !isMenuPresented, !isDialogPresented, selectedPreviewText == nil else { return [] }
        return [HistoryCommand.halfPageDown, .halfPageUp].filter { keymap.hint($0) != nil }
    }
    private var showsRowNumbers: Bool {
        isNormalMode && !isMenuPresented && !isDialogPresented && selectedPreviewText == nil
            && !store.isSearching && !store.isLoading
    }
    private var selectedPreviewText: String? {
        guard !searchFocused, !isMenuPresented, !isDialogPresented,
              let previewTextSelection, previewTextSelection.preview == previewIdentity,
              store.previewID == previewTextSelection.preview.id,
              !store.missingPreviews.contains(previewTextSelection.preview.id) else { return nil }
        return previewTextSelection.text
    }

    private var orderedSelectedItems: [ClipboardItem] {
        reversePasteOrder ? Array(store.selectedItems.reversed()) : store.selectedItems
    }
    private var isDialogPresented: Bool {
        isConfirmingClear || isConfirmingDeletion || isShowingQueueSetup || isShowingShare || store.systemAccess.request != nil
    }

    private var canClearHistory: Bool {
        !store.isDebugMode && store.totalCount > 0 && !store.isLoading && !store.isStorageBlocked
            && !store.isDeletingUnavailableFiles
    }

    private var selectedImageToSave: ClipboardImage? {
        guard store.selectedIDs.count == 1, let item = store.selectedItem else { return nil }
        return store.imageToSave(for: item)
    }

    var body: some View {
        #if PASKET_BENCHMARK
        let _ = RenderProbe.active?.panelBodies += 1
        #endif
        historySurface
            .overlay(alignment: .bottomTrailing) { pasteMenuOverlay }
            .environment(\.historyNormalMode, isNormalMode)
            .environment(\.historyKeymap, keymap)
            .sheet(isPresented: $isShowingShare, onDismiss: restoreSearchFocus) {
                ClipboardShareView(store: store, reverse: reversePasteOrder,
                                   directory: imageSavePreferences?.directoryURL,
                                   onClose: { isShowingShare = false })
                    .presentationBackground(.clear)
            }
            .sheet(isPresented: $isShowingQueueSetup, onDismiss: finishQueueSetup) {
                ShortcutRecordingView(shortcuts: shortcuts,
                                      onSave: { startsQueueAfterSetup = true; isShowingQueueSetup = false },
                                      onCancel: { isShowingQueueSetup = false },
                                      onSkip: {
                                          shortcuts.cancelRecording()
                                          startsQueueAfterSetup = true
                                          isShowingQueueSetup = false
                                      },
                                      isPasteQueueSetup: true)
                    .presentationBackground(.clear)
            }
            .alert("Delete \(pendingDeletion.count) Selected Items?", isPresented: $isConfirmingDeletion) {
                Button("Cancel", role: .cancel) { pendingDeletion = [] }
                Button("Delete \(pendingDeletion.count) Items", role: .destructive) {
                    store.deleteItems(pendingDeletion)
                    pendingDeletion = []
                }
            } message: {
                Text("These history entries and their saved image copies will be deleted. This cannot be undone. Your original files and current clipboard will be kept.")
            }
    }

    @ViewBuilder
    private var pasteMenuOverlay: some View {
        if presentedMenu == .options {
            let actions = ClipboardItemActions(canPin: store.canPinSelection, pinShortcut: shortcuts.pinShortcut,
                                               canShare: store.canShareSelection, shareShortcut: shortcuts.shareShortcut)
            GeometryReader { geometry in
                ZStack(alignment: .bottomTrailing) {
                    Color.clear.contentShape(Rectangle()).onTapGesture(perform: dismissMenus)
                        .accessibilityHidden(true)
                    Group {
                        if store.selectedIDs.count == 1 {
                            ClipboardMoreActionsMenu(itemActions: actions,
                                                     takesFocus: !isOptionHeld, canSaveImage: selectedImageToSave != nil,
                                                     onSelect: performAction, onDismiss: dismissMenus)
                        } else {
                            ClipboardPasteActionsMenu(canCombine: store.canCombineSelection,
                                                      canPaste: store.canCopySelection && !store.isSearching && !store.pasteQueue.isPasting,
                                                      itemActions: actions,
                                                      imageCount: store.canMergeSelection ? store.selectedIDs.count : 0,
                                                      showsNumberShortcuts: isOptionHeld,
                                                      separator: $textSeparator, mergeLayout: $mergeLayout,
                                                      mergeStyle: $mergeStyle,
                                                      reversed: $reversePasteOrder,
                                                      onPaste: { dismissMenus(); pasteCombinedSelection() },
                                                      onQueue: { dismissMenus(); startPasteQueue() },
                                                      onItemAction: performAction,
                                                      onMerge: mergeSelectedImages,
                                                      onDismiss: dismissMenus)
                        }
                    }
                    .padding(.bottom, geometry.size.height - pasteControlFrame.minY + 4)
                    .padding(.trailing, geometry.size.width - pasteControlFrame.maxX)
                }
            }
        }
    }

    private var notices: some View {
        PasketToastOverlay(center: store.toasts, showsShortcuts: isNormalMode && !isMenuPresented,
                           onAction: handleToastAction)
    }

    private var historyLayout: some View {
        VStack(spacing: 0) {
            if let session = activeVisual {
                if let selection = session.selection {
                    visualContent(selection)
                } else {
                    ProgressView("Loading text…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .task {
                            if store.selectableTextItem == nil { await store.loadSelection() }
                            if !Task.isCancelled { loadVisualText() }
                        }
                }
            } else {
                searchBar
                if store.pasteQueue.isActive {
                    queueStatus
                    Divider().opacity(0.5)
                }
                contentArea
                if shortcuts.vimModeEnabled { notices.fixedSize(horizontal: false, vertical: true) }
                footer
            }
        }
        .buttonStyle(PasketButtonStyle())
        .background {
            WindowKeyStateObserver { isKey in
                if !isKey, isOptionHeld {
                    isOptionHeld = false
                    dismissMenus()
                }
                if isKey { restoreSearchFocus() } else { searchFocused = false }
            }
        }
        .background {
            ShortcutEventMonitor(onFlagsChanged: { event in
                guard keyboardMode != .visual else { return }
                let held = event.modifierFlags.contains(.option)
                guard held != isOptionHeld else { return }
                isOptionHeld = held
                if !held {
                    if presentedMenu == .options { dismissMenus() }
                } else if !store.selectedIDs.isEmpty, !isDialogPresented, !shortcuts.isRecording,
                          !isMenuPresented, canNavigate || store.selectedIDs.count > 1,
                          event.modifierFlags.intersection([.command, .control, .shift]).isEmpty {
                    presentedMenu = .options
                    if store.selectedIDs.count > 1 { searchFocused = false }
                }
            }) { event in
                guard !isDialogPresented, !shortcuts.isRecording else { return false }
                if keyboardMode == .visual { return handleVisualKey(event) }
                if let text = selectedPreviewText {
                    let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
                    if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "c" {
                        if !event.isARepeat { _ = store.copyImagePreviewText(text) }
                        return true
                    }
                    if modifiers.isEmpty, event.keyCode == UInt16(kVK_Escape) {
                        previewTextSelection = nil
                        restoreSearchFocus()
                        return true
                    }
                    if modifiers.isEmpty, [UInt16(kVK_Return), UInt16(kVK_ANSI_KeypadEnter)].contains(event.keyCode) {
                        if !event.isARepeat { copySelection() }
                        return true
                    }
                }
                if !isMenuPresented, canNavigate,
                   event.modifierFlags.intersection([.command, .control, .option, .shift]) == .shift,
                   event.keyCode == UInt16(kVK_Tab), store.canSelectRecentCopies() {
                    if !event.isARepeat { selectRecentCopies() }
                    return true
                }
                if !isMenuPresented, canNavigate,
                   event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
                   event.keyCode == UInt16(kVK_Tab), store.selectedID != nil {
                    if !event.isARepeat {
                        store.toggleSelectionMark()
                    }
                    return true
                }
                if !isMenuPresented, canNavigate,
                   event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
                   [UInt16(kVK_DownArrow), UInt16(kVK_UpArrow)].contains(event.keyCode) {
                    navigate(by: event.keyCode == UInt16(kVK_DownArrow) ? 1 : -1,
                             extending: event.modifierFlags.contains(.shift))
                    return true
                }
                if shortcuts.settingsShortcut?.matches(event) == true {
                    if !event.isARepeat {
                        dismissMenus()
                        searchFocused = false
                        onOpenSettings()
                    }
                    return true
                }
                if presentedMenu != .filter, !store.selectedIDs.isEmpty {
                    if shortcuts.pinShortcut?.matches(event) == true {
                        if !event.isARepeat, store.canPinSelection { performAction(.pin) }
                        return true
                    }
                    if shortcuts.shareShortcut?.matches(event) == true {
                        if !event.isARepeat { performAction(.share) }
                        return true
                    }
                }
                // Preview item actions without taking word navigation or typing away from search.
                if isOptionHeld, presentedMenu == .options, store.selectedIDs.count == 1, searchFocused {
                    presentedMenu = nil
                }
                guard !isMenuPresented else { return false }
                if shortcuts.deletionShortcut?.matches(event) == true {
                    if !event.isARepeat, !store.isLoading, !store.isStorageBlocked {
                        requestDeletion(store.selectedIDs)
                    }
                    return true
                }
                return selectedPreviewText == nil && handleHistoryKey(event)
            }
        }
        .modifier(PasketSurface())
        .frame(minWidth: TimelineFrames.minimumWidth, minHeight: 480)
        .onGeometryChange(for: Bool.self) { $0.size.width < 760 } action: { isCompactTimeline = $0 }
        .background { floatingPreview }
        .modifier(HistoryResizeEdges(windows: historyWindows))
        .coordinateSpace(name: "clipboardPanel")
        .overlay(alignment: .bottom) {
            if !shortcuts.vimModeEnabled {
                notices.padding(.bottom, 56)
            }
        }
        .overlay(alignment: .topTrailing) {
            if presentedMenu == .filter {
                ZStack(alignment: .topTrailing) {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture(perform: dismissMenus)
                        .accessibilityHidden(true)
                    HistoryFilters(store: store, filter: $store.filter, source: $store.sourceFilter,
                                   menu: .init(controlHeight: filterControlFrame.height, onDismiss: dismissMenus))
                        .modifier(ClipboardMenuSurface(opensUpward: false))
                        .padding(.top, filterControlFrame.maxY + PasketPickerLayout.triggerGap)
                        .padding(.trailing, Self.searchTrailingInset - PasketShape.menuInset)
                }
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if presentedMenu == .more {
                GeometryReader { geometry in
                    ZStack(alignment: .bottomTrailing) {
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture(perform: dismissMenus)
                            .accessibilityHidden(true)
                        ClipboardMoreActionsMenu(canSaveImage: selectedImageToSave != nil,
                                                 canClearHistory: canClearHistory, onSelect: performAction,
                                                 onDismiss: dismissMenus)
                        .padding(.bottom, geometry.size.height - moreControlFrame.minY + 4)
                        .padding(.trailing, geometry.size.width - moreControlFrame.maxX)
                    }
                }
            }
        }
    }

    private func restoreSearchFocus() {
        searchFocused = (keyboardMode == .standard || keyboardMode == .insert) && !isDialogPresented && !isMenuPresented
    }

    private func beginVisual() {
        guard store.canSelectText, let target = selectionIdentity else { return }
        timelinePreview.cancelAutomatic()
        previewTextSelection = nil
        let selection = store.selectableTextItem.map { HistoryVisualSelection(text: $0.content) }
        visual = VisualSession(target: target, selection: selection)
    }

    private func loadVisualText() {
        guard let session = activeVisual, session.selection == nil else { return }
        guard let item = store.selectableTextItem else { visual = nil; return }
        let selection = HistoryVisualSelection(text: item.content)
        visual = VisualSession(target: session.target, selection: selection)
        for command in session.pending { applyVisualCommand(command) }
    }

    private func copyVisualSelection() {
        guard let selection = activeVisual?.selection, store.copyTextSelection(selection.selectedText) else { return }
        visual = nil
        rowWindow.reset()
    }

    private func handleVisualKey(_ event: NSEvent) -> Bool {
        guard let command = HistoryVisualCommand(event: event, using: keymap) else {
            // Keep Return, row numbers and other history commands out of text selection.
            return event.modifierFlags.intersection([.command, .option, .control]).isEmpty
        }
        if event.isARepeat, [.cancel, .copy, .swapEnds].contains(command) { return true }
        applyVisualCommand(command)
        return true
    }

    private func applyVisualCommand(_ command: HistoryVisualCommand) {
        if command == .cancel { visual = nil }
        else if let selection = activeVisual?.selection {
            if command == .copy { copyVisualSelection() }
            else { selection.apply(command) }
        } else {
            // Rapid navigation can reach Visual before the focused item's detail read completes.
            visual?.pending.append(command)
        }
    }

    private func beginSearch() {
        timelinePreview.cancelAutomatic()
        previewTextSelection = nil
        editingPresentation = store.presentationID
        restoreSearchFocus()
    }

    private func endSearch() {
        searchFocused = false
        editingPresentation = nil
    }

    private func navigate(by distance: Int, extending: Bool = false) {
        defer { previewFocus() }
        if shortcuts.vimModeEnabled {
            let rows = rowWindow.rows(in: store.historyReferences)
            // After scrolling away from the preview, resume on the displayed rows.
            if !rows.contains(where: { $0.id == store.selectedID }),
               let target = distance > 0 ? rows.first : rows.last {
                store.moveSelection(to: target.id, extending: extending)
                return
            }
        }
        store.moveSelection(by: distance, extending: extending)
    }

    private func handleHistoryKey(_ event: NSEvent) -> Bool {
        let mode = keyboardMode
        guard mode != .standard else { return false }
        if showsRowNumbers,
           let id = mode.rowTarget(for: event, visibleIDs: rowWindow.rows(in: store.historyReferences).map(\.id), using: keymap) {
            guard !event.isARepeat else { return true }
            if store.failedHistoryIDs.contains(id) {
                retryHistoryRow(id)
            } else {
                store.selectedID = id
                previewFocus()
            }
            return true
        }
        guard let command = mode.command(for: event, using: keymap) else {
            // An unbound letter or digit should do nothing, including avoiding AppKit's alert sound.
            return mode == .normal && event.modifierFlags.intersection([.control, .command, .option]).isEmpty
                && event.charactersIgnoringModifiers?.rangeOfCharacter(from: .alphanumerics) != nil
        }
        guard !event.isARepeat || command.repeats else { return true }
        switch command {
        case .insert: beginSearch()
        case .down, .up: navigate(by: command == .down ? 1 : -1)
        case .halfPageDown, .halfPageUp:
            guard pagingCommands.contains(command) else { return false }
            if !store.isSearching, !store.isLoading,
               let id = rowWindow.page(down: command == .halfPageDown, selection: store.selectedID,
                                       in: store.historyReferences), id != store.selectedID {
                store.moveSelection(to: id)
                previewFocus()
            }
        case .escape:
            if mode == .insert {
                // Let the input method cancel its composition before leaving Insert mode.
                if (event.window?.firstResponder as? NSTextInputClient)?.hasMarkedText() == true { return false }
                endSearch()
            } else { onDismiss() }
        case .paste: copySelection()
        case .filter: toggleMenu(.filter)
        case .resetFilter: resetFilter()
        case .more: toggleMenu(.more)
        case .options:
            if !store.selectedIDs.isEmpty { toggleMenu(.options) }
        case .delete:
            if !store.isSearching, store.selectedItem != nil { requestDeletion(store.selectedIDs) }
        case .collection: toggleCollection()
        case .broaderMatches:
            if store.canLoadBroaderMatches, !store.isLoadingBroaderMatches, !store.isSearching {
                Task { await store.loadBroaderMatches() }
            }
        case .visual: beginVisual()
        case .inspect: togglePreview()
        case .pasteNext:
            if store.pasteQueue.isActive, !store.pasteQueue.isPasting, !store.isCopying {
                onPasteNext(UInt32(event.keyCode))
            }
        case .cancelQueue:
            if store.pasteQueue.isActive { store.pasteQueue.cancel() }
        case .dismissNotice:
            if let id = store.toasts.current?.id { store.toasts.dismiss(id: id) }
        case .noticeAction:
            if let action = store.toasts.current?.action { handleToastAction(action) }
        case .numbers, .pin, .saveImage, .deleteUnavailable, .clearHistory, .settings, .background, .roundedCorners, .back:
            return false // Handled by numbered rows or the focused menu.
        }
        // Lay out text and install the field editor or menu monitor before the next keystroke.
        if command == .insert || command == .visual || isMenuPresented {
            event.window?.contentView?.layoutSubtreeIfNeeded()
        }
        return true
    }

    private var allowsAutomaticPreview: Bool {
        store.isPresented && keyboardMode != .visual && !appearance.keepTimelinePreviewOpen
            && !isMenuPresented && !isDialogPresented
    }

    private var loadingResults: Bool { store.isLoading || store.isSearching }
    private var canPreviewAutomatically: Bool { allowsAutomaticPreview && !loadingResults }

    private func previewFocus() {
        guard canPreviewAutomatically, let id = store.selectedID else { return }
        timelinePreview.move(to: .focus(id))
    }

    private func togglePreview() {
        guard appearance.keepTimelinePreviewOpen || store.selectedID != nil else { return }
        timelinePreview.cancelAutomatic()
        appearance.keepTimelinePreviewOpen.toggle()
        previewTextSelection = nil
        restoreSearchFocus()
    }

    @ViewBuilder
    private var floatingPreview: some View {
        if let historyWindows {
            TimelinePreviewHost(windows: historyWindows, detail: previewSummary.map { item in
                itemPreview(for: item)
                    .id(item.id)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .modifier(PasketSurface())
                    .modifier(PasketAppearance(preferences: appearance))
                    .modifier(PasketAccentColor(preferences: historyWindows.accentColor))
                    .modifier(HistoryResizeEdges(windows: historyWindows, preview: true))
                    .onHover { timelinePreview.hoverPreview($0) }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("timelinePreview")
            })
        }
    }

    private var historyContent: some View {
        historyLayout
        .modifier(TimelinePreviewDelay(preview: timelinePreview, enabled: canPreviewAutomatically,
                                       historyWindows: historyWindows))
        .task(id: previewIdentity) { await store.loadPreview(for: previewSummary) }
        // The same visible item can switch between focus and hover without changing its ID.
        .task(id: hoverSummary.map(identity)) {
            hoverDetail = nil
            guard let item = hoverSummary else { return }
            let detail = await store.loadHoverDetail(for: item)
            if !Task.isCancelled { hoverDetail = detail }
        }
        .task(id: selectionIdentity) { if store.isPresented { await store.loadSelection() } }
        .onChange(of: keyboardMode) {
            if keyboardMode != .visual { visual = nil }
        }
        .onChange(of: allowsAutomaticPreview) {
            if !allowsAutomaticPreview { timelinePreview.cancelAutomatic() }
        }
        .onChange(of: loadingResults) {
            if loadingResults { timelinePreview.cancelAutomatic() }
            else if allowsAutomaticPreview { timelinePreview.resultsLoaded(focus: store.selectedID) }
        }
        .task(id: store.isSearching) {
            showsSearchProgress = false
            guard store.isSearching else { return }
            do {
                try await Task.sleep(for: .milliseconds(200))
                try Task.checkCancellation()
                showsSearchProgress = true
            } catch {}
        }
        .onChange(of: store.presentationID) {
            rowWindow.reset()
            previewTextSelection = nil
            isOptionHeld = false
            presentedMenu = nil
            reversePasteOrder = true
            textSeparator = .newline
            mergeLayout = nil
            mergeStyle = ClipboardImageMergeStyle()
            isConfirmingDeletion = false
            isShowingShare = false
            pendingDeletion = []
            if isShowingQueueSetup {
                startsQueueAfterSetup = false
                pendingQueueItems = []
                pendingQueuePresentationID = nil
                if shortcuts.isConfiguringPasteQueue { shortcuts.cancelRecording() }
                isShowingQueueSetup = false
            }
        }
        .onChange(of: store.selectedID) { timelinePreview.focusChanged(to: store.selectedID) }
        .onChange(of: previewIdentity) { previewTextSelection = nil }
        .onChange(of: searchFocused) { _, focused in
            if focused { previewTextSelection = nil }
        }
    }

    private var historySurface: some View {
        historyContent
        .onChange(of: store.selectedIDs) {
            mergeLayout = nil
            mergeStyle = ClipboardImageMergeStyle()
            if presentedMenu == .options { dismissMenus() }
            if store.selectedIDs.count > 1, reversePasteOrder, !hasShownReversePasteOrderHint,
               !store.isDebugMode, store.toasts.current == nil {
                store.toasts.show("Selected items paste from bottom to top. Change this in the paste options menu.",
                                  source: .pasteOrderHint, title: "Reverse Order Is On by Default", style: .information)
                hasShownReversePasteOrderHint = true
            }
        }
        .onChange(of: store.query) {
            timelinePreview.cancelAutomatic()
            if store.jumpTarget == nil && store.restoredSearchOffset == nil { rowWindow.reset() }
            // Persisted results reconcile once, when their new order is published.
            if store.isDebugMode { store.reconcileSelection() }
        }
        .onChange(of: store.timelineJumpID) {
            if let id = store.timelineJumpID, store.selectedID == id { previewFocus() }
        }
        .onChange(of: store.filter) {
            timelinePreview.cancelAutomatic()
            rowWindow.reset()
            store.reconcileSelection()
        }
        .onChange(of: store.sourceFilter) {
            timelinePreview.cancelAutomatic()
            rowWindow.reset()
            store.reconcileSelection()
        }
        // Start after presentation resets to the query and filters have cancelled the old dwell.
        .onChange(of: store.presentationID, initial: true) {
            if allowsAutomaticPreview {
                timelinePreview.beginPresentation(focus: store.selectedID, loading: loadingResults)
            } else {
                timelinePreview.cancelAutomatic()
            }
        }
        .onChange(of: isConfirmingClear) {
            if !isConfirmingClear { restoreSearchFocus() }
        }
        .onChange(of: isConfirmingDeletion) {
            if !isConfirmingDeletion { restoreSearchFocus() }
        }
        .onChange(of: store.systemAccess.request?.id) {
            if store.systemAccess.request != nil { dismissMenus() }
            restoreSearchFocus()
        }
        .onExitCommand {
            if isMenuPresented { dismissMenus() }
            else if keyboardMode == .visual { visual = nil }
            else if keyboardMode == .insert { endSearch() }
            else { onDismiss() }
        }
        .alert("Clear Clipboard History?", isPresented: $isConfirmingClear) {
            Button("Cancel", role: .cancel) {}
            Button("Clear History", role: .destructive) { store.clearHistory() }
        } message: {
            Text("Delete all \(store.totalCount.formatted()) saved items and their image copies? This cannot be undone. Your original files and current system clipboard will be kept.")
        }
        .alert(store.systemAccess.request?.title ?? "System Access", isPresented: Binding(
            get: { store.systemAccess.request != nil },
            set: { if !$0 { store.systemAccess.dismiss() } }
        ), presenting: store.systemAccess.request) { request in
            Button("Cancel", role: .cancel) { store.systemAccess.dismiss() }
            Button("Open System Settings…") { openSystemSettings(for: request.permission) }
            if request.permission == .accessibility {
                Button("Quit & Reopen Pasket") {
                    store.systemAccess.dismiss()
                    onRelaunch()
                }
            }
        } message: { request in
            Text(request.message)
        }
    }

    @ViewBuilder
    private func commandHint(_ command: HistoryCommand) -> some View {
        if isNormalMode, let label = keymap.hint(command) {
            ShortcutKeycap(key: label)
                .foregroundStyle(.secondary)
                .fixedSize()
                .accessibilityHidden(true)
        }
    }

    private func iconLabel(_ command: HistoryCommand, @ViewBuilder icon: () -> some View) -> some View {
        HStack(spacing: 6) {
            icon().pasketButtonIcon()
            commandHint(command)
        }
    }

    @ViewBuilder
    private var searchInput: some View {
        if isNormalMode {
            Button(action: beginSearch) {
                HStack(spacing: 8) {
                    commandHint(.insert)
                    Text(store.query.isEmpty ? "Search…" : store.query)
                        .font(.system(size: 16))
                        .foregroundStyle(store.query.isEmpty ? Color.secondary : .primary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusable(false)
            .accessibilityIdentifier("clipboardSearch")
            .accessibilityLabel("Search your clipboard")
            .accessibilityValue(store.query)
            .accessibilityHint(keymap.hint(.insert).map { "Press \($0) to edit the search" } ?? "Edit the search")
        } else {
            TextField("Search your clipboard…", text: $store.query)
                .textFieldStyle(.plain)
                .accessibilityIdentifier("clipboardSearch")
                .font(.system(size: 16))
                .focused($searchFocused)
                .onSubmit(copySelection)
                .onKeyPress(.downArrow) {
                    navigate(by: 1)
                    return .handled
                }
                .onKeyPress(.upArrow) {
                    navigate(by: -1)
                    return .handled
                }
            if keyboardMode == .insert {
                Button(action: endSearch) {
                    HStack(spacing: 6) {
                        ShortcutKeycap(key: keymap[.escape])
                        Text("Normal")
                    }
                }
                .focusable(false)
                .fixedSize()
                .accessibilityLabel("Return to Normal mode")
                .help("Keep this search and return to Normal mode (Esc)")
            }
        }
    }

    private var navigationHelp: String {
        let commands = [HistoryCommand.down, .up] + pagingCommands
        var hints = commands.compactMap { command in
            keymap.hint(command).map { "\(command.title) with \($0)" }
        }
        hints.append(isMenuPresented ? "Escape goes back" : "Tab toggles selection")
        return hints.joined(separator: ". ")
    }

    @ViewBuilder
    private func visualContent(_ selection: HistoryVisualSelection) -> some View {
        HStack(spacing: 8) {
            Text("Select text").font(.system(size: 16, weight: .medium))
            Text(store.selectedItem?.source.name ?? "").lineLimit(1).foregroundStyle(.secondary)
            Spacer()
            HStack(spacing: 4) {
                ForEach(["h", "j", "k", "l"], id: \.self) { ShortcutKeycap(key: $0) }
                Text("Extend").padding(.leading, 4)
            }
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Extend the selection with H, J, K, L or the arrow keys")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        Divider().opacity(0.5)
        HistoryVisualTextView(selection: selection)
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        notices.fixedSize(horizontal: false, vertical: true)
        Divider().opacity(0.5)
        HStack(spacing: 6) {
            Text("Visual")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .accessibilityLabel("Visual mode")
            Button { selection.apply(.restart) } label: {
                HStack(spacing: 6) { Text("Start here"); ShortcutKeycap(key: "Space") }
            }
            .help("Start a new selection at the underlined character")
            Button { selection.apply(.swapEnds) } label: {
                HStack(spacing: 6) { Text("Switch end"); ShortcutKeycap(key: "o") }
            }
            .help("Move the other end of the selection")
            Spacer()
            Button { visual = nil } label: {
                HStack(spacing: 6) { Text("Cancel"); ShortcutKeycap(key: "esc") }
            }
            Button(action: copyVisualSelection) {
                HStack(spacing: 6) { Text("Copy"); ShortcutKeycap(key: "y") }
            }
            .buttonStyle(PasketButtonStyle(isProminent: true))
            .accessibilityHint("Copy the selection and focus it at the top of history")
            .accessibilityIdentifier("copyHistoryTextSelection")
        }
        .controlSize(.large)
        .lineLimit(1)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            HistorySearchIcon(canReturn: store.canReturnToSearch, showsProgress: showsSearchProgress,
                              onReturn: returnToSearch)
                .font(.system(size: 16, weight: .regular))
            searchInput
            if isNormalMode {
                HStack(spacing: 6) {
                    if keymap.hint(.down) != nil {
                        commandHint(.down)
                        Image(systemName: "arrow.down")
                    }
                    if keymap.hint(.up) != nil {
                        commandHint(.up)
                        Image(systemName: "arrow.up")
                    }
                    if !isCompactTimeline && !pagingCommands.isEmpty {
                        ForEach(pagingCommands, id: \.self) { commandHint($0) }
                        Text("\(HistoryRowWindow.pageStep) rows")
                    }
                    ShortcutKeycap(key: isMenuPresented ? "esc" : "Tab").padding(.leading, 4)
                    Text(isMenuPresented ? "Back" : "Mark")
                }
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(navigationHelp)
            }
            historyControls
        }
        .padding(.leading, 18)
        .padding(.trailing, Self.searchTrailingInset)
        .padding(.vertical, 12)
    }

    private var filterTitle: String {
        var labels: [String] = []
        if store.filter != .all { labels.append(store.filter.title) }
        if let source = store.sourceFilter {
            // A filtered app may have no remaining matches, or may no longer be installed.
            if let name = store.filteredItems.first(where: { HistorySourceKey($0.source) == source })?.source.name {
                labels.append(name)
            } else {
                switch source {
                case .name(let name): labels.append(name)
                case .bundle(let id): labels.append(id)
                }
            }
        }
        return labels.isEmpty ? "Filter" : labels.joined(separator: " · ")
    }

    private var historyControls: some View {
        let filtered = store.filter != .all || store.sourceFilter != nil
        let title = filterTitle
        return HStack(spacing: 4) {
            if isNormalMode, !isMenuPresented, store.canSelectText {
                Button(action: beginVisual) {
                    HStack(spacing: 6) {
                        Text("Select text")
                        commandHint(.visual)
                    }
                }
                .focusable(false)
                .help("Select text in this entry")
                .accessibilityLabel("Select text")
                .accessibilityIdentifier("selectHistoryText")
            }
            if filtered {
                Button(action: resetFilter) {
                    iconLabel(.resetFilter) { Image(systemName: "xmark.circle.fill") }
                        .frame(minHeight: PasketPickerLayout.minimumLabelHeight)
                }
                .focusable(false)
                .accessibilityIdentifier("resetClipboardFilter")
                .accessibilityLabel("Reset filters")
                .help("Reset filters")
            }
            Button { toggleMenu(.filter) } label: {
                PasketPickerLabel(isExpanded: presentedMenu == .filter) {
                    iconLabel(.filter) { Image(systemName: "line.3.horizontal.decrease").accessibilityHidden(true) }
                    if !isNormalMode {
                        Text(title).lineLimit(1).frame(maxWidth: 168)
                    }
                }
            }
            .buttonStyle(PasketButtonStyle(isActive: filtered || presentedMenu == .filter))
            .focusable(false)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("clipboardPanel")) } action: { filterControlFrame = $0 }
            .accessibilityLabel("Filter clipboard history")
            .accessibilityValue(filtered ? title : store.filter.title)
            .accessibilityHint("Show content types and source apps")
            .help(filtered ? title : "Filter by content type and source app")
        }
        .controlSize(isNormalMode ? .large : .regular)
        .fixedSize()
    }

    private var contentArea: some View {
        Group {
            if store.isLoading {
                ProgressView("Loading history…")
            } else if store.filteredItems.isEmpty {
                emptyState
            } else {
                historyList
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var emptyState: some View {
        if store.isDebugMode ? store.displayedItems.isEmpty : store.totalCount == 0 {
            ContentUnavailableView {
                Label {
                    Text("Your basket is empty")
                } icon: {
                    Image(nsImage: PasketMenuIcon.image)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 48, height: 48)
                }
            } description: {
                Text(store.isPaused ? "Resume collection to save new copies." : "Copy text, an image, or a file to get started.")
            }
        } else {
            ContentUnavailableView("No matching items", systemImage: "magnifyingglass",
                description: Text("Try another search or content type."))
        }
    }

    @ViewBuilder
    private var historyList: some View {
        let loaded = store.historySummaries
        let query = store.resultQuery
        let marked = store.markedIDs
        let numbers = pastePositions(for: marked)
        let jump: (UUID) -> Void = jumpToTime
        let jumpID = store.timelineJumpID
        let restoreOffset = store.restoredSearchOffset
        let presentationID = store.presentationID
        let revision = store.historyRevision
        let load: (Range<Int>) async -> Void = { range in
            guard store.presentationID == presentationID, store.historyRevision == revision else { return }
            await store.loadHistory(in: range)
        }
        Group {
            if shortcuts.vimModeEnabled {
                let timeline = store.historyLayout()
                HistoryRowList(items: store.historyReferences, selectedID: store.selectedID, revision: revision,
                               jumpID: jumpID, viewportPosition: store.viewport, restoreOffset: restoreOffset,
                               window: $rowWindow, acceptsScroll: !isMenuPresented && !isDialogPresented
                                   && !store.isSearching && selectedPreviewText == nil,
                               load: load, canExpand: store.canLoadBroaderMatches,
                               expand: { await store.loadBroaderMatches() },
                               footer: { broaderMatchesButton }) { reference, number in
                    HStack(spacing: 8) {
                        if let ids = timeline.batch(containing: reference.id) {
                            HistoryBatchTime(reference: reference, ids: ids, isMarked: marked.isSuperset(of: ids),
                                             jump: query.isEmpty ? nil : jump) {
                                toggleMarks(ids)
                            }
                        }
                        historyCell(id: reference.id, item: loaded[reference.id], number: showsRowNumbers ? keymap.rowKey(number) : nil,
                                    order: numbers[reference.id], query: query)
                    }
                }
            } else {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    HistoryTimeline(layout: store.historyLayout(), now: context.date, focus: store.selectedID,
                                    marks: marked, revision: revision, isSearchingHistory: !query.isEmpty,
                                    load: load, toggle: toggleMarks, jump: jump, jumpID: jumpID,
                                    viewportPosition: store.viewport, restoreOffset: restoreOffset,
                                    canExpand: store.canLoadBroaderMatches,
                                    expanding: store.isLoadingBroaderMatches, expand: { await store.loadBroaderMatches() },
                                    footer: { broaderMatchesButton }) { id, tile in
                        historyCell(id: id, item: loaded[id], number: nil, order: numbers[id], query: query, tile: tile)
                    }
                }
            }
        }
        // Reset scrolling even when reopening keeps the same selected item.
        .id(presentationID)
    }

    private func pastePositions(for marks: Set<UUID>) -> [UUID: Int] {
        guard !marks.isEmpty else { return [:] }
        let ids = store.selectedHistoryIDs
        var result: [UUID: Int] = [:]
        for (index, id) in ids.enumerated() where marks.contains(id) {
            result[id] = reversePasteOrder ? ids.count - index : index + 1
        }
        return result
    }

    private func jumpToTime(_ id: UUID) {
        guard !store.isSearching else { return }
        wasEditingSearch = keyboardMode == .insert
        previewTextSelection = nil
        store.jumpToTime(of: id)
        if wasEditingSearch { endSearch() }
        else { restoreSearchFocus() }
    }

    private func returnToSearch() {
        previewTextSelection = nil
        store.returnToSearch()
        if shortcuts.vimModeEnabled {
            editingPresentation = wasEditingSearch ? store.presentationID : nil
        }
        restoreSearchFocus()
    }

    private func toggleMarks(_ ids: [UUID]) {
        store.toggleMarks(ids)
        restoreSearchFocus()
    }

    private func historyCell(id: UUID, item: ClipboardItem?, number: String?, order: Int?, query: String,
                             tile: Bool = false) -> some View {
        MarkableHistoryCell(order: order, tile: tile, hasMarks: !store.markedIDs.isEmpty,
                            isSearching: store.isSearching, toggle: { toggleMarks([id]) }) {
            historyRow(id: id, item: item, number: number, query: query, tile: tile)
        }
        .onHover { hovering in
            guard canPreviewAutomatically, item != nil else { return }
            if hovering { timelinePreview.move(to: .hover(id)) }
            else { timelinePreview.leave(id) }
        }
        .onChange(of: id) { oldID, _ in timelinePreview.leave(oldID) }
        .onDisappear { timelinePreview.leave(id) }
    }

    private var broaderMatchesButton: some View {
        Button {
            Task { await store.loadBroaderMatches() }
        } label: {
            HStack {
                if store.isLoadingBroaderMatches { ProgressView().controlSize(.small) }
                Text(store.isLoadingBroaderMatches ? "Searching…" : "Find broader matches")
                commandHint(.broaderMatches)
            }
        }
        .buttonStyle(PasketButtonStyle())
        .disabled(store.isLoadingBroaderMatches || store.isSearching)
        .accessibilityIdentifier("loadBroaderMatches")
    }

    @ViewBuilder
    private func historyRow(id: UUID, item: ClipboardItem?, number: String?, query: String, tile: Bool) -> some View {
        if let item {
            let state = store.selection.rowState(for: id)
            let inputs = HistoryButtonInputs(commands: commandVersion, item: item, selection: state,
                                             number: number, tile: tile, feedback: pasteFeedback, query: query)
            HistoryButtonContent(inputs: inputs, store: store) { label in
                historyButton(inputs, label: label)
            }
            .equatable()
        } else if store.failedHistoryIDs.contains(id) {
            HistoryRowRetry(number: number) { retryHistoryRow(id) }
        } else {
            HStack(spacing: 9) {
                ProgressView().controlSize(.small).frame(width: 30, height: 30)
                Text("Loading history…").font(.system(size: 13)).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if let number { ShortcutKeycap(key: number) }
            }
            .padding(.horizontal, 9)
            .accessibilityElement(children: .combine)
        }
    }

    private func retryHistoryRow(_ id: UUID) {
        Task { await store.retryHistoryRow(id) }
    }

    private var historyClickModifiers: NSEvent.ModifierFlags {
        // The modifier key may already be up by the time SwiftUI runs the button action.
        if let event = NSApp.currentEvent, event.type == .leftMouseUp || event.type == .leftMouseDown {
            return event.modifierFlags
        }
        return NSEvent.modifierFlags
    }

    private func historyButton(_ inputs: HistoryButtonInputs, label: HistoryRow) -> some View {
        let item = inputs.item
        let selection = inputs.selection
        let number = inputs.number
        return Button {
            let flags = historyClickModifiers
            store.select(item.id, command: flags.contains(.command), shift: flags.contains(.shift))
            previewFocus()
            restoreSearchFocus()
        } label: {
            label
        }
        .buttonStyle(HistoryRowButtonStyle())
        .focusable(false)
        .simultaneousGesture(TapGesture(count: 2).onEnded {
            guard historyClickModifiers.intersection([.command, .shift, .control, .option]).isEmpty else { return }
            store.selectedID = item.id
            restoreSearchFocus()
            copySelection()
        })
        .accessibilityLabel("\(label.title), \(item.kind.title), from \(label.sourceDescription)")
        .accessibilityHint("Press \(number ?? "") to select this item", isEnabled: number != nil)
        .accessibilityAddTraits(selection.selected ? .isSelected : [])
        .contextMenu {
            let ids = selection.selected ? store.selectedIDs : [item.id]
            if ids.count == 1, let image = store.imageToSave(for: item) {
                Button("Save Image…", systemImage: "square.and.arrow.down") { onSaveImage(image) }
                    .accessibilityIdentifier("saveClipboardImageFromRow")
            }
            Button(ids.count > 1 ? "Delete \(ids.count) Selected Items…" : "Delete", role: .destructive) {
                if !store.selectedIDs.contains(item.id) { store.selectedID = item.id }
                requestDeletion(ids)
            }
            .disabled(store.isDebugMode || store.isStorageBlocked)
        }
    }

    private func itemPreview(for summary: ClipboardItem) -> some View {
        let detail = store.previewDetail(for: summary, hoverDetail: hoverDetail)
        let item = detail ?? summary
        let presentation = store.presentationID
        return VStack(alignment: .leading, spacing: 16) {
            ClipboardKindBadge(kind: item.kind)
            Group {
                switch item.kind {
                case .image:
                    imagePreview(for: item)
                case .file:
                    if item.hasImagePreview {
                        imagePreview(for: item)
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 12) {
                                ForEach(Array(item.files.enumerated()), id: \.offset) { _, file in
                                    Label(file.name, systemImage: "doc")
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                        .help(file.name)
                                }
                            }
                            .font(.system(size: 14))
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                default:
                    ScrollView {
                        ClipboardTextPreview(
                            text: item.content, mask: store.captureFilters.maskPasswords ? item.passwordMask : nil,
                            destination: detail?.previewURL,
                            onOpened: { if store.presentationID == presentation { onPreviewOpened() } },
                            onError: { if store.presentationID == presentation { previewError($0) } }
                        )
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .layoutPriority(1)
            ClipboardPreviewButton(store: store, item: item, onSaveImage: onSaveImage,
                                   onReveal: onPreviewOpened, onError: previewError)
            information(for: item)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
    }

    private func previewError(_ message: String) {
        store.toasts.show(message, source: .notice, title: "Preview", style: .error)
    }

    private func imagePreview(for item: ClipboardItem) -> some View {
        let isMissing = store.missingPreviews.contains(item.id)
        let showsPreview = !isMissing && store.previewID == item.id
        let identity = identity(of: item)
        let isGIF = item.image?.isGIF ?? (item.imageFile?.path.lowercased().hasSuffix(".gif") == true)
        let allowsTextSelection = !isMissing && !isGIF && !store.isDebugMode && ClipboardSelectableImageCanvas.isSupported
        let unavailableMessage = store.unavailableItems.contains(item.id)
            ? (item.kind == .file ? "File unavailable" : "Image unavailable") : "Preview unavailable"
        return ClipboardImagePreview(image: showsPreview ? store.previewImage : nil,
                                     animatedImage: showsPreview ? store.previewAnimatedImage : nil,
                                     unavailableMessage: isMissing ? unavailableMessage : nil,
                                     allowsTextSelection: allowsTextSelection,
                                     resetsTextSelection: searchFocused || isMenuPresented || isDialogPresented
                                         || (isNormalMode && previewTextSelection == nil),
                                     onSelectionChange: { text in
                                         guard previewIdentity == identity else { return }
                                         if text.isEmpty {
                                             guard previewTextSelection?.preview == identity else { return }
                                             previewTextSelection = nil
                                             restoreSearchFocus()
                                         } else {
                                             previewTextSelection = PreviewTextSelection(preview: identity, text: text)
                                             searchFocused = false
                                         }
                                     })
            .padding(12)
            .id(identity)
    }

    private func information(for item: ClipboardItem) -> some View {
        let rows = informationValues(for: item)
        return ScrollView {
            VStack(spacing: 2) {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    informationRow(row.title, value: row.value, shaded: index.isMultiple(of: 2))
                }
            }
        }
        .font(.system(size: 12))
        .frame(height: min(CGFloat(rows.count) * 30 - 2, 180))
        .id(item.id)
    }

    private func informationValues(for item: ClipboardItem) -> [(title: String, value: String)] {
        var rows = [(title: "Source", value: item.source.name),
                    (title: "Copied", value: item.copiedAt.formatted(date: .abbreviated, time: .shortened))]
        if let name = store.syncPreferences.deviceName(for: item) { rows.insert(("Device", name), at: 1) }
        if [.text, .link, .email].contains(item.kind) {
            rows.append(("Characters", item.content.count.formatted()))
        } else if item.kind == .file {
            rows.append((item.files.count == 1 ? "Name" : "Names", item.files.map(\.name).joined(separator: ", ")))
            rows.append((item.files.count == 1 ? "Path" : "Paths", item.files.map(\.path).joined(separator: "\n")))
            rows.append(("Files", item.files.count.formatted()))
            rows.append(("Original size", item.files.allSatisfy { $0.byteCount != nil }
                ? ByteCountFormatter.string(fromByteCount: Int64(item.files.compactMap(\.byteCount).reduce(0, +)), countStyle: .file)
                : "Unknown"))
            if store.unavailableItems.contains(item.id) {
                rows.append(("Status", "File unavailable. Copy the original file again or delete this entry."))
            }
        }
        if let image = item.image {
            rows.append(("Dimensions", "\(image.width) × \(image.height)"))
            rows.append(("Size", ByteCountFormatter.string(fromByteCount: Int64(image.byteCount), countStyle: .file)))
        }
        return rows
    }

    private func informationRow(_ title: String, value: String, shaded: Bool = false) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary).fixedSize()
            Spacer(minLength: 12)
            Text(value)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(value)
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(shaded ? Color.primary.opacity(0.035) : .clear, in: PasketShape.control)
    }

    private func toggleCollection() {
        guard store.canToggleCollection else { return }
        if store.clipboardAccessDenied { store.requestClipboardAccessIfNeeded() }
        else { store.setPaused(!store.isPaused) }
        restoreSearchFocus()
    }

    private var collectionControl: some View {
        let isCollecting = !store.isPaused && store.canToggleCollection && !store.clipboardAccessDenied

        return Button(action: toggleCollection) {
            iconLabel(.collection) {
                ClipboardCollectionIndicator(isCollecting: isCollecting).accessibilityHidden(true)
            }
        }
        .buttonStyle(PasketButtonStyle())
        .focusable(false)
        .fixedSize()
        .disabled(!store.canToggleCollection)
        .help(store.clipboardAccessDenied ? "Allow Clipboard Access…" : store.isPaused ? "Resume" : "Pause")
        .accessibilityLabel("Clipboard collection")
        .accessibilityValue(store.clipboardAccessDenied ? "Clipboard access needed" : isCollecting ? "Collecting" : store.isPaused ? "Paused" : "Inactive")
        .accessibilityIdentifier("clipboardCollectionToggle")
    }

    private var selectRecentControl: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            if store.hasRecentCopies(at: context.date) {
                Button(action: selectRecentCopies) {
                    HStack(spacing: 6) {
                        if !isCompactTimeline && !(shortcuts.vimModeEnabled && store.selectedIDs.count > 1) {
                            Text("Select Recent")
                        }
                        Text("⇧Tab")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(PasketButtonStyle())
                .fixedSize()
                .focusable(false)
                .disabled(!store.canSelectRecentCopies(at: context.date))
                .help(store.query.isEmpty && store.filter == .all && store.sourceFilter == nil
                      ? "Select the latest batch of copies (⇧Tab)"
                      : "Clear search and filters to select recent copies")
                .accessibilityLabel("Select recent copies")
                .accessibilityHint("Shift-Tab selects the latest batch of copies")
                .accessibilityIdentifier("selectRecentCopies")
            }
        }
    }

    private func selectRecentCopies() {
        dismissMenus()
        Task { await store.selectRecentCopies() }
    }

    @ViewBuilder
    private var historyCount: some View {
        if shortcuts.vimModeEnabled {
            let items = store.historyReferences
            let rows = rowWindow.rows(in: items)
            if rows.isEmpty {
                Text("0 items")
            } else {
                let range = "\(rows.startIndex + 1)–\(rows.endIndex)"
                ViewThatFits(in: .horizontal) {
                    Text("\(range) / \(items.count)").fixedSize()
                    Text(range)
                }
                .lineLimit(1)
                .accessibilityLabel("Items \(rows.startIndex + 1) through \(rows.endIndex) of \(items.count)")
            }
        } else {
            let total = store.isDebugMode ? store.displayedItems.count : store.totalCount
            let matches = store.isDebugMode ? store.filteredItems.count : store.matchingCount
            if matches < total {
                Text("\(matches) of \(total) items")
            } else {
                Text("\(total) items")
            }
        }
    }

    private var footer: some View {
        let selectedCount = store.selectedIDs.count
        let multiple = selectedCount > 1
        let compactSelection = multiple && isCompactTimeline && isNormalMode
        let pasteTitle = multiple ? (store.canCombineSelection ? "Paste Together" : "Start Paste Queue") : "Paste"
        return HStack(spacing: 6) {
            if shortcuts.vimModeEnabled {
                Text(isNormalMode ? "Normal" : "Insert")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .fixedSize()
                    .accessibilityLabel(isNormalMode ? "Normal mode" : "Insert mode")
            }
            collectionControl
            if !compactSelection {
                historyCount
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .help("Change history limits in Settings → History. New text entries are limited to \(store.retentionSettings.maximumTextCharacters.formatted()) characters.")
            }
            Spacer(minLength: 0)
            selectRecentControl
            let pinned = appearance.keepTimelinePreviewOpen
            Button(action: togglePreview) {
                iconLabel(.inspect) { Image(systemName: pinned ? "eye.fill" : "eye") }
            }
            .buttonStyle(PasketButtonStyle(isActive: pinned))
            .focusable(false).fixedSize()
            .disabled(!pinned && store.selectedID == nil)
            .help(pinned ? "Return to automatic previews" : "Keep the preview open whenever you open Timeline")
            .accessibilityLabel(pinned ? "Unpin Preview" : "Keep Preview Open")
            .accessibilityAddTraits(pinned ? .isSelected : [])
            .accessibilityIdentifier("toggleHistoryPreview")
            if multiple {
                let summary = Text("\(selectedCount) Selected")
                ViewThatFits(in: .horizontal) {
                    summary.fixedSize()
                    Label("\(selectedCount)", systemImage: "checkmark")
                        .accessibilityLabel(summary)
                }
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .help(summary)
            }
            Button(role: .destructive) {
                requestDeletion(store.selectedIDs)
                restoreSearchFocus()
            } label: {
                iconLabel(.delete) { Image(systemName: "trash") }
            }
            .buttonStyle(PasketButtonStyle())
            .focusable(false)
            .fixedSize()
            .disabled(store.isDebugMode || store.selectedItem == nil || store.isLoading || store.isStorageBlocked
                      || store.isCopying || store.pasteQueue.isPasting)
            .help(shortcuts.deletionShortcut.map { "Delete selected history entries (\($0.displayName))" }
                  ?? "Delete selected history entries")
            .accessibilityIdentifier("deleteSelectedClipboardItem")
            .accessibilityLabel("Delete \(selectedCount) selected items")
            Button(action: copySelection) {
                HStack(spacing: 6) {
                    Text(compactSelection ? (store.canCombineSelection ? "Paste" : "Queue") : pasteTitle)
                    if isNormalMode { commandHint(.paste) }
                    else { Image(systemName: "return").foregroundStyle(.secondary).pasketButtonIcon() }
                }
                .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(PasketButtonStyle(isProminent: true))
            .focusable(false)
            .fixedSize()
            .disabled(!store.canCopySelection || store.pasteQueue.isPasting || store.isSearching)
            .help("Paste selected content into your previous app")
            .accessibilityLabel(pasteTitle)
            .accessibilityIdentifier("copyClipboardItem")
            if selectedCount > 0 {
                Button {
                    toggleMenu(.options)
                } label: {
                    HStack(spacing: 6) {
                        if !isNormalMode && !isCompactTimeline { Text("Options") }
                        if isNormalMode && keymap.hint(.options) != nil { commandHint(.options) }
                        else { Text("⌥").foregroundStyle(.secondary).pasketButtonIcon() }
                    }
                    .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(PasketButtonStyle(isActive: presentedMenu == .options))
                .focusable(false)
                .fixedSize()
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("clipboardPanel")) } action: { pasteControlFrame = $0 }
                .help("Hold Option (⌥) to show Pin, Share as Image and other actions")
                .accessibilityLabel(selectedCount == 1 ? "Item options" : "Paste actions and options")
                .accessibilityIdentifier("clipboardPasteActions")
            }
            Button {
                toggleMenu(.more)
            } label: {
                iconLabel(.more) { Image(systemName: "ellipsis") }
            }
            .buttonStyle(PasketButtonStyle(isActive: presentedMenu == .more))
            .focusable(false)
            .fixedSize()
            .onGeometryChange(for: CGRect.self) { geometry in
                geometry.frame(in: .named("clipboardPanel"))
            } action: { frame in
                moreControlFrame = frame
            }
            .help("More actions")
            .accessibilityLabel("More actions")
            .accessibilityIdentifier("clipboardMoreActions")
        }
        .controlSize(isNormalMode ? .large : .regular)
        .lineLimit(1)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    private func handleToastAction(_ action: PasketToast.Action) {
        switch action {
        case .retryStorage:
            Task { await store.retryStorage() }
        case .reviewHistory:
            onOpenSettings()
        }
    }

    private func openSystemSettings(for permission: SystemAccessController.Permission) {
        store.systemAccess.dismiss()
        onDismiss()
        switch permission {
        case .accessibility:
            pasteController.openAccessibilitySettings()
        case .clipboard:
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.systempreferences") {
                NSWorkspace.shared.open(url)
            }
        }
    }

    private func copySelection() {
        if store.selectedIDs.count > 1 && !store.canCombineSelection {
            startPasteQueue()
        } else { pasteCombinedSelection() }
    }

    // A numbered menu command can still be held when copying finishes.
    private var pasteInvocationKey: UInt32? {
        guard isNormalMode, let event = NSApp.currentEvent, event.type == .keyDown else { return nil }
        return UInt32(event.keyCode)
    }

    private func startPasteQueue() {
        guard store.canCopySelection, !store.isSearching, !store.pasteQueue.isPasting else { return }
        if shortcuts.pasteNextShortcut == nil {
            pendingQueueItems = orderedSelectedItems
            pendingQueuePresentationID = store.presentationID
            startsQueueAfterSetup = false
            dismissMenus()
            searchFocused = false
            shortcuts.beginPasteQueueSetup()
            isShowingQueueSetup = true
            return
        }
        onStartPasteQueue(orderedSelectedItems, pasteInvocationKey)
    }

    private func finishQueueSetup() {
        let items = pendingQueueItems
        let shouldStart = startsQueueAfterSetup && pendingQueuePresentationID == store.presentationID && !items.isEmpty
        if shortcuts.isConfiguringPasteQueue { shortcuts.cancelRecording() }
        startsQueueAfterSetup = false
        pendingQueueItems = []
        pendingQueuePresentationID = nil
        restoreSearchFocus()
        if shouldStart { onStartPasteQueue(items, nil) }
    }

    private func mergeSelectedImages(_ layout: ClipboardImageMergeLayout) {
        dismissMenus()
        let reversed = reversePasteOrder
        let style = mergeStyle
        Task { await store.copySelection(reversed: reversed, mergeLayout: layout, mergeStyle: style) }
    }

    private func pasteCombinedSelection() {
        guard store.selectedIDs.count == 1 || store.canCombineSelection else { return }
        let presentation = store.presentationID
        let separator = textSeparator
        let reversed = reversePasteOrder
        let keyCode = pasteInvocationKey
        Task {
            if await store.copySelection(separator: separator, reversed: reversed), store.presentationID == presentation {
                // Give the copied rows feedback during the existing key-release wait.
                pasteFeedback += 1
                onPasteCopiedItem(keyCode)
            }
        }
    }

    private var queueStatus: some View {
        HStack(spacing: 10) {
            Image(systemName: "text.insert").foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 3) {
                Text("Next: \(store.nextPasteTitle)").lineLimit(1)
                Text("\(store.pasteQueue.remainingCount) remaining · \(shortcuts.pasteNextShortcut.map { "\($0.displayName) to paste next" } ?? "Choose Paste Next when ready")")
                    .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            Button { onPasteNext(nil) } label: {
                HStack(spacing: 6) {
                    Text("Paste Next")
                    commandHint(.pasteNext)
                }
            }
            .buttonStyle(PasketButtonStyle(isProminent: true))
            .disabled(store.pasteQueue.isPasting || store.isCopying)
            Button { store.pasteQueue.cancel() } label: {
                HStack(spacing: 6) {
                    Text("Cancel")
                    commandHint(.cancelQueue)
                }
            }
            .buttonStyle(PasketButtonStyle())
        }
        .font(.system(size: 12)).padding(.horizontal, 14).padding(.vertical, 10)
        .accessibilityElement(children: .contain).accessibilityLabel("Paste queue")
    }

    private func requestDeletion(_ ids: Set<UUID>) {
        guard !ids.isEmpty, !store.isDebugMode, !store.isStorageBlocked, !store.isLoading,
              !store.isCopying, !store.pasteQueue.isPasting else { return }
        if ids.count == 1 {
            store.deleteItems(ids)
        } else {
            pendingDeletion = ids
            dismissMenus()
            searchFocused = false
            isConfirmingDeletion = true
        }
    }

    private func toggleMenu(_ menu: HistoryMenu) {
        presentedMenu = presentedMenu == menu ? nil : menu
        restoreSearchFocus()
    }

    private func resetFilter() {
        store.filter = .all
        store.sourceFilter = nil
        dismissMenus()
    }

    private func performAction(_ action: ClipboardMoreActionsMenu.Action) {
        if action == .share, !store.canShareSelection { return }
        dismissMenus()
        switch action {
        case .pin:
            onPin()
        case .share:
            isOptionHeld = false
            searchFocused = false
            isShowingShare = true
        case .saveImage:
            if let image = selectedImageToSave { onSaveImage(image) }
        case .management:
            searchFocused = false
            onOpenManagement()
        case .settings:
            searchFocused = false
            onOpenSettings()
        case .clearHistory:
            searchFocused = false
            isConfirmingClear = true
        case .deleteUnavailableFiles:
            Task { await store.deleteUnavailableFiles() }
        }
    }

    private func dismissMenus() {
        presentedMenu = nil
        restoreSearchFocus()
    }
}

private struct HistoryVisualTextView: NSViewRepresentable {
    let selection: HistoryVisualSelection

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.documentView = selection.view
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        if scrollView.documentView !== selection.view { scrollView.documentView = selection.view }
    }
}

private struct WindowKeyStateObserver: NSViewRepresentable {
    var onChange: (Bool) -> Void

    func makeNSView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ nsView: ObserverView, context: Context) {
        nsView.onChange = onChange
    }

    final class ObserverView: NSView {
        var onChange: (Bool) -> Void = { _ in }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self)
            guard let window else { return }
            for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
                center.addObserver(self, selector: #selector(windowKeyStateChanged), name: name, object: window)
            }
            windowKeyStateChanged()
        }

        @objc private func windowKeyStateChanged() {
            // Let AppKit finish changing the key window before SwiftUI requests the field editor.
            DispatchQueue.main.async { [weak self, weak window = window] in
                guard let self, let window, self.window === window else { return }
                self.onChange(window.isKeyWindow)
            }
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }
    }
}

enum PasketPickerLayout {
    static let minimumLabelHeight: CGFloat = 18
    static let optionGap: CGFloat = 2
    static let triggerGap: CGFloat = 4
    static let contentInset: CGFloat = 14

    static func optionsHeight(optionCount: Int, controlHeight: CGFloat) -> CGFloat {
        CGFloat(optionCount) * controlHeight + CGFloat(max(0, optionCount - 1)) * optionGap
    }
}

extension EnvironmentValues {
    @Entry var historyNormalMode = false
    @Entry var historyKeymap = HistoryKeymap()
}

extension View {
    func historyMenuKeys<Item>(enabled: Bool, map: HistoryKeymap, items: [Item], key: @escaping (Item) -> String?,
                               move: @escaping (Int) -> Void, select: @escaping (Item) -> Void) -> some View {
        background {
            if enabled {
                ShortcutEventMonitor { event in
                    guard let label = HistoryKeymap.key(for: event) else { return false }
                    if label == map.hint(.down) || label == map.hint(.up) {
                        move(label == map.hint(.down) ? 1 : -1)
                        return true
                    }
                    guard let item = items.first(where: { key($0) == label }) else { return false }
                    if !event.isARepeat { select(item) }
                    return true
                }
            }
        }
    }
}

struct PasketPickerOption<Label: View>: View {
    let isHighlighted: Bool
    let isSelected: Bool
    let controlHeight: CGFloat
    var action: () -> Void
    @ViewBuilder var label: () -> Label

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                label()
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 10)
                    .opacity(isSelected ? 1 : 0)
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(PasketMenuItemStyle(isHighlighted: isHighlighted, isSelected: isSelected,
                                         pickerHeight: controlHeight))
        .focusable(false)
    }
}

private struct PasketPickerMenu<Selection: Hashable>: View {
    let title: String
    let selection: Selection
    let options: [Selection]
    var optionTitle: (Selection) -> String
    var valueAlignment: Alignment = .leading
    let width: CGFloat
    let controlHeight: CGFloat
    var opensUpward = false
    var onSelect: (Selection) -> Void
    var onDismiss: () -> Void

    @State private var highlightedOption: Selection?
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: PasketPickerLayout.optionGap) {
            ForEach(options, id: \.self) { option in
                PasketPickerOption(isHighlighted: highlightedOption == option, isSelected: selection == option,
                                   controlHeight: controlHeight, action: { onSelect(option) }) {
                    Text(optionTitle(option))
                        .monospacedDigit()
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: valueAlignment)
                }
                .onHover { hovering in
                    if hovering {
                        highlightedOption = option
                    } else if highlightedOption == option {
                        highlightedOption = nil
                    }
                }
            }
        }
        .frame(width: width)
        .padding(PasketShape.menuInset)
        .modifier(ClipboardMenuSurface(opensUpward: opensUpward))
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onAppear {
            highlightedOption = selection
            isFocused = true
        }
        .onKeyPress(.downArrow) {
            moveHighlight(by: 1)
            return .handled
        }
        .onKeyPress(.upArrow) {
            moveHighlight(by: -1)
            return .handled
        }
        .onKeyPress(.return) {
            onSelect(highlightedOption ?? selection)
            return .handled
        }
        .onExitCommand(perform: onDismiss)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private func moveHighlight(by offset: Int) {
        guard !options.isEmpty else { return }
        let current = options.firstIndex(of: highlightedOption ?? selection) ?? 0
        highlightedOption = options[(current + offset + options.count) % options.count]
    }
}

private struct PasketMenuItemStyle: ButtonStyle {
    var isHighlighted: Bool
    var isSelected = false
    var pickerHeight: CGFloat? = nil
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let selectionFill = Color.accentColor.opacity(isSelected ? 0.08 : 0)
        let isPicker = pickerHeight != nil
        let isInteracting = isEnabled && (isHighlighted || configuration.isPressed)
        let interactionFill = (isPicker ? Color.accentColor : .primary).opacity(
            isEnabled ? (configuration.isPressed ? (isPicker ? 0.18 : 0.08)
                : isHighlighted ? (isPicker ? 0.12 : 0.04) : 0) : 0
        )
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(configuration.role == .destructive ? Color.red
                : isSelected || (isPicker && isInteracting) ? .accentColor : .primary)
            .padding(.horizontal, pickerHeight == nil ? 8 : PasketPickerLayout.contentInset)
            .frame(minHeight: pickerHeight == nil ? 32 : nil)
            .frame(height: pickerHeight)
            .contentShape(PasketShape.control)
            .background {
                PasketShape.control.fill(selectionFill)
                PasketShape.control.fill(interactionFill)
            }
            .opacity(isEnabled ? 1 : 0.35)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct ClipboardMenuSurface: ViewModifier {
    let opensUpward: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pasketAppearance) private var appearance
    @Environment(\.pasketReduceMotion) private var reduceMotion
    @State private var isExpanded = false

    func body(content: Content) -> some View {
        content
            .background {
                if appearance == .classic {
                    PasketShape.menu.fill(.regularMaterial)
                }
            }
            .glassEffect(appearance == .liquidGlass ? .regular : .identity, in: PasketShape.menu)
            .overlay {
                if appearance == .classic {
                    PasketShape.menu
                        .strokeBorder(.primary.opacity(colorScheme == .dark ? 0.12 : 0.08))
                        .allowsHitTesting(false)
                }
            }
            .shadow(color: .black.opacity(appearance == .classic ? (colorScheme == .dark ? 0.2 : 0.12) : 0),
                    radius: 12, x: 0, y: 5)
            .scaleEffect(x: 1, y: isExpanded || reduceMotion ? 1 : 0.94,
                         anchor: opensUpward ? .bottom : .top)
            .offset(y: isExpanded || reduceMotion ? 0 : opensUpward ? 6 : -6)
            .opacity(isExpanded || reduceMotion ? 1 : 0)
            .allowsHitTesting(isExpanded || reduceMotion)
            .onAppear {
                withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.88)) {
                    isExpanded = true
                }
            }
    }
}

struct ClipboardBackgroundSwatch: View {
    let value: ClipboardImageBackground

    var body: some View {
        if value != .transparent {
            PasketShape.compact
                .fill(LinearGradient(colors: value.colors.map { Color(cgColor: $0) },
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 32, height: 16)
                .accessibilityHidden(true)
        }
    }
}

private struct ClipboardItemActions {
    let canPin: Bool
    let pinShortcut: GlobalShortcut?
    let canShare: Bool
    let shareShortcut: GlobalShortcut?
}

private struct ClipboardPasteActionsMenu: View {
    @Environment(\.historyNormalMode) private var normalMode
    @Environment(\.historyKeymap) private var keymap
    private enum Row: Hashable {
        case together, queue, merge, pin, share, reverse, background, roundedCorners, back
        case preset(ClipboardImageBackground)
        case separator(ClipboardTextSeparator)
        case layout(ClipboardImageMergeLayout)

        var title: String {
            switch self {
            case .together: "Paste Together"
            case .queue: "Start Paste Queue"
            case .merge: "Merge Images"
            case .pin: ClipboardMoreActionsMenu.Action.pin.title
            case .share: ClipboardMoreActionsMenu.Action.share.title
            case .background: "Background"
            case .roundedCorners: "Round Outer Corners"
            case .back: "Back to Options"
            case .preset(let value): value.rawValue
            case .reverse: "Reverse Order"
            case .separator(let value): value.title
            case .layout(let value): value.title
            }
        }

        var symbol: String? {
            switch self {
            case .together: "doc.on.clipboard"
            case .queue: "text.insert"
            case .merge: "photo.stack"
            case .pin: ClipboardMoreActionsMenu.Action.pin.symbol
            case .share: ClipboardMoreActionsMenu.Action.share.symbol
            case .back: "chevron.left"
            case .background: "paintpalette"
            default: nil
            }
        }
    }

    let canCombine: Bool
    let canPaste: Bool
    let itemActions: ClipboardItemActions
    let imageCount: Int
    let showsNumberShortcuts: Bool
    @Binding var separator: ClipboardTextSeparator
    @Binding var mergeLayout: ClipboardImageMergeLayout?
    @Binding var mergeStyle: ClipboardImageMergeStyle
    @Binding var reversed: Bool
    @State private var showsBackgrounds = false
    var onPaste: () -> Void
    var onQueue: () -> Void
    var onItemAction: (ClipboardMoreActionsMenu.Action) -> Void
    var onMerge: (ClipboardImageMergeLayout) -> Void
    var onDismiss: () -> Void
    @State private var highlighted: Row? = .together
    @State private var lastHighlighted: Row = .together
    @FocusState private var isFocused: Bool
    private var selectedLayout: ClipboardImageMergeLayout {
        mergeLayout ?? .defaultLayout(for: imageCount)
    }

    private var pasteActions: [Row] {
        imageCount > 1 ? [.together, .queue, .merge] : [.together, .queue]
    }

    private var pasteOptions: [Row] {
        imageCount > 1 ? ClipboardImageMergeLayout.allCases.map(Row.layout)
            : ClipboardTextSeparator.allCases.map(Row.separator)
    }

    // Pin and Share have their own shortcuts. Keep the numbered paste and merge actions stable.
    private var numberedRows: [Row] { pasteActions + pasteOptions + [.reverse] }

    private func shortcut(for row: Row) -> String? {
        switch row {
        case .pin: keymap.hint(.pin)
        case .background: keymap.hint(.background)
        case .roundedCorners: keymap.hint(.roundedCorners)
        case .back: keymap.hint(.back)
        case .preset(let value): ClipboardImageBackground.allCases.firstIndex(of: value).map { String($0 + 1) }
        default: numberedRows.firstIndex(of: row).map { String($0 + 1) }
        }
    }

    private var rows: [Row] {
        if showsBackgrounds {
            return [.back] + ClipboardImageBackground.allCases.map(Row.preset)
        }
        // A two-image grid duplicates Side by Side.
        var options = pasteOptions.filter { $0 != .layout(.grid) || imageCount > 2 }
        if imageCount > 1 { options += [.background, .roundedCorners] }
        return pasteActions + [.pin, .share] + options + [.reverse]
    }

    private var enabledRows: [Row] {
        rows.filter { row in
            switch row {
            case .together: canCombine && canPaste
            case .queue, .merge: canPaste
            case .pin: itemActions.canPin
            case .share: itemActions.canShare
            case .separator: canCombine
            case .layout, .reverse, .background, .roundedCorners, .back, .preset: true
            }
        }
    }

    private func isSelected(_ row: Row) -> Bool {
        switch row {
        case .separator(let value): value == separator
        case .layout(let value): value == selectedLayout
        case .preset(let value): value == mergeStyle.background
        case .roundedCorners: mergeStyle.roundedCorners
        case .reverse: reversed
        default: false
        }
    }

    private var menuRows: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(rows, id: \.self) { row in
                if row == .separator(.newline) || row == .layout(.horizontal) {
                    if !canCombine, imageCount == 0 {
                        Text(ClipboardBatch.unsupportedMessage)
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true).padding(8)
                    }
                    Divider().padding(.horizontal, 8).padding(.vertical, 4)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(imageCount > 1 ? "Merge Images Only" : "Paste Together Only")
                            .font(.system(size: 11, weight: .semibold))
                        if imageCount > 1 {
                            Text(canCombine ? "Save and copy as one PNG" : "Combine images and files as one PNG")
                                .font(.system(size: 11))
                        } else {
                            Text("Separate text with").font(.system(size: 11))
                        }
                    }
                    .foregroundStyle(.secondary).padding(8)
                }
                if row == .reverse {
                    Divider().padding(.horizontal, 8).padding(.vertical, 4)
                }
                Button { choose(row) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: row.symbol ?? "checkmark")
                            .frame(width: 16)
                            .opacity(row.symbol != nil || isSelected(row) ? 1 : 0)
                        Text(row.title).frame(maxWidth: .infinity, alignment: .leading)
                        if row == .background {
                            Text(mergeStyle.background.rawValue).foregroundStyle(.secondary)
                            ClipboardBackgroundSwatch(value: mergeStyle.background)
                            Image(systemName: "chevron.right").foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                        } else if case .preset(let value) = row {
                            ClipboardBackgroundSwatch(value: value)
                        }
                        if normalMode, !showsNumberShortcuts, let key = shortcut(for: row) {
                            ShortcutKeycap(key: key).foregroundStyle(.secondary)
                        } else if row == .pin, let pinShortcut = itemActions.pinShortcut {
                            ShortcutKeycaps(shortcut: pinShortcut).foregroundStyle(.secondary)
                        } else if row == .share, let shareShortcut = itemActions.shareShortcut {
                            ShortcutKeycaps(shortcut: shareShortcut).foregroundStyle(.secondary)
                        } else if showsNumberShortcuts, let index = numberedRows.firstIndex(of: row) {
                            Text("\(index + 1)")
                                .monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                }
                .buttonStyle(PasketMenuItemStyle(isHighlighted: highlighted == row, isSelected: isSelected(row)))
                .accessibilityIdentifier("pinClipboardItem", isEnabled: row == .pin)
                .accessibilityHint("Keep each selected item in a separate floating window", isEnabled: row == .pin)
                .accessibilityIdentifier(ClipboardMoreActionsMenu.Action.share.accessibilityIdentifier, isEnabled: row == .share)
                .accessibilityHint(ClipboardMoreActionsMenu.Action.share.help, isEnabled: row == .share)
                .accessibilityHint("Reverse the numbered order for pasting, sharing and merging", isEnabled: row == .reverse)
                .accessibilityIdentifier("mergeImageRoundedCorners", isEnabled: row == .roundedCorners)
                .accessibilityHint("Round the four outer corners of the merged PNG", isEnabled: row == .roundedCorners)
                .accessibilityIdentifier("mergeImageBackground", isEnabled: row == .background)
                .accessibilityIdentifier("mergeClipboardImages", isEnabled: row == .merge)
                .accessibilityHint("Show the merged image in history and copy it to the clipboard", isEnabled: row == .merge)
                .focusable(false)
                .disabled(!enabledRows.contains(row))
                .onHover { hovering in
                    if hovering, enabledRows.contains(row) {
                        highlighted = row
                        lastHighlighted = row
                    }
                    else if highlighted == row { highlighted = nil }
                }
            }
        }
    }

    var body: some View {
        menuRows
            .padding(PasketShape.menuInset).frame(width: normalMode ? 302 : 272)
            .modifier(ClipboardMenuSurface(opensUpward: true))
            .focusable().focusEffectDisabled().focused($isFocused)
            .onAppear {
                lastHighlighted = enabledRows.first ?? .reverse
                highlighted = lastHighlighted
                isFocused = true
            }
            .historyMenuKeys(enabled: normalMode, map: keymap, items: enabledRows, key: shortcut, move: move, select: choose)
            .onKeyPress(.downArrow) { move(by: 1); return .handled }
            .onKeyPress(.upArrow) { move(by: -1); return .handled }
            .onKeyPress(.return) {
                choose(highlighted ?? lastHighlighted)
                return .handled
            }
            .onKeyPress(.rightArrow) {
                guard (highlighted ?? lastHighlighted) == .background else { return .ignored }
                choose(.background)
                return .handled
            }
            .onKeyPress(.leftArrow) {
                guard showsBackgrounds else { return .ignored }
                choose(.back)
                return .handled
            }
            .onExitCommand {
                if showsBackgrounds { choose(.back) } else { onDismiss() }
            }
            .background {
                ShortcutEventMonitor { event in
                    guard !showsBackgrounds, showsNumberShortcuts,
                          itemActions.pinShortcut?.matches(event) != true, itemActions.shareShortcut?.matches(event) != true,
                          event.modifierFlags.intersection([.command, .control, .option, .shift]) == .option else { return false }
                    let keys = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4,
                                kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7]
                    guard let index = keys.firstIndex(of: Int(event.keyCode)) else { return false }
                    if !event.isARepeat { choose(numberedRows[index]) }
                    return true
                }
            }
            .accessibilityElement(children: .contain).accessibilityLabel("Paste actions and options")
    }

    private func move(by offset: Int) {
        let rows = enabledRows
        guard !rows.isEmpty else { return }
        // Mouse exit clears only visual feedback, preserving the keyboard action target.
        let index = rows.firstIndex(of: highlighted ?? lastHighlighted) ?? 0
        lastHighlighted = rows[(index + offset + rows.count) % rows.count]
        highlighted = lastHighlighted
    }

    private func choose(_ row: Row) {
        guard enabledRows.contains(row) else { return }
        switch row {
        case .together: onPaste()
        case .queue: onQueue()
        case .pin: onItemAction(.pin)
        case .share: onItemAction(.share)
        case .merge: onMerge(selectedLayout)
        case .roundedCorners: mergeStyle.roundedCorners.toggle()
        case .background, .back, .preset:
            if case .preset(let value) = row { mergeStyle.background = value }
            showsBackgrounds = row == .background
            lastHighlighted = showsBackgrounds ? .preset(mergeStyle.background) : .background
            highlighted = lastHighlighted
        case .separator(let value): separator = value
        case .layout(let value): mergeLayout = value
        case .reverse: reversed.toggle()
        }
    }
}

private struct ClipboardMoreActionsMenu: View {
    @Environment(\.historyNormalMode) private var normalMode
    @Environment(\.historyKeymap) private var keymap
    enum Action {
        case pin, share, saveImage, deleteUnavailableFiles, clearHistory, management, settings

        var title: String {
            switch self {
            case .pin: "Pin"
            case .share: "Share as Image…"
            case .saveImage: "Save Image…"
            case .deleteUnavailableFiles: "Delete Unavailable Files"
            case .clearHistory: "Delete All Entries…"
            case .management: "Management…"
            case .settings: "Settings…"
            }
        }
        var isDestructive: Bool { self == .deleteUnavailableFiles || self == .clearHistory }

        var command: HistoryCommand? {
            switch self {
            case .pin: .pin
            case .share: nil
            case .saveImage: .saveImage
            case .deleteUnavailableFiles: .deleteUnavailable
            case .clearHistory: .clearHistory
            case .management: nil
            case .settings: .settings
            }
        }

        var symbol: String {
            switch self {
            case .pin: "pin"
            case .share: "square.and.arrow.up"
            case .saveImage: "square.and.arrow.down"
            case .deleteUnavailableFiles, .clearHistory: "trash"
            case .management: "rectangle.3.group"
            case .settings: "gearshape"
            }
        }

        var help: String {
            switch self {
            case .pin: "Keep the selected item in a floating window"
            case .share: "Preview, copy, save, or share the selection as one image"
            case .saveImage: "Save the selected image to a file"
            case .deleteUnavailableFiles: "Remove history entries with unavailable files. Original files are kept."
            case .clearHistory: "Clear all clipboard history after confirmation"
            case .management: "Manage clipboard history"
            case .settings: "Open Settings"
            }
        }
        var accessibilityIdentifier: String {
            switch self {
            case .pin: "pinClipboardItem"
            case .share: "shareClipboardSelection"
            case .saveImage: "saveClipboardImage"
            case .deleteUnavailableFiles: "deleteUnavailableClipboardFiles"
            case .clearHistory: "clearClipboardHistory"
            case .management: "openHistoryManagement"
            case .settings: "openPasketSettings"
            }
        }
    }

    var itemActions: ClipboardItemActions?
    var takesFocus = true
    let canSaveImage: Bool
    var canClearHistory = false
    var onSelect: (Action) -> Void
    var onDismiss: () -> Void

    @State private var highlightedAction: Action?
    @FocusState private var isFocused: Bool

    private var isItemMenu: Bool { itemActions != nil }
    private var actions: [Action] {
        let rows: [Action] = isItemMenu ? [.pin, .share, .saveImage] : [.saveImage, .deleteUnavailableFiles, .clearHistory, .management, .settings]
        return rows.filter { $0 != .saveImage || canSaveImage }
    }
    private var enabledActions: [Action] {
        actions.filter { action in
            switch action {
            case .pin: itemActions?.canPin == true
            case .share: itemActions?.canShare == true
            default: !action.isDestructive || canClearHistory
            }
        }
    }
    private var defaultAction: Action? { isItemMenu ? enabledActions.first : .settings }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(actions, id: \.self) { action in
                if action == .management || (canSaveImage && action == .deleteUnavailableFiles) {
                    Divider().padding(.horizontal, 8).padding(.vertical, 4)
                }
                Button(role: action.isDestructive ? .destructive : nil) {
                    onSelect(action)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: action.symbol)
                            .font(.system(size: 13, weight: .regular))
                            .frame(width: 16)
                        Text(action.title)
                            .font(.system(size: 13, weight: .medium))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if normalMode && takesFocus, let command = action.command, let key = keymap.hint(command) {
                            ShortcutKeycap(key: key).foregroundStyle(.secondary)
                        } else if action == .pin, let pinShortcut = itemActions?.pinShortcut {
                            ShortcutKeycaps(shortcut: pinShortcut).foregroundStyle(.secondary)
                        } else if action == .share, let shareShortcut = itemActions?.shareShortcut {
                            ShortcutKeycaps(shortcut: shareShortcut).foregroundStyle(.secondary)
                        }
                    }
                }
                .buttonStyle(PasketMenuItemStyle(isHighlighted: highlightedAction == action))
                .focusable(false)
                .disabled(!enabledActions.contains(action))
                .onHover { hovering in
                    if hovering, enabledActions.contains(action) {
                        highlightedAction = action
                    } else if highlightedAction == action {
                        highlightedAction = nil
                    }
                }
                .help(action.help)
                .accessibilityIdentifier(action.accessibilityIdentifier)
            }
        }
        .padding(PasketShape.menuInset)
        .frame(minWidth: 208)
        .fixedSize(horizontal: true, vertical: false)
        .modifier(ClipboardMenuSurface(opensUpward: true))
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onAppear {
            highlightedAction = defaultAction
            isFocused = takesFocus || normalMode
        }
        .historyMenuKeys(enabled: normalMode, map: keymap, items: enabledActions, key: { $0.command.flatMap { keymap.hint($0) } },
                         move: moveHighlight, select: onSelect)
        .onKeyPress(.downArrow) {
            moveHighlight(by: 1)
            return .handled
        }
        .onKeyPress(.upArrow) {
            moveHighlight(by: -1)
            return .handled
        }
        .onKeyPress(.return) {
            if let action = highlightedAction ?? defaultAction, enabledActions.contains(action) { onSelect(action) }
            return .handled
        }
        .onExitCommand(perform: onDismiss)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(isItemMenu ? "Item options" : "More actions")
        .onChange(of: enabledActions) {
            if let highlightedAction, !enabledActions.contains(highlightedAction) {
                self.highlightedAction = defaultAction
            }
        }
    }

    private func moveHighlight(by offset: Int) {
        let actions = enabledActions
        guard let highlightedAction, let current = actions.firstIndex(of: highlightedAction) else {
            self.highlightedAction = offset > 0 ? actions.first : actions.last
            return
        }
        self.highlightedAction = actions[(current + offset + actions.count) % actions.count]
    }
}

struct HistoryRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        // Selection is the row's feedback; pressing must not dim it before selection changes.
        configuration.label
    }
}

struct HistoryRow: View {
    enum ImageTile {
        case timeline, management
    }

    let item: ClipboardItem
    let title: String
    let source: HistorySourceLabel
    let isSelected: Bool
    let isFocused: Bool
    let isMarked: Bool
    let pasteFeedback: Int
    let number: String?
    @Environment(\.historyNormalMode) private var normalMode
    @Environment(\.sourceAppStyle) private var appStyle
    @Environment(\.sourceDeviceStyle) private var deviceStyle
    var thumbnail: NSImage?
    var isUnavailable = false
    var tile: ImageTile?
    var query = ""
    @State private var isHovered = false
    @Environment(\.pasketReduceMotion) private var reduceMotion

    private var imageTile: some View {
        ZStack {
            if let thumbnail {
                Image(nsImage: thumbnail).resizable().scaledToFit()
            } else {
                Image(systemName: isUnavailable ? "exclamationmark.triangle" : "photo").foregroundStyle(.secondary)
            }
        }
    }

    var sourceDescription: String { source.fullName }
    private var imageHelp: String { "\(title) · \(sourceDescription)" }

    private static let deviceColors: [Color] = [.blue, .orange, .purple, .green, .pink, .teal, .indigo, .brown]

    private var sourceLabel: some View {
        HStack(spacing: 4) {
            if appStyle == .icon {
                HistorySourceIcon(source: HistorySourceKey(source.app))
                    .frame(width: 16, height: 16)
            }
            if let text = source.visibleText(appStyle: appStyle, deviceStyle: deviceStyle) {
                highlighted(text).font(.system(size: 11)).lineLimit(1)
            }
            if deviceStyle == .icon, let device = source.device {
                Image(systemName: "cloud.fill")
                    .foregroundStyle(Self.deviceColors[device.colorIndex % Self.deviceColors.count])
                    .frame(width: 16, height: 16)
            }
        }
        .font(.system(size: 13))
        .foregroundStyle(.secondary)
        .frame(maxWidth: 120, alignment: .trailing)
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(sourceDescription)
        .help(sourceDescription)
    }

    // Highlight displayed strings only. A masked title must never reveal a matching password.
    private func highlighted(_ text: String) -> Text {
        guard !query.isEmpty else { return Text(verbatim: text) }
        var result = AttributedString(text)
        for part in query.split(whereSeparator: \.isWhitespace) {
            var start = text.startIndex
            while let range = text.range(of: String(part), options: [.caseInsensitive, .diacriticInsensitive],
                                         range: start..<text.endIndex),
                  !range.isEmpty, let match = Range(range, in: result) {
                result[match].backgroundColor = Color.accentColor.opacity(0.22)
                start = range.upperBound
            }
        }
        return Text(result)
    }

    private var rowContent: some View {
        HStack(spacing: 9) {
            ZStack {
                if let thumbnail {
                    Image(nsImage: thumbnail).resizable().scaledToFit()
                } else {
                    Image(systemName: item.hasImagePreview ? "photo" : isUnavailable ? "exclamationmark.triangle" : item.kind.symbol)
                }
            }
            .font(.system(size: 13))
            .foregroundStyle(.secondary)
            .frame(width: 24, height: 24)
            .transaction { transaction in
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
            highlighted(title).font(.system(size: 13)).lineLimit(1)
            Spacer(minLength: 0)
            sourceLabel
            if normalMode {
                // Keep text aligned while a menu temporarily owns the number keys.
                ShortcutKeycap(key: number ?? "")
                    .foregroundStyle(isFocused ? Color.accentColor : .secondary)
                    .fixedSize()
                    .opacity(number == nil ? 0 : 1)
                    .accessibilityHidden(true)
            }
        }
    }

    var body: some View {
        let outlined = tile == .management && isMarked
        #if PASKET_BENCHMARK
        let _ = RenderProbe.active?.rowBodies += 1
        #endif
        Group {
            switch tile {
            case .management:
                // Fit the checkbox and outline to the image, leaving room beside thin previews.
                imageTile
                    .frame(minWidth: 48, minHeight: 48)
                    .padding(6)
                    .help(imageHelp)
            case .timeline:
                imageTile
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity)
                    .help(imageHelp)
                    .padding(.horizontal, 9)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case nil:
                rowContent
                    .padding(.horizontal, 9)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        }
        .background {
            PasketShape.control
                .fill(Color.primary.opacity(0.055))
                .opacity(isHovered && !isSelected ? 1 : 0)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
                .animation(nil, value: isSelected)
            PasketShape.control
                .fill(Color.accentColor.opacity(isSelected ? 0.12 : 0))
                .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: isSelected)
            PasketShape.control
                .fill(Color.accentColor.opacity(isFocused && isMarked ? 0.12 : 0))
            if isSelected && !reduceMotion {
                PasketShape.control.fill(Color.accentColor)
                    .keyframeAnimator(initialValue: 0.0, trigger: pasteFeedback) { fill, opacity in
                        fill.opacity(opacity)
                    } keyframes: { _ in
                        MoveKeyframe(0.12)
                        LinearKeyframe(0, duration: 0.12, timingCurve: .easeOut)
                    }
            }
        }
        .overlay {
            PasketShape.control
                .strokeBorder(Color.accentColor.opacity(outlined ? 1 : isFocused ? 0.65 : 0),
                              lineWidth: outlined ? 2 : 1)
                .allowsHitTesting(false)
        }
        .contentShape(PasketShape.control)
        .onHover { isHovered = $0 }
    }
}

struct PasketBadgeStyle: ViewModifier {
    @Environment(\.pasketAppearance) private var appearance

    func body(content: Content) -> some View {
        content
            .font(.system(size: 11, weight: .medium))
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(Color.primary.opacity(appearance == .liquidGlass ? 0.08 : 0.045), in: Capsule())
    }
}

struct ClipboardKindBadge: View {
    let kind: ClipboardKind

    var body: some View {
        Label(kind.title, systemImage: kind.symbol)
            .labelIconToTitleSpacing(4)
            .modifier(PasketBadgeStyle())
            .fixedSize()
            .accessibilityLabel("Type")
            .accessibilityValue(kind.title)
            .accessibilityIdentifier("previewKind")
    }
}

struct ClipboardPreviewButton: View {
    let store: ClipboardStore
    let item: ClipboardItem
    let onSaveImage: (ClipboardImage) -> Void
    var onReveal: () -> Void = {}
    let onError: (String) -> Void

    var body: some View {
        Group {
            if let image = store.imageToSave(for: item) {
                Button("Save Image…", systemImage: "square.and.arrow.down") { onSaveImage(image) }
                    .disabled(store.pasteQueue.isPasting)
                    .accessibilityIdentifier("savePreviewImage")
            } else if item.kind == .file, !item.files.isEmpty, !store.isDebugMode {
                Button("Reveal in Finder", systemImage: "folder") {
                    do {
                        try store.revealFiles(for: item) { urls in
                            NSWorkspace.shared.activateFileViewerSelecting(urls)
                            onReveal()
                        }
                    } catch {
                        onError("A file is unavailable. Copy the original files again in Finder to update their location.")
                    }
                }
                .disabled(store.unavailableItems.contains(item.id))
                .accessibilityIdentifier("revealPreviewFiles")
            }
        }
        .buttonStyle(PasketButtonStyle(hasBackground: true))
        .fixedSize()
    }
}

struct ClipboardImagePreview: View {
    var image: NSImage?
    var animatedImage: NSImage?
    var unavailableMessage: String?
    var allowsTextSelection: Bool
    var resetsTextSelection: Bool
    var onSelectionChange: (String) -> Void
    @Environment(\.pasketReduceMotion) private var reduceMotion
    @State private var showsProgress = false

    private var isLoading: Bool { image == nil && unavailableMessage == nil }

    var body: some View {
        #if PASKET_BENCHMARK
        let _ = RenderProbe.active?.previewBodies += 1
        #endif
        GeometryReader { geometry in
            ZStack {
                if let animatedImage, !reduceMotion {
                    ClipboardAnimatedImageCanvas(image: animatedImage)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                } else if allowsTextSelection, let image {
                    ClipboardSelectableImageCanvas(image: image, resetsSelection: resetsTextSelection,
                                                   onSelectionChange: onSelectionChange)
                } else {
                    ClipboardImageCanvas(image: image)
                }
                if image == nil {
                    if let unavailableMessage {
                        Label(unavailableMessage, systemImage: "photo")
                    } else if showsProgress {
                        ProgressView("Loading preview…")
                    }
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .foregroundStyle(.secondary)
        .task(id: isLoading) {
            showsProgress = false
            guard isLoading else { return }
            do {
                try await Task.sleep(for: .milliseconds(200))
                try Task.checkCancellation()
                showsProgress = true
            } catch {}
        }
        .transaction { transaction in
            transaction.animation = nil
            transaction.disablesAnimations = true
        }
    }
}

private struct PasketButtonLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.pasketButtonIcon().accessibilityHidden(true)
            configuration.title
        }
    }
}

struct PasketButtonStyle: ButtonStyle {
    var isProminent = false
    var isActive = false
    var hasBackground = false
    @Environment(\.controlSize) private var controlSize
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.pasketReduceMotion) private var reduceMotion
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        let sizing: (verticalPadding: CGFloat, minimumHeight: CGFloat) = switch controlSize {
        case .mini: (0, 26)
        case .small: (4, 26)
        case .large, .extraLarge: (6, 34)
        default: (6, 28)
        }
        let isDestructive = configuration.role == .destructive
        let isInteracting = isEnabled && (isHovered || configuration.isPressed)
        let tint: Color = isDestructive ? .red
            : isProminent || isActive ? (isEnabled ? .accentColor : .secondary) : .primary
        let backgroundOpacity: Double = isEnabled && configuration.isPressed ? (hasBackground ? 0.12 : 0.2)
            : isInteracting ? (hasBackground ? 0.08 : 0.12)
            : isProminent || isActive ? 0.08 : hasBackground ? 0.05 : 0
        let borderOpacity: Double = isInteracting ? (hasBackground ? 0.12 : 0.2)
            : isProminent || isActive ? 0.12 : hasBackground ? 0.07 : 0

        configuration.label
            .labelStyle(PasketButtonLabelStyle())
            .font(.system(size: 12, weight: .regular))
            .foregroundStyle(tint)
            .padding(.horizontal, controlSize == .mini ? 4 : 9)
            .padding(.vertical, sizing.verticalPadding)
            .frame(minHeight: sizing.minimumHeight)
            .background {
                PasketShape.control
                    .fill(tint.opacity(backgroundOpacity))
            }
            .overlay {
                PasketShape.control
                    .strokeBorder(tint.opacity(borderOpacity))
                    .allowsHitTesting(false)
            }
            .contentShape(PasketShape.control)
            .opacity(isEnabled ? 1 : 0.35)
            .onHover { isHovered = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isInteracting)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

private struct PasketPickerLabel<Label: View>: View {
    let isExpanded: Bool
    @ViewBuilder var label: () -> Label
    @Environment(\.pasketReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 8) {
            label()
            Image(systemName: "chevron.down")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .rotationEffect(.degrees(isExpanded ? 180 : 0))
                .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: isExpanded)
                .frame(width: 10)
                .accessibilityHidden(true)
        }
        .font(.system(size: 13, weight: .medium))
        .monospacedDigit()
        .padding(.horizontal, 5)
        .frame(minHeight: PasketPickerLayout.minimumLabelHeight)
    }
}

struct PasketPicker<Selection: Hashable>: View {
    let title: String
    @Binding var selection: Selection
    @Binding var isPresented: Bool
    let options: [Selection]
    var valueAlignment: Alignment = .leading
    var optionTitle: (Selection) -> String
    @FocusState private var isFocused: Bool
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            PasketPickerLabel(isExpanded: isPresented) {
                ZStack(alignment: valueAlignment) {
                    // Reserve the longest option's width so selection never shifts the layout.
                    ForEach(options, id: \.self) { option in
                        Text(optionTitle(option)).hidden().accessibilityHidden(true)
                    }
                    Text(optionTitle(selection))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .buttonStyle(PasketButtonStyle(isActive: isPresented))
        .fixedSize()
        .focused($isFocused)
        .accessibilityLabel(title)
        .accessibilityValue(optionTitle(selection))
        .accessibilityHint(isPresented ? "Hide options" : "Show options")
        .onKeyPress(.downArrow) {
            guard isEnabled else { return .ignored }
            isPresented = true
            return .handled
        }
        .onChange(of: isPresented) { _, presented in
            if !presented { isFocused = true }
        }
        .onChange(of: isEnabled) { _, enabled in
            if !enabled { isPresented = false }
        }
        .background {
            WindowKeyStateObserver { isKey in
                if !isKey { isPresented = false }
            }
        }
        .anchorPreference(key: PasketPickerPresentationKey.self, value: .bounds) { bounds in
            guard isPresented else { return nil }
            return PasketPickerPresentation(bounds: bounds,
                                             optionCount: options.count,
                                             dismiss: { isPresented = false }) { size, opensUpward in
                AnyView(PasketPickerMenu(title: title, selection: selection, options: options,
                                         optionTitle: optionTitle, valueAlignment: valueAlignment,
                                         width: size.width, controlHeight: size.height,
                                         opensUpward: opensUpward, onSelect: { option in
                    selection = option
                    isPresented = false
                }, onDismiss: { isPresented = false }))
            }
        }
    }
}

private struct PasketPickerPresentation {
    let bounds: Anchor<CGRect>
    let optionCount: Int
    var dismiss: () -> Void
    var menu: (CGSize, Bool) -> AnyView
}

private struct PasketPickerPresentationKey: PreferenceKey {
    static var defaultValue: PasketPickerPresentation? { nil }

    static func reduce(value: inout PasketPickerPresentation?, nextValue: () -> PasketPickerPresentation?) {
        value = nextValue() ?? value
    }
}

// Present above the scroll content so dropdowns share the history menu's surface without clipping.
struct PasketPickerOverlay: ViewModifier {
    func body(content: Content) -> some View {
        content.overlayPreferenceValue(PasketPickerPresentationKey.self) { presentation in
            if let presentation {
                GeometryReader { geometry in
                    let bounds = geometry[presentation.bounds]
                    let inset = PasketShape.menuInset
                    let menuHeight = PasketPickerLayout.optionsHeight(optionCount: presentation.optionCount,
                                                                      controlHeight: bounds.height) + inset * 2
                    let below = bounds.maxY + PasketPickerLayout.triggerGap
                    let above = bounds.minY - menuHeight - PasketPickerLayout.triggerGap
                    let opensUpward = below + menuHeight > geometry.size.height - inset
                    let y = opensUpward ? above : below
                    let menuWidth = bounds.width + inset * 2
                    ZStack(alignment: .topLeading) {
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture(perform: presentation.dismiss)
                            .accessibilityHidden(true)
                        presentation.menu(bounds.size, opensUpward)
                            .offset(x: max(inset, min(bounds.minX - inset, geometry.size.width - menuWidth - inset)),
                                    y: max(inset, y))
                    }
                }
            }
        }
    }
}

struct PasketCloseButton: View {
    let title: String
    let help: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 12, weight: .medium))
                .pasketButtonIcon()
        }
        .buttonStyle(PasketButtonStyle())
        .help(help)
        .accessibilityLabel(title)
    }
}

struct PasketSurface: ViewModifier {
    var cornerRadius = PasketShape.panelRadius
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pasketAppearance) private var appearance

    func body(content: Content) -> some View {
        content
            .background {
                if appearance == .classic {
                    VisualEffectBackground()
                        .overlay(Color.white.opacity(colorScheme == .dark ? 0.025 : 0.12))
                }
            }
            .glassEffect(appearance == .liquidGlass ? .regular : .identity,
                         in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                if appearance == .classic {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(.white.opacity(colorScheme == .dark ? 0.18 : 0.6), lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
    }
}

private struct VisualEffectBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

#Preview {
    let appearance = AppearancePreferences()
    ContentView(store: ClipboardStore(), shortcuts: GlobalShortcutManager(),
                pasteController: ClipboardPasteController(), onDismiss: {},
                onPasteCopiedItem: { _ in }, onOpenSettings: {}, appearance: appearance)
        .frame(width: appearance.timelineWidth, height: TimelineFrames.height)
}
