import AppKit
import Carbon
import SwiftUI

struct ShortcutSettingsView: View {
    @Bindable var shortcuts: GlobalShortcutManager
    @Bindable var store: ClipboardStore
    @Bindable var dockIcon: DockIconPreferences
    @Bindable var accentColor: AccentColorPreferences
    @Bindable var appearance: AppearancePreferences
    @Bindable var loginItem: LoginItemPreferences
    @Bindable var imageSavePreferences: ClipboardImageSavePreferences
    var onChooseImageSaveFolder: () -> Void = {}
    var onChooseExcludedApps: () -> Void = {}
    var onClose: () -> Void = {}
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.pasketReduceMotion) private var reduceMotion
    @State private var navigation = SettingsNavigation()
    @State private var searchFocused = false
    @State private var highlightedResult: SettingsItem?
    @State private var presentedPicker: SettingsPicker?
    @State private var showsDiscardConfirmation = false
    #if PASKET_DIRECT
    @State private var showsUpdates = false
    #endif

    // Keep edits and deletion confirmations alive when a search hides the corresponding rows.
    @State private var keymapDraft: HistoryKeymap?
    @State private var recordingKey: HistoryCommand?
    @State private var keymapFeedback: KeymapFeedback?
    @State private var draft = HistoryRetentionDraft(.default)
    @State private var focusedField: SettingsItem?
    @State private var deviceNameDraft: String?
    @State private var confirmation: ClipboardRetentionPlan?
    @State private var impactChanged = false

    private enum SettingsPicker: Equatable {
        case typeFilter, textSeparator, appearance, motion, sourceApp, sourceDevice
    }

    private enum KeymapFeedback {
        case swapped(HistoryCommand, HistoryCommand)
        case error(String)
    }

    var body: some View {
        let results = navigation.results(
            excludedApps: store.captureFilters.excludedApps,
            folderName: navigation.isSearching ? imageSavePreferences.directoryURL?.lastPathComponent : nil,
            deviceName: store.syncPreferences.isEnabled ? store.syncPreferences.displayName : nil
        )
        let showsImageSearch = results.sections.contains { $0.id == .imageSearch }
        VStack(spacing: 0) {
            header
            HStack(spacing: 0) {
                sidebar(results)
                Divider().opacity(0.5)
                settingsContent(results)
            }
            footer(results)
        }
        .frame(width: 600, height: 520)
        .modifier(PasketSurface())
        .modifier(PasketPickerOverlay())
        .onAppear { loginItem.refresh() }
        .task(id: showsImageSearch) {
            if showsImageSearch { await store.refreshImageOCRStatus() }
        }
        .task(id: highlightedResult) {
            guard !navigation.isSearching, highlightedResult != nil else { return }
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { highlightedResult = nil }
        }
        .onChange(of: store.isLoading, initial: true) {
            if !store.isLoading { draft = HistoryRetentionDraft(store.retentionSettings) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            loginItem.refresh()
        }
        .background {
            SettingsFocusDismissal {
                focusedField = nil
                searchFocused = false
            }
        }
        .onWindowEscape(enabled: !shortcuts.isRecording && recordingKey == nil && !showsDiscardConfirmation) {
            if presentedPicker != nil { presentedPicker = nil }
            else if navigation.query != nil { exitSearch() }
            else { requestClose() }
        }
        .background {
            ShortcutEventMonitor { handleKey($0, results: results) }
        }
        .onKeyPress(.upArrow) { moveCategory(-1, results: results) }
        .onKeyPress(.downArrow) { moveCategory(1, results: results) }
        .onDisappear { saveDeviceName() }
        .onChange(of: focusedField) { previous, _ in
            if previous == .sync { saveDeviceName() }
            if focusedField != nil { searchFocused = false }
        }
        .onChange(of: searchFocused) {
            if searchFocused {
                focusedField = nil
            } else if navigation.query != nil {
                highlightedResult = nil
                if !navigation.isSearching { navigation.search(nil) }
            }
        }
        .alert("Discard changes to \(pendingEdits)?", isPresented: $showsDiscardConfirmation) {
            Button("Cancel", role: .cancel) {}
            Button("Discard", role: .destructive, action: onClose)
        } message: {
            Text("Your saved settings will stay in effect.")
        }
        .sheet(isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } })) {
            if let plan = confirmation {
                confirmationSheet(plan)
                    .presentationBackground(.clear)
            }
        }
        .sheet(isPresented: Binding(
            get: { shortcuts.isRecording },
            set: { if !$0 { shortcuts.cancelRecording() } }
        )) {
            ShortcutRecordingView(shortcuts: shortcuts)
                .presentationBackground(.clear)
        }
        #if PASKET_DIRECT
        .sheet(isPresented: $showsUpdates) {
            UpdateSettingsView(updates: .shared)
                .presentationBackground(.clear)
        }
        #endif
    }

    private var hasLimitEdits: Bool {
        !store.isLoading && draft.settings != store.retentionSettings
    }

    private var pendingEdits: String {
        if keymapDraft == nil { return "history limits" }
        return hasLimitEdits ? "history limits and Vim keymaps" : "Vim keymaps"
    }

    private func requestClose() {
        stopKeyRecording()
        saveDeviceName()
        if hasLimitEdits || keymapDraft != nil {
            showsDiscardConfirmation = true
        } else {
            onClose()
        }
    }

    private var header: some View {
        PasketWindowHeader(icon: .symbol("gearshape"), title: "Settings",
                           dragIdentifier: "settingsWindowDragArea", closeLabel: "Close settings", onClose: requestClose) {
            ZStack(alignment: .trailing) {
                if navigation.query == nil {
                    Button(action: openSearch) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 14, weight: .medium))
                            .pasketButtonIcon()
                    }
                    .buttonStyle(PasketButtonStyle())
                    .accessibilityLabel("Search settings")
                    .accessibilityIdentifier("openSettingsSearch")
                    .help("Search settings (⌘F)")
                } else {
                    searchField
                        .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .trailing)))
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: navigation.query != nil)
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13))
                .foregroundStyle(searchFocused ? Color.accentColor : .secondary)
                .accessibilityHidden(true)
            SettingsTextField(text: Binding(
                get: { navigation.query ?? "" },
                set: { text in
                    guard navigation.query != nil, text != navigation.query else { return }
                    highlightedResult = nil
                    presentedPicker = nil
                    navigation.search(text)
                }
            ), isFocused: $searchFocused, label: "Search settings", placeholder: "Search settings…")
            .accessibilityIdentifier("settingsSearch")
            if navigation.query?.isEmpty == false {
                Button {
                    highlightedResult = nil
                    navigation.search("")
                    searchFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).pasketButtonIcon()
                }
                .buttonStyle(PasketButtonStyle())
                .controlSize(.small)
                .accessibilityLabel("Clear search")
                .accessibilityIdentifier("clearSettingsSearch")
            }
        }
        .padding(.leading, 9)
        .padding(.trailing, navigation.query?.isEmpty == true ? 9 : 0)
        .frame(width: 226, height: 28)
        .background(PasketShape.control.fill(.primary.opacity(0.05)))
        .overlay {
            PasketShape.control.strokeBorder(searchFocused ? Color.accentColor.opacity(0.6) : Color.primary.opacity(0.1))
                .allowsHitTesting(false)
        }
        .padding(.trailing, 4)
    }

    private func openSearch() {
        presentedPicker = nil
        focusedField = nil
        if navigation.query == nil { navigation.search("") }
        searchFocused = true
    }

    private func exitSearch() {
        searchFocused = false
        focusedField = nil
        highlightedResult = nil
        navigation.search(nil)
    }

    private func handleKey(_ event: NSEvent, results: SettingsNavigation.Results) -> Bool {
        guard !shortcuts.isRecording, !showsDiscardConfirmation else { return false }
        if let recordingKey {
            guard !event.isARepeat else { return true }
            if event.keyCode == kVK_Escape { stopKeyRecording() }
            else { assign(HistoryKeymap.key(for: event) ?? "", to: recordingKey) }
            return true
        }
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let editor = event.window?.firstResponder as? NSTextView
        if editor?.hasMarkedText() == true { return false }
        if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "f" {
            if searchFocused { editor?.selectAll(nil) }
            else { openSearch() }
            return true
        }
        guard flags.isEmpty else { return false }
        guard presentedPicker == nil, focusedField == nil else { return false }
        if searchFocused, event.keyCode == kVK_Return, let item = highlightedResult ?? results.items.first,
           navigation.isSearching {
            // Reveal the full group when the user wants to see a match in context.
            if let group = results.sections.first(where: { $0.items.contains(item) }) {
                exitSearch()
                navigation.select(group.id.category)
                highlightedResult = item
            }
            return true
        }
        guard event.keyCode == kVK_UpArrow || event.keyCode == kVK_DownArrow else { return false }
        let step = event.keyCode == kVK_DownArrow ? 1 : -1
        if searchFocused && navigation.isSearching {
            let items = results.items
            guard !items.isEmpty else { return true }
            let index = highlightedResult.flatMap { items.firstIndex(of: $0) } ?? (step == 1 ? -1 : 0)
            highlightedResult = items[(index + step + items.count) % items.count]
            return true
        }
        // A focused SwiftUI control gets first refusal (Down opens a picker).
        // Handle the unfocused window and the native search editor here.
        guard searchFocused || !(event.window?.firstResponder is NSView) else { return false }
        return moveCategory(step, results: results) == .handled
    }

    private func moveCategory(_ step: Int, results: SettingsNavigation.Results) -> KeyPress.Result {
        guard presentedPicker == nil, focusedField == nil, !shortcuts.isRecording else { return .ignored }
        let choices: [SettingsCategory?] = navigation.isSearching
            ? [nil] + SettingsCategory.allCases.filter { results.counts[$0] != nil }
            : SettingsCategory.allCases
        let index = choices.firstIndex(of: results.selected) ?? 0
        select(choices[(index + step + choices.count) % choices.count])
        return .handled
    }

    private func select(_ category: SettingsCategory?) {
        focusedField = nil
        searchFocused = false
        highlightedResult = nil
        presentedPicker = nil
        navigation.select(category)
    }

    private func sidebar(_ results: SettingsNavigation.Results) -> some View {
        VStack(spacing: 3) {
            if navigation.isSearching {
                categoryButton(nil, selected: results.selected == nil, count: results.total)
                Divider().opacity(0.5).padding(.horizontal, 9).padding(.vertical, 3)
            }
            ForEach(SettingsCategory.allCases, id: \.self) { category in
                categoryButton(category, selected: results.selected == category,
                               count: navigation.isSearching ? results.counts[category, default: 0] : nil)
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .frame(width: 160)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Settings categories")
    }

    private func categoryButton(_ category: SettingsCategory?, selected: Bool, count: Int?) -> some View {
        let title = category?.rawValue ?? "All Results"
        let unsaved = (category == .history && hasLimitChanges) || (category == .shortcuts && keymapDraft != nil)
        return Button { select(category) } label: {
            HStack(spacing: 8) {
                Image(systemName: category?.symbol ?? "list.bullet")
                    .font(.system(size: 14))
                    .frame(width: 16)
                    .foregroundStyle(selected ? Color.accentColor : .secondary)
                Text(title).font(.system(size: 13, weight: selected ? .medium : .regular))
                    .lineLimit(1)
                Spacer(minLength: 0)
                if unsaved {
                    Circle().fill(.orange).frame(width: 6, height: 6)
                }
                if let count {
                    Text(count.formatted()).font(.system(size: 11)).monospacedDigit()
                        .foregroundStyle(selected ? Color.accentColor : .secondary)
                }
            }
            .frame(minHeight: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(PasketButtonStyle(isActive: selected))
        .disabled(category != nil && count == 0)
        .accessibilityLabel(title)
        .accessibilityValue([count.map { "\($0) matches" }, unsaved ? "Unsaved changes" : nil]
            .compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .accessibilityIdentifier("settingsCategory\(category?.rawValue ?? "All")")
    }

    private func settingsContent(_ results: SettingsNavigation.Results) -> some View {
        SettingsScrollView(category: navigation.category, terms: navigation.terms, scope: results.selected,
                           highlighted: highlightedResult, expandedGroup: shortcuts.vimModeEnabled ? .navigation : nil) {
            VStack(alignment: .leading, spacing: navigation.isSearching ? 12 : 24) {
                ForEach(results.sections) { section in
                    settingsSection(section, showCategory: results.selected == nil)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if results.sections.isEmpty {
                ContentUnavailableView("No settings found", systemImage: "magnifyingglass",
                                       description: Text("Try a different search term."))
            }
        }
        .controlSize(.small)
        .environment(\.settingsSearchTerms, navigation.terms)
    }

    private func settingsSection(_ section: SettingsNavigation.Section, showCategory: Bool) -> some View {
        let group = section.id
        return VStack(alignment: .leading, spacing: 0) {
            SettingsSectionHeader(title: group.rawValue, category: showCategory ? group.category : nil,
                                  unsavedIdentifier: unsavedIdentifier(for: group))
                .padding(.bottom, 6)

            if group == .limits, store.needsRetentionReview {
                Label("Review and apply your history limits to enable automatic cleanup. Existing history has been kept.",
                      systemImage: "info.circle")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(section.items, id: \.self) { item in
                if item != section.items.first {
                    Divider().opacity(0.35)
                        .padding(.leading, group == .panel ? 38 : group == .shortcuts ? 28 : 0)
                }
                settingRow(item)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, group == .shortcuts ? 9 : 10)
                    .background {
                        if highlightedResult == item {
                            PasketShape.control.fill(Color.accentColor.opacity(0.08))
                                .padding(.horizontal, -8)
                        }
                    }
                    .disabled((group == .limits && limitsDisabled) || (group == .imageSearch && imageSearchDisabled))
                    .id(item)
            }
            sectionNotes(group)
        }
    }

    private func unsavedIdentifier(for group: SettingsGroup) -> String? {
        if group == .limits && hasLimitChanges { return "historyLimitsUnsaved" }
        if group == .navigation && keymapDraft != nil { return "historyKeymapsUnsaved" }
        return nil
    }

    @ViewBuilder
    private func sectionNotes(_ group: SettingsGroup) -> some View {
        switch group {
        case .shortcuts:
            if let error = shortcuts.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("shortcutSettingsError")
            }
        case .navigation:
            if shortcuts.vimModeEnabled {
                historyKeymaps
                    .padding(.top, 12)
            } else {
                panelControls.padding(.top, 10)
            }
        case .limits:
            limitNotes
        case .imageSearch:
            if let error = store.imageOCRError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("imageTextSearchError")
            }
        default: EmptyView()
        }
    }

    @ViewBuilder
    private func settingRow(_ item: SettingsItem) -> some View {
        switch item {
        case .login, .sync, .preview, .filter, .textSeparator, .folder:
            generalRow(item)
        #if PASKET_DIRECT
        case .updates:
            SettingsControlRow(title: item.rawValue, detail: "Automatic checks, installation and test updates.") {
                updatesButton
            }
        #endif
        case .showHistory:
            shortcutRow(.showHistory, description: "Global · Opens Timeline",
                        icon: Image(nsImage: PasketMenuIcon.image))
        case .openSettings:
            shortcutRow(.openSettings, description: "History panel only", icon: Image(systemName: "gearshape"))
        case .pin:
            shortcutRow(.pin, description: "Keep selected items on screen", icon: Image(systemName: "pin"))
        case .delete:
            shortcutRow(.deleteSelectedItem, description: "History panel only · Optional", icon: Image(systemName: "trash"))
        case .pasteNext:
            shortcutRow(.pasteNext, description: "Paste one queued item · Optional", icon: Image(systemName: "text.insert"))
        case .vim: vimRow
        case .days, .items, .textCharacters, .text, .images, .recycle:
            retentionRow(item)
        case .ocr, .index: imageSearchRow(item)
        case .mask, .skip, .excludedApps: privacyRow(item)
        case .style, .motion, .sourceApp, .sourceDevice, .accent, .showInDock, .dockColor: appearanceRow(item)
        }
    }

    private func footer(_ results: SettingsNavigation.Results) -> some View {
        let shortcutsOnly = results.sections.allSatisfy { $0.id.category == .shortcuts }
        let hasKeymapStatus = recordingKey != nil || keymapFeedback != nil
        let showsKeymapActions = shortcuts.vimModeEnabled && results.items.contains(.vim)
            && (shortcutsOnly || keymapDraft != nil || hasKeymapStatus)
        let showsLimits = results.showsLimits && (!navigation.isSearching || hasLimitChanges)
        return HStack(spacing: 10) {
            if showsKeymapActions && hasKeymapStatus {
                keymapStatus
                    .fixedSize(horizontal: false, vertical: true)
            } else if navigation.isSearching {
                let count = results.items.count
                Text(count == 1 ? "1 setting" : "\(count) settings").monospacedDigit()
                    .accessibilityIdentifier("settingsResultCount")
            } else {
                Text("Pasket \(AppVersion.current.displayString)")
                    .accessibilityLabel("Pasket version \(AppVersion.current.displayString)")
                    .accessibilityIdentifier("settingsAppVersion")
            }
            Spacer()
            if showsKeymapActions {
                keymapActions(showReset: shortcutsOnly)
                    .fixedSize()
            }
            if showsLimits {
                limitActions
            } else if navigation.isSearching && recordingKey == nil {
                Button(action: exitSearch) {
                    HStack(spacing: 6) {
                        ShortcutKeycap(key: "esc")
                        Text("Exit search")
                    }
                }
                .buttonStyle(PasketButtonStyle())
            } else if !showsKeymapActions && navigation.category == .shortcuts {
                Text("Shortcuts save only after confirmation.")
            } else if !showsKeymapActions {
                Text("↑ ↓  Navigate").font(.system(size: 11))
                #if PASKET_DIRECT
                updatesButton
                #endif
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
        .controlSize(.small)
        .frame(height: 46)
        .padding(.horizontal, 18)
    }

    #if PASKET_DIRECT
    private var updatesButton: some View {
        Button { showsUpdates = true } label: {
            Label("Updates…", systemImage: "arrow.triangle.2.circlepath")
        }
        .buttonStyle(PasketButtonStyle())
        .accessibilityIdentifier("openUpdateSettings")
    }
    #endif

    private func generalRow(_ item: SettingsItem) -> some View {
        @Bindable var pastePreferences = store.pastePreferences
        let symbol = switch item {
        case .login: "power"
        case .sync: "icloud"
        case .preview: "rectangle.split.2x1"
        case .filter: "line.3.horizontal.decrease"
        case .textSeparator: "text.alignleft"
        default: "folder"
        }
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .frame(width: 28, height: 28)
                .background(.primary.opacity(0.05), in: PasketShape.control)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 12) {
                switch item {
                case .login:
                    SettingsToggleRow(
                        title: item.rawValue,
                        detail: "Open Pasket automatically when you log in.",
                        isOn: Binding(
                            get: { loginItem.isEnabled },
                            set: { loginItem.setEnabled($0) }
                        ),
                        accessibilityIdentifier: "startAtLogin"
                    )
                    if loginItem.requiresApproval {
                        Text("Allow Pasket in System Settings to enable Start at Login.")
                            .font(.system(size: 12))
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Open System Settings…") { loginItem.openSystemSettings() }
                            .buttonStyle(PasketButtonStyle())
                    }
                    if let error = loginItem.errorMessage {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .font(.system(size: 12))
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("startAtLoginError")
                    }
                case .sync:
                    syncControls
                case .preview:
                    SettingsToggleRow(
                        title: item.rawValue,
                        detail: "Show a separate preview window when Timeline opens.",
                        isOn: $appearance.keepTimelinePreviewOpen,
                        accessibilityIdentifier: "keepTimelinePreviewOpen"
                    )
                case .filter:
                    let detail = store.filterPreferences.memory.explanation
                    SettingsControlRow(title: item.rawValue, detail: "\(detail) Search text clears each time you open history.") {
                        PasketPicker(title: item.rawValue, selection: Binding<ClipboardFilterMemory>(
                            get: { store.filterPreferences.memory },
                            set: { store.filterPreferences.select($0) }
                        ), isPresented: pickerPresentation(.typeFilter), options: ClipboardFilterMemory.allCases) { memory in
                            memory.title
                        }
                        .accessibilityIdentifier("clipboardFilterMemory")
                    }
                case .textSeparator:
                    SettingsControlRow(title: item.rawValue, detail: "Applies only to text, links, and emails in Paste Together.") {
                        PasketPicker(title: item.rawValue, selection: $pastePreferences.separator,
                                     isPresented: pickerPresentation(.textSeparator),
                                     options: ClipboardTextSeparator.allCases) { $0.title }
                            .accessibilityIdentifier("clipboardTextSeparator")
                    }
                case .folder:
                    imageSaveFolderRow
                default: EmptyView()
                }
            }
        }
    }

    private func saveDeviceName() {
        guard let deviceNameDraft else { return }
        store.syncPreferences.setCustomDeviceName(deviceNameDraft)
        self.deviceNameDraft = nil
    }

    @ViewBuilder
    private var syncControls: some View {
        let sync = store.syncPreferences
        let passwordDetail = store.captureFilters.skipPasswords
            ? "Skip Passwords is on. This Mac skips confidential text and detected passwords in both directions."
            : "Skip Passwords is off. Confidential text and detected passwords sync in full, even when masked."
        SettingsToggleRow(
            title: SettingsItem.sync.rawValue,
            detail: "Sync new text, links, email addresses, and images across Macs using the same Apple Account. \(passwordDetail)",
            isOn: Binding(get: { sync.isEnabled }, set: sync.setEnabled),
            accessibilityIdentifier: "iCloudSync"
        )
        if sync.isEnabled {
            if store.isPaused {
                Text("Sync resumes when you resume collection.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else if let error = store.syncError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("iCloudSyncError")
                Button("Retry") { Task { await store.syncNow() } }
                    .buttonStyle(PasketButtonStyle())
                    .accessibilityIdentifier("retrySync")
            }
            Divider().opacity(0.35)
            SettingsControlRow(title: "Device Name",
                               detail: "Other Macs show this name on new and past copies. Clear it to use this Mac’s computer name.") {
                SettingsTextField(text: Binding(
                    get: { deviceNameDraft ?? sync.customDeviceName },
                    set: { deviceNameDraft = $0 }
                ), isFocused: fieldFocus(.sync), label: "Device Name",
                   placeholder: sync.systemDeviceName)
                    .accessibilityIdentifier("iCloudSyncDeviceName")
                    .settingsInput(isFocused: focusedField == .sync) { focusedField = .sync }
            }
            Text("Synced copies appear in history and leave your clipboard unchanged. Pasket skips copies marked as coming from Universal Clipboard.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var imageSaveFolderRow: some View {
        let hasFolder = imageSavePreferences.hasSavedDirectory
        let detail: String
        if let directory = imageSavePreferences.directoryURL {
            detail = "Save Image opens in \(directory.lastPathComponent)."
        } else if hasFolder {
            detail = "The saved folder is unavailable. Choose where Save Image opens."
        } else {
            detail = "Choose where Save Image opens."
        }
        return SettingsControlRow(title: SettingsItem.folder.rawValue, detail: detail) {
            HStack(spacing: 6) {
                if hasFolder {
                    Button("Clear", action: imageSavePreferences.clearDirectory)
                        .accessibilityLabel("Clear default image save folder")
                        .accessibilityIdentifier("clearImageSaveFolder")
                }
                Button(action: onChooseImageSaveFolder) {
                    Label(hasFolder ? "Change…" : "Choose Folder…", systemImage: "folder")
                }
                .buttonStyle(PasketButtonStyle(hasBackground: true))
                .accessibilityLabel("Choose default image save folder")
                .accessibilityIdentifier("chooseImageSaveFolder")
            }
            .buttonStyle(PasketButtonStyle())
        }
    }

    private func pickerPresentation(_ picker: SettingsPicker) -> Binding<Bool> {
        Binding(
            get: { presentedPicker == picker },
            set: { isPresented in
                if isPresented { presentedPicker = picker }
                else if presentedPicker == picker { presentedPicker = nil }
            }
        )
    }

    private func privacyRow(_ item: SettingsItem) -> some View {
        @Bindable var filters = store.captureFilters
        return VStack(alignment: .leading, spacing: 12) {
            switch item {
            case .mask:
                SettingsToggleRow(
                    title: item.rawValue,
                    detail: "Show passwords as abc***xyz in history, pins, and the paste queue. Masking only changes what you see. Pasting and iCloud sync use the original text.",
                    isOn: $filters.maskPasswords,
                    accessibilityIdentifier: "maskPasswords"
                )
            case .skip:
                SettingsToggleRow(
                    title: item.rawValue,
                    detail: "Skip new confidential text and detected passwords when collecting, sending, or receiving copies. Existing entries stay in history and iCloud.",
                    isOn: $filters.skipPasswords,
                    accessibilityIdentifier: "skipLikelyPasswords"
                )
                Text("Pasket looks for 8–128 characters with no spaces, mixed case, a number, and a symbol. It can miss passwords or flag other text.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            case .excludedApps:
                SettingsControlRow(
                    title: item.rawValue,
                    warning: "Pasket may still save items copied by excluded apps in the background. If you switch apps quickly, it may skip items from other apps. Choose Pause Collection before copying sensitive content."
                ) {
                    Button("Add Apps…", action: onChooseExcludedApps)
                        .buttonStyle(PasketButtonStyle())
                        .accessibilityIdentifier("addExcludedApps")
                }
                ForEach(filters.excludedApps) { app in
                    HStack(spacing: 12) {
                        SettingsLabel(title: app.name, detail: app.bundleIdentifier)
                        Spacer(minLength: 12)
                        Button("Remove") { filters.remove(app) }
                            .buttonStyle(PasketButtonStyle())
                            .accessibilityLabel("Remove \(app.name) from excluded apps")
                            .accessibilityIdentifier("removeExcludedApp.\(app.id)")
                    }
                }
            default: EmptyView()
            }
        }
    }

    @ViewBuilder
    private func appearanceRow(_ item: SettingsItem) -> some View {
        switch item {
        case .style:
            SettingsControlRow(title: item.rawValue, detail: appearance.appearance.explanation) {
                PasketPicker(title: "Appearance", selection: Binding<AppearanceOption>(
                    get: { appearance.appearance },
                    set: { appearance.select($0) }
                ), isPresented: pickerPresentation(.appearance), options: AppearanceOption.allCases) { option in
                    option.title
                }
                .accessibilityIdentifier("appearanceStyle")
            }
        case .motion:
            SettingsControlRow(title: item.rawValue,
                               detail: appearance.motion.explanation(systemReduceMotion: systemReduceMotion)) {
                PasketPicker(title: "Motion", selection: Binding(
                    get: { appearance.motion },
                    set: { appearance.selectMotion($0) }
                ), isPresented: pickerPresentation(.motion), options: MotionOption.allCases) { option in
                    option.title
                }
                .accessibilityIdentifier("appearanceMotion")
            }
        case .sourceApp, .sourceDevice:
            let isApp = item == .sourceApp
            let detail = isApp
                ? "Hover over an icon to see the full source."
                : "Cloud colors help tell Macs apart on synced copies."
            SettingsControlRow(title: item.rawValue, detail: detail) {
                PasketPicker(title: item.rawValue,
                             selection: isApp ? $appearance.sourceAppStyle : $appearance.sourceDeviceStyle,
                             isPresented: pickerPresentation(isApp ? .sourceApp : .sourceDevice),
                             options: HistorySourceStyle.allCases) { $0.title }
                    .accessibilityIdentifier(isApp ? "historySourceAppStyle" : "historySourceDeviceStyle")
            }
        case .accent:
            accentColors
        case .showInDock:
            SettingsToggleRow(
                title: item.rawValue,
                detail: "Show Pasket in the Dock, even when Settings is closed. Changes take effect immediately.",
                isOn: Binding(
                    get: { dockIcon.showInDock },
                    set: { dockIcon.setShowInDock($0) }
                ),
                accessibilityIdentifier: "showInDock"
            )
        case .dockColor:
            dockColors
        default: EmptyView()
        }
    }

    private var accentColors: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Color")
                    .font(.system(size: 13, weight: .medium))
                Spacer()
                Text(accentColor.color.title)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 0) {
                ForEach(AccentColorOption.allCases) { color in
                    Button { accentColor.select(color) } label: {
                        Circle()
                            .fill(color.tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(
                                AngularGradient(colors: [.blue, .purple, .pink, .red, .orange, .yellow, .green, .blue],
                                                center: .center)
                            ))
                            .frame(width: 24, height: 24)
                            .overlay {
                                Circle().strokeBorder(.primary.opacity(0.12))
                            }
                            .padding(5)
                            .overlay {
                                Circle().strokeBorder(accentColor.color == color ? Color.primary : .clear,
                                                      lineWidth: 2)
                            }
                            .contentShape(Circle())
                    }
                    .buttonStyle(AccentColorSwatchButtonStyle(isSelected: accentColor.color == color))
                    .help(color == .system ? "Follow the macOS accent color" : "Use \(color.title) accent color")
                    .accessibilityLabel("\(color.title) accent color")
                    .accessibilityAddTraits(accentColor.color == color ? [.isSelected] : [])
                    .accessibilityIdentifier("accentColor\(color.rawValue.capitalized)")
                    if color != AccentColorOption.allCases.last {
                        Spacer(minLength: 4)
                    }
                }
            }
            Text("Used for selections, buttons, and the collection indicator. System follows your macOS accent color.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var dockColors: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Color")
                    .font(.system(size: 13, weight: .medium))
                Spacer()
                Text(dockIcon.color.title)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(DockIconColor.allCases) { color in
                    Button { dockIcon.select(color) } label: {
                        VStack(spacing: 6) {
                            Image(color.assetName)
                                .resizable()
                                .interpolation(.high)
                                .scaledToFit()
                                .frame(width: 64, height: 64)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 4)
                                .overlay {
                                    PasketShape.control
                                        .strokeBorder(dockIcon.color == color ? Color.accentColor : .clear,
                                                      lineWidth: 2)
                                }
                            Text(color.title)
                                .font(.system(size: 10, weight: dockIcon.color == color ? .medium : .regular))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .foregroundStyle(dockIcon.color == color ? .primary : .secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(DockIconOptionButtonStyle())
                    .help("Use \(color.title) Dock icon")
                    .accessibilityLabel("\(color.title) Dock icon")
                    .accessibilityAddTraits(dockIcon.color == color ? [.isSelected] : [])
                    .accessibilityIdentifier("dockIcon\(color.rawValue.capitalized)")
                }
            }
            Text("The selected color is used when Show in Dock is enabled. The menu bar icon stays monochrome.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var vimRow: some View {
        SettingsToggleRow(
            title: SettingsItem.vim.rawValue,
            detail: vimDetail,
            isOn: $shortcuts.vimModeEnabled,
            accessibilityIdentifier: "historyVimMode"
        )
    }

    private var vimDetail: String {
        if shortcuts.vimModeEnabled {
            return "Click a key to change it. Choosing an assigned key swaps the two actions."
        }
        if keymapDraft != nil { return "Turn on Vim mode to review your unsaved keymaps." }
        return "Open history in Normal mode with numbered rows and keyboard controls."
    }

    private func shortcutRow(_ action: GlobalShortcutManager.RecordingAction, description: String, icon: Image) -> some View {
        let title = action.title
        let shortcut = shortcuts.shortcut(for: action)
        return HStack(spacing: 8) {
            icon
                .resizable()
                .scaledToFit()
                .frame(width: 14, height: 14)
                .foregroundStyle(.secondary)
                .frame(width: 20)
            SettingsLabel(title: title, detail: description)
            Spacer(minLength: 12)
            Button { shortcuts.beginRecording(action) } label: {
                if let shortcut {
                    ShortcutKeycaps(shortcut: shortcut)
                } else {
                    HStack(spacing: 8) {
                        Image(systemName: "plus")
                        Text("Set Shortcut")
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(height: 22)
                }
            }
            .buttonStyle(PasketButtonStyle())
            .fixedSize()
            .help("Record a shortcut for \(title)")
            .accessibilityLabel("Record \(title) shortcut")
            .accessibilityValue(shortcut?.displayName ?? "Not set")
            if let defaultShortcut = action.defaultShortcut {
                Button {
                    shortcuts.beginRecording(action)
                    shortcuts.stageShortcut(defaultShortcut)
                } label: {
                    Image(systemName: "arrow.uturn.backward").pasketButtonIcon()
                }
                .buttonStyle(PasketButtonStyle())
                .disabled(shortcut == defaultShortcut)
                .help("Restore Default (\(defaultShortcut.displayName))")
                .accessibilityLabel("Restore \(title) shortcut to default")
            } else {
                Color.clear
                    .frame(width: 32, height: 26)
                    .accessibilityHidden(true)
            }
        }
    }

    private var panelControls: some View {
        HStack(spacing: 12) {
            panelControl(keys: "↑ ↓", title: "Navigate")
            panelControl(keys: "↩", title: "Paste")
            panelControl(keys: "esc", title: "Dismiss")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 2)
    }

    private func panelControl(keys: String, title: String) -> some View {
        HStack(spacing: 8) {
            ShortcutKeycap(key: keys)
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }

    private var imageSearchDisabled: Bool {
        store.isDebugMode || store.isStorageBlocked || store.isLoading || store.isUpdatingImageOCRSettings
    }

    @ViewBuilder
    private func imageSearchRow(_ item: SettingsItem) -> some View {
        if item == .ocr {
            SettingsToggleRow(
                title: item.rawValue,
                detail: "Recognize text in newly saved images on this Mac. Turning this off clears the image text index.",
                isOn: Binding(
                    get: { store.imageOCRStatus.isEnabled },
                    set: { enabled in Task { await store.setImageOCREnabled(enabled) } }
                ),
                accessibilityIdentifier: "searchTextInImages"
            )
        } else {
            let status = store.imageOCRStatus
            let hasPendingBatch = status.backfillRemaining > 0
            let actionTitle = hasPendingBatch ? (status.isBackfillPaused ? "Resume Indexing" : "Pause Indexing") : "Index Existing Images"
            VStack(alignment: .leading, spacing: 12) {
                SettingsControlRow(title: item.rawValue, detail: backfillDetail(status)) {
                    Button(actionTitle) {
                        Task {
                            if hasPendingBatch {
                                await store.setImageOCRBackfillPaused(!status.isBackfillPaused)
                            } else {
                                await store.startImageOCRBackfill()
                            }
                        }
                    }
                    .buttonStyle(PasketButtonStyle())
                    .disabled(!status.isEnabled || (!hasPendingBatch && status.unindexedCount == 0))
                    .accessibilityIdentifier("existingImageIndexingAction")
                }
                if status.isEnabled, status.backfillTotal > 0 {
                    backfillProgress(status)
                }
            }
        }
    }

    private func backfillDetail(_ status: ClipboardOCRStatus) -> String {
        if !status.isEnabled { return "Turn on image text search to index older images." }
        if status.backfillRemaining > 0 { return "Older images become searchable as they’re processed." }
        let count = status.unindexedCount
        if count == 0 { return "Existing images are up to date." }
        return count == 1 ? "1 older image is ready to index." : "\(count.formatted()) older images are ready to index."
    }

    private func backfillProgress(_ status: ClipboardOCRStatus) -> some View {
        let processed = status.backfillTotal - status.backfillRemaining
        let counts = "\(processed.formatted()) of \(status.backfillTotal.formatted()) processed"
        let detail = status.backfillRemaining == 0 ? "Indexing complete" : (status.isBackfillPaused ? "Paused · \(counts)" : counts)
        return VStack(alignment: .leading, spacing: 4) {
            ProgressView(value: Double(processed), total: Double(status.backfillTotal))
                .accessibilityLabel("Existing image indexing progress")
                .accessibilityValue(detail)
                .accessibilityIdentifier("existingImageIndexingProgress")
            Text(detail)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .accessibilityHidden(true)
        }
    }

    private var limitsDisabled: Bool {
        store.isDebugMode || store.isStorageBlocked || store.isLoading || store.isApplyingRetention
    }

    private var hasLimitChanges: Bool {
        hasLimitEdits || (!store.isLoading && store.needsRetentionReview)
    }

    @ViewBuilder
    private func retentionRow(_ item: SettingsItem) -> some View {
        switch item {
        case .days:
            limitRow(item, detail: "Since the last copy", value: $draft.days, unit: "days")
        case .items:
            limitRow(item, detail: "\(store.totalCount.formatted()) entries stored",
                     value: $draft.items, unit: "entries")
        case .textCharacters:
            let length = ClipboardRetention.defaultMaximumTextCharacters.formatted()
            limitRow(item, detail: "Longer copies are skipped. Default: \(length) characters.",
                     value: $draft.textCharacters, unit: "chars", allowsUnlimited: false)
        case .text:
            limitRow(item, detail: "\(Self.formatBytes(store.textStorageBytes)) used · includes links and email",
                     value: $draft.text, unit: "MiB")
        case .images:
            limitRow(item, detail: "\(Self.formatBytes(store.imageStorageBytes)) used · includes thumbnails",
                     value: $draft.images, unit: "MiB")
        case .recycle:
            SettingsToggleRow(
                title: item.rawValue,
                detail: "Remove unavailable file entries when history closes, at most once every 5 minutes. Original files are kept.",
                isOn: $draft.autoRecycleUnavailableFiles,
                accessibilityIdentifier: "autoRecycleUnavailableFiles"
            )
        default: EmptyView()
        }
    }

    private var limitNotes: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !navigation.isSearching {
                Text("Choose Apply Limits to save. History limits are checked at startup, after writes, every hour, and after waking from sleep. Original files stay untouched.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let settings = draft.settings, settings.maximumItems == nil, settings.maximumTextBytes == nil,
               settings.maximumImageBytes == nil, settings.maximumAgeDays == nil {
                Text("All retention limits are Unlimited. History may continue to grow.")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
            }
            if draft.settings == nil {
                Text("Enter positive whole numbers, or choose Unlimited.")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
            }
            if let error = store.retentionError {
                Text(error)
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var limitActions: some View {
        HStack(spacing: 10) {
            if !navigation.isSearching {
                Button("Restore Defaults") {
                    focusedField = nil
                    draft = HistoryRetentionDraft(.default)
                }
                .buttonStyle(PasketButtonStyle())
            }
            if store.isApplyingRetention { ProgressView().controlSize(.small) }
            Button("Apply Limits") { apply() }
                .buttonStyle(PasketButtonStyle(isProminent: true))
                .disabled(!hasLimitChanges || draft.settings == nil)
                .accessibilityIdentifier("applyHistoryLimits")
        }
        .disabled(limitsDisabled)
    }

    nonisolated private static func formatBytes(_ bytes: Int) -> String {
        let mib = Double(bytes) / Double(ClipboardRetention.mebibyte)
        if bytes > 0, mib < 0.1 { return "\(bytes.formatted()) B" }
        return "\(mib.formatted(.number.precision(.fractionLength(0...1)))) MiB"
    }

    private func fieldFocus(_ field: SettingsItem) -> Binding<Bool> {
        Binding(get: { focusedField == field }, set: { focused in
            if focused { focusedField = field }
            else if focusedField == field { focusedField = nil }
        })
    }

    private func limitRow(_ field: SettingsItem, detail: String, value: Binding<HistoryLimitDraft>,
                          unit: String, allowsUnlimited: Bool = true) -> some View {
        let title = field.rawValue
        let isFocused = focusedField == field
        return HStack(spacing: 8) {
            SettingsLabel(title: title, detail: detail)
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                SettingsTextField(text: value.number, isFocused: fieldFocus(field), label: title)
                Button { focusedField = field } label: {
                    Text(unit)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .frame(width: 38, alignment: .leading)
                        .frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusable(false)
                .accessibilityLabel("Edit \(title.lowercased())")
            }
            .settingsInput(isFocused: isFocused, width: 108) { focusedField = field }
            .opacity(value.wrappedValue.unlimited ? 0.35 : 1)
            .disabled(value.wrappedValue.unlimited)
            HStack {
                if allowsUnlimited {
                    Toggle("Unlimited", isOn: value.unlimited)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 11))
                        .accessibilityLabel("Unlimited \(title.lowercased())")
                        .onChange(of: value.wrappedValue.unlimited) {
                            if focusedField == field { focusedField = nil }
                        }
                }
            }
            .frame(width: 88, alignment: .leading)
        }
    }

    private func confirmationSheet(_ plan: ClipboardRetentionPlan) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Apply history limits?", systemImage: "trash")
                .font(.system(size: 16, weight: .medium))
            if impactChanged {
                Text("History changed while this confirmation was open. Review the updated cleanup before applying.")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
            }
            Text("These settings will delete \(Text(plan.count.formatted()).bold().foregroundStyle(Color.accentColor)) history \(plan.count == 1 ? "entry" : "entries") and free approximately \(Text(Self.formatBytes(plan.estimatedBytes)).bold().foregroundStyle(Color.accentColor)) of storage.")
                .font(.system(size: 14))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("historyCleanupImpact")
            Text("This cannot be undone. Original files and your current clipboard will remain untouched. Space is estimated from saved records and images; database overhead may differ.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let error = store.retentionError {
                Text(error).font(.system(size: 12)).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel") { confirmation = nil }
                    .keyboardShortcut(.cancelAction)
                Button("Apply and Delete", role: .destructive) { apply(confirmed: plan) }
                    .accessibilityIdentifier("confirmHistoryCleanup")
            }
            .buttonStyle(PasketButtonStyle())
            .disabled(store.isApplyingRetention)
        }
        .padding(18)
        .frame(width: 420)
        .modifier(PasketSurface())
        .interactiveDismissDisabled()
    }

    private func apply(confirmed: ClipboardRetentionPlan? = nil) {
        guard let settings = draft.settings else { return }
        focusedField = nil
        Task {
            if let plan = await store.applyRetention(settings, confirmed: confirmed) {
                impactChanged = confirmed != nil
                confirmation = plan
            } else if store.retentionError == nil {
                confirmation = nil
                draft = HistoryRetentionDraft(store.retentionSettings)
            }
        }
    }
}

private extension ShortcutSettingsView {
    var editedKeymap: HistoryKeymap { keymapDraft ?? shortcuts.historyKeymap }

    var historyKeymaps: some View {
        VStack(alignment: .leading, spacing: 24) {
            keymapSection("Navigation", [.insert, .down, .up, .halfPageDown, .halfPageUp, .numbers])
            keymapSection("History", [.filter, .resetFilter, .broaderMatches, .visual, .inspect, .options, .more, .collection, .delete])
            keymapSection("Paste queue and notifications", [.pasteNext, .cancelQueue, .noticeAction, .dismissNotice])
            keymapSection("Menu actions", HistoryCommand.allCases.filter(\.menuOnly))
            SettingsLabel(title: "Fixed keys", detail: "Return pastes from history or confirms a menu choice. Esc goes back. Tab marks a row and Shift-Tab selects recent copies. In Visual mode, extend with h/j/k/l or arrows and copy with y.")
        }
        .buttonStyle(PasketButtonStyle())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Vim keymaps")
        .accessibilityIdentifier("historyVimKeymaps")
        .onDisappear { stopKeyRecording() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            if recordingKey != nil { stopKeyRecording() }
        }
        .onChange(of: searchFocused || focusedField != nil || presentedPicker != nil || shortcuts.isRecording) { _, active in
            if active && recordingKey != nil { stopKeyRecording() }
        }
    }

    func keymapActions(showReset: Bool) -> some View {
        HStack(spacing: 8) {
            if showReset {
                Button("Restore Defaults") {
                    stopKeyRecording()
                    stageKeymap(HistoryKeymap())
                }
                .disabled(editedKeymap.overrides.isEmpty)
                .accessibilityIdentifier("resetHistoryKeymaps")
            }
            Button("Cancel") {
                stopKeyRecording()
                keymapDraft = nil
            }
            .disabled(keymapDraft == nil && recordingKey == nil && keymapFeedback == nil)
            .help("Discard unsaved Vim keymap changes")
            .accessibilityIdentifier("cancelHistoryKeymaps")
            Button("Save Keymaps") {
                guard let keymapDraft else { return }
                shortcuts.saveHistoryKeymap(keymapDraft)
                self.keymapDraft = nil
                stopKeyRecording()
            }
            .buttonStyle(PasketButtonStyle(isProminent: true))
            .keyboardShortcut(searchFocused || focusedField != nil || presentedPicker != nil ? nil : .defaultAction)
            .disabled(recordingKey != nil || keymapDraft == nil)
            .accessibilityIdentifier("saveHistoryKeymaps")
        }
        .buttonStyle(PasketButtonStyle())
    }

    @ViewBuilder var keymapStatus: some View {
        switch keymapFeedback {
        case .error(let error):
            Label(error, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange).accessibilityIdentifier("historyKeymapError")
        case .swapped(let command, let other):
            let message = "Swapped \(command.title) and \(other.title)."
            Label(navigation.isSearching ? "Swapped with \(other.title)." : message, systemImage: "checkmark.circle")
                .accessibilityLabel(message)
                .help(message)
        case nil:
            if let recordingKey {
                Text("Press a key for \(recordingKey.title). Esc cancels recording.")
                    .foregroundStyle(Color.accentColor)
            }
        }
    }

    func keymapSection(_ title: String, _ commands: [HistoryCommand]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsSectionHeader(title: title)
                .padding(.bottom, 6)
            ForEach(commands, id: \.self) { command in
                if command != commands.first { Divider().opacity(0.35) }
                HStack(spacing: 8) {
                    SettingsTitle(title: command.title).font(.system(size: 13, weight: .medium))
                    Spacer(minLength: 12)
                    if command == .numbers {
                        ForEach(["1–9", "⌃1–9"], id: \.self) { keys in
                            Button { assign(keys, to: command) } label: { ShortcutKeycap(key: keys) }
                                .buttonStyle(PasketButtonStyle(isActive: editedKeymap[command] == keys))
                                .accessibilityLabel(keys == "1–9" ? "Number keys" : "Control and number keys")
                                .accessibilityAddTraits(editedKeymap[command] == keys ? .isSelected : [])
                                .accessibilityIdentifier(keys == "1–9" ? "historyRowsPlain" : "historyRowsControl")
                        }
                    } else {
                        recordButton(command)
                    }
                    Button { assign(command.defaultKey, to: command) } label: {
                        Image(systemName: "arrow.uturn.backward").pasketButtonIcon()
                    }
                    .disabled(editedKeymap[command] == command.defaultKey)
                    .help("Restore default (\(command.defaultKey))")
                    .accessibilityLabel("Restore \(command.title) to default")
                    .accessibilityIdentifier("resetHistoryKey.\(command.rawValue)")
                }
                .padding(.vertical, 9)
            }
        }
    }

    func recordButton(_ command: HistoryCommand) -> some View {
        let listening = recordingKey == command
        let key = editedKeymap[command]
        let owner = shortcuts.reservedHistoryKeys(queueActive: true)[key]
        return Button {
            stopKeyRecording()
            if !listening {
                searchFocused = false
                focusedField = nil
                shortcuts.setRecordingHistoryKey(true)
                recordingKey = command
            }
        } label: {
            if listening {
                Text("Press a key…").frame(height: 22)
            } else {
                HStack(spacing: 6) {
                    if owner != nil { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange) }
                    ShortcutKeycap(key: key)
                }
            }
        }
        .buttonStyle(PasketButtonStyle(isActive: listening))
        .help(owner.map { "Also assigned to \($0), which takes priority when active." } ?? "Record a key for \(command.title)")
        .accessibilityLabel("Change \(command.title) key")
        .accessibilityValue(listening ? "Recording" : key)
        .accessibilityIdentifier("historyKey.\(command.rawValue)")
    }

    func assign(_ key: String, to command: HistoryCommand) {
        var map = editedKeymap
        do {
            let swapped = try map.assign(key, to: command, reservedBy: shortcuts.reservedHistoryKeys(queueActive: true))
            stopKeyRecording()
            stageKeymap(map)
            if let swapped { keymapFeedback = .swapped(command, swapped) }
        } catch {
            keymapFeedback = .error(error.localizedDescription)
        }
    }

    func stageKeymap(_ map: HistoryKeymap) {
        keymapDraft = map == shortcuts.historyKeymap ? nil : map
    }

    func stopKeyRecording() {
        shortcuts.setRecordingHistoryKey(false)
        recordingKey = nil
        keymapFeedback = nil
    }
}

// Keep the last reading position in each category independent of temporary search results.
private struct SettingsScrollView<Content: View>: View {
    let category: SettingsCategory
    let terms: [String]
    let scope: SettingsCategory?
    let highlighted: SettingsItem?
    let expandedGroup: SettingsGroup?
    @ViewBuilder var content: () -> Content
    @State private var offsets: [SettingsCategory: CGFloat] = [:]

    var body: some View {
        let offset = terms.isEmpty ? offsets[category, default: 0] : 0
        Page(position: ScrollPosition(y: offset), highlighted: highlighted, expandedGroup: expandedGroup, content: content)
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                max(0, geometry.contentOffset.y + geometry.contentInsets.top)
            } action: { _, offset in
                if terms.isEmpty { offsets[category] = offset }
            }
            .id(scope)
            .id(terms)
    }

    // Initialize the scroll position before the new page's first layout.
    private struct Page: View {
        @State var position: ScrollPosition
        let highlighted: SettingsItem?
        let expandedGroup: SettingsGroup?
        let content: () -> Content

        var body: some View {
            ScrollViewReader { proxy in
                ScrollView { content() }
                    .scrollPosition($position)
                    .onChange(of: highlighted, initial: true) {
                        if let highlighted { proxy.scrollTo(highlighted, anchor: .center) }
                    }
                    .onChange(of: expandedGroup) {
                        if let expandedGroup { proxy.scrollTo(expandedGroup, anchor: .top) }
                    }
            }
        }
    }
}

struct PasketSetupView: View {
    @Bindable var setup: AppSetup
    @Bindable var shortcuts: GlobalShortcutManager
    var onRequestPermission: (SystemAccessController.Permission) -> Void
    var onFinish: () -> Void
    var onRelaunch: () -> Void
    var onResize: (CGFloat) -> Void = { _ in }
    @State private var showsPermissionHelp = false
    @State private var neverAskAgain = false
    @State private var hasRecordedShortcut = false
    @State private var guideContentHeight: CGFloat = 460

    private var showsShortcutGuide: Bool {
        !setup.neverAskForShortcut && (!shortcuts.hasHistoryShortcut || hasRecordedShortcut)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(nsImage: PasketMenuIcon.image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 16, height: 16)
                    .foregroundStyle(.secondary)
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Welcome to Pasket")
                        .font(.system(size: 16, weight: .medium))
                    Text("A little setup, then you're ready.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("Setup")
                    .foregroundStyle(.secondary)
                    .modifier(PasketBadgeStyle())
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .overlay { PasketWindowDragRegion() }
            .help("Drag the header to move setup")
            .accessibilityIdentifier("setupWindowDragArea")
            Divider().opacity(0.5)
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if setup.needsClipboardAccess {
                        permissionContent(for: .clipboard)
                    }
                    if setup.needsPasteAccess {
                        permissionContent(for: .accessibility)
                    }
                    if showsShortcutGuide {
                        shortcutGuidance
                    } else if setup.canContinue {
                        Label("You're ready to use Pasket.", systemImage: "checkmark.circle")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { geometry in
                    geometry.size.height
                } action: { height in
                    guideContentHeight = height
                }
            }
            .frame(height: min(guideContentHeight, 460))
            .scrollDisabled(guideContentHeight <= 460)
            guideFooter
        }
        .frame(width: 560)
        .modifier(PasketSurface())
        .onGeometryChange(for: CGFloat.self) { geometry in
            geometry.size.height
        } action: { height in
            onResize(height)
        }
        .sheet(isPresented: Binding(
            get: { shortcuts.isRecording },
            set: { if !$0 { shortcuts.cancelRecording() } }
        )) {
            ShortcutRecordingView(shortcuts: shortcuts, onSave: {
                hasRecordedShortcut = true
                refresh()
            })
            .presentationBackground(.clear)
        }
        .onAppear { neverAskAgain = setup.neverAskForShortcut }
        .onChange(of: setup.canContinue) {
            if !setup.canContinue, shortcuts.isRecording { shortcuts.cancelRecording() }
        }
        .task {
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(750)) } catch { return }
                refresh()
            }
        }
    }

    private func permissionContent(for permission: SystemAccessController.Permission) -> some View {
        let isClipboardStep = permission == .clipboard
        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(isClipboardStep ? "Keep what you copy" : "Paste back into your apps")
                    .font(.system(size: 18, weight: .medium))
                Text(isClipboardStep
                     ? "Allow clipboard access so Pasket can collect your copied items."
                     : "Allow Accessibility access to paste a history item straight into the app you're using.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 0) {
                permissionInstruction(
                    number: "1",
                    title: isClipboardStep ? "Open clipboard settings" : "Open Accessibility settings",
                    detail: isClipboardStep ? "Privacy & Security → Paste from Other Apps"
                        : "Privacy & Security → Accessibility",
                    actionTitle: "Open System Settings…",
                    action: { onRequestPermission(permission) }
                )
                Divider().opacity(0.35).padding(.leading, 44)
                permissionInstruction(
                    number: "2",
                    title: isClipboardStep ? "Choose Always Allow for Pasket" : "Enable Pasket",
                    detail: isClipboardStep ? "Once access is allowed, setup continues automatically."
                        : "Turn on the switch next to Pasket."
                )
                if !isClipboardStep {
                    Divider().opacity(0.35).padding(.leading, 44)
                    permissionInstruction(
                        number: "3",
                        title: "Reopen Pasket to apply access",
                        detail: "After enabling access, reopen Pasket to continue. Your setup progress is kept.",
                        actionTitle: "Quit & Reopen Pasket",
                        action: onRelaunch
                    )
                }
            }
            .modifier(SettingsCard())
            if isClipboardStep {
                HStack(spacing: 6) {
                    Image(systemName: "circle.dotted")
                    Text("Waiting for access")
                    Spacer()
                    Button("Check Again") { refresh() }
                        .buttonStyle(PasketButtonStyle())
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                DisclosureGroup("Pasket not listed?", isExpanded: $showsPermissionHelp) {
                    Text("Copy some text, then click Open System Settings again. This lets macOS add Pasket to the list.")
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 6)
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .disclosureGroupStyle(.automatic)
            }
        }
    }

    private var shortcutGuidance: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Choose your shortcut")
                    .font(.system(size: 18, weight: .medium))
                Text("Open clipboard history from any app with a combination that feels familiar. You can also use the menu bar without a shortcut.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Image(systemName: "keyboard")
                    .font(.system(size: 16))
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 5) {
                    Text("Show Clipboard History")
                        .font(.system(size: 12, weight: .medium))
                    if let shortcut = shortcuts.shortcut {
                        ShortcutKeycaps(shortcut: shortcut)
                    } else {
                        Text("No shortcut set")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                HStack(spacing: 10) {
                    Button(shortcuts.shortcut == nil ? "Set Shortcut…" : "Change Shortcut…") {
                        shortcuts.beginRecording(.showHistory)
                    }
                    .buttonStyle(PasketButtonStyle(isProminent: shortcuts.shortcut != nil))
                    if shortcuts.shortcut == nil {
                        Button("Use \(GlobalShortcut.suggestedHistory.displayName)…") {
                            shortcuts.beginRecording(.showHistory)
                            shortcuts.stageShortcut(.suggestedHistory)
                        }
                        .buttonStyle(PasketButtonStyle(isProminent: true))
                    }
                }
                .disabled(!setup.canContinue)
                .fixedSize()
            }
            .padding(12)
            .modifier(SettingsCard())
            if !setup.canContinue {
                Text("Allow access above, then choose your shortcut.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Toggle("Never ask again", isOn: $neverAskAgain)
                .toggleStyle(.checkbox)
                .font(.system(size: 12))
                .help("Stop shortcut reminders at launch. Missing permissions will still be shown.")
                .accessibilityIdentifier("neverAskForInvocationShortcut")
            Text("You can always add or change a shortcut in Settings.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }

    private func permissionInstruction(
        number: String, title: String, detail: String,
        actionTitle: String? = nil, action: (() -> Void)? = nil
    ) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Text(number)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 22)
                .background(.primary.opacity(0.045), in: PasketShape.compact)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(PasketButtonStyle(isProminent: true))
                    .fixedSize()
            }
        }
        .padding(12)
    }

    private var guideFooter: some View {
        VStack(spacing: 0) {
            Divider().opacity(0.5)
            HStack {
                Button("Quit Pasket") { NSApplication.shared.terminate(nil) }
                    .buttonStyle(PasketButtonStyle())
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Continue") {
                    if setup.finishShortcutSetup(hasShortcut: shortcuts.hasHistoryShortcut, neverAskAgain: neverAskAgain) {
                        onFinish()
                    }
                }
                .buttonStyle(PasketButtonStyle(isProminent: true))
                .disabled(!setup.canContinue || shortcuts.isRecording)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
    }

    private func refresh() {
        setup.refresh(hasShortcut: shortcuts.hasHistoryShortcut)
    }

}

struct ShortcutRecordingView: View {
    @Bindable var shortcuts: GlobalShortcutManager
    var onSave: () -> Void = {}
    var onCancel: () -> Void = {}
    var onSkip: () -> Void = {}
    var isPasteQueueSetup = false
    @State private var confirmation: OverrideConfirmation?
    @FocusState private var cancelFocused: Bool

    private struct OverrideConfirmation: Identifiable {
        let shortcut: GlobalShortcut
        let owner: GlobalShortcutManager.RecordingAction
        let target: GlobalShortcutManager.RecordingAction
        var id: GlobalShortcutManager.RecordingAction { owner }
    }

    private func overrideMessage(for owner: GlobalShortcutManager.RecordingAction) -> String {
        if isPasteQueueSetup {
            return "Overriding moves this shortcut from \(owner.title) to Paste Next and starts the queue."
        }
        return "Overriding moves this shortcut from \(owner.title) to \(shortcuts.recordingAction.title)."
    }

    private func warning(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.triangle")
            .font(.system(size: 12))
            .foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
    }

    var body: some View {
        content
            .frame(width: 440)
            .modifier(PasketSurface())
            .interactiveDismissDisabled()
            .sheet(item: $confirmation) { request in
                overrideConfirmation(request)
                    .presentationBackground(.clear)
            }
    }

    private func overrideConfirmation(_ request: OverrideConfirmation) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Override Shortcut?", systemImage: "keyboard")
                .font(.system(size: 16, weight: .medium))
            Text("\(Text(request.shortcut.displayName).bold()) is currently assigned to \(Text(request.owner.title).bold()).")
                .font(.system(size: 14))
                .fixedSize(horizontal: false, vertical: true)
            let queueNotice = isPasteQueueSetup ? " The queue will start and paste the first item." : ""
            Text("This will remove it from that action and assign it to \(Text(request.target.title).bold()).\(queueNotice)")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { confirmation = nil }
                    .buttonStyle(PasketButtonStyle(isProminent: true))
                    .keyboardShortcut(.defaultAction)
                    .focusable()
                    .focused($cancelFocused)
                    .accessibilityIdentifier("cancelShortcutOverride")
                Button("Override", role: .destructive) {
                    confirmation = nil
                    guard shortcuts.pendingShortcut == request.shortcut,
                          shortcuts.recordingAction == request.target else { return }
                    if shortcuts.saveRecording(overriding: request.owner) { onSave() }
                }
                .buttonStyle(PasketButtonStyle())
                .accessibilityIdentifier("confirmShortcutOverride")
            }
        }
        .padding(18)
        .frame(width: 420)
        .modifier(PasketSurface())
        .onAppear { cancelFocused = true }
        .background {
            ShortcutEventMonitor { event in
                guard event.keyCode == UInt16(kVK_Escape) else { return false }
                if !event.isARepeat { confirmation = nil }
                return true
            }
        }
    }

    private var content: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "keyboard")
                    .font(.system(size: 16))
                    .foregroundStyle(.secondary)
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: 4) {
                    Text(isPasteQueueSetup ? "Set Paste Next Shortcut" : "Record a shortcut")
                        .font(.system(size: 16, weight: .medium))
                    Text(shortcuts.recordingAction.title)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            Divider().opacity(0.5)
            VStack(alignment: .leading, spacing: 12) {
                if isPasteQueueSetup {
                    Text("Starting the queue pastes the first item. Set a shortcut to paste each remaining item, or skip for now and use Paste Next in the menu or history panel.")
                        .font(.system(size: 12))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Group {
                    if let pending = shortcuts.pendingShortcut {
                        ShortcutKeycaps(shortcut: pending)
                    } else {
                        HStack(spacing: 8) {
                            Image(systemName: shortcuts.isClearingShortcut ? "minus.circle" : "record.circle")
                                .foregroundStyle(.secondary)
                            Text(shortcuts.isClearingShortcut ? "No shortcut" : "Press a key combination")
                                .font(.system(size: 13, weight: .medium, design: .monospaced))
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 64)
                .modifier(SettingsCard())
                .overlay {
                    PasketShape.card
                        .strokeBorder(.primary.opacity(0.12), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Use Command, Control, or Option with another key.")
                    Text("Record again to change it. Nothing changes until you confirm.")
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                if let owner = shortcuts.recordingConflict {
                    warning(overrideMessage(for: owner))
                }
                if let error = shortcuts.errorMessage {
                    warning(error)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
            ShortcutEventMonitor { event in
                guard confirmation == nil else { return false }
                let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
                if modifiers.isEmpty, [UInt16(kVK_Tab), UInt16(kVK_Return), UInt16(kVK_Space)].contains(event.keyCode) {
                    return false
                }
                if event.keyCode == UInt16(kVK_Escape) {
                    guard !event.isARepeat else { return true }
                    shortcuts.cancelRecording()
                    onCancel()
                    return true
                }
                shortcuts.record(event)
                return true
            }
                .frame(height: 1)
                .accessibilityHidden(true)
            Divider().opacity(0.5)
            HStack {
                if isPasteQueueSetup {
                    Button("Skip for Now", action: onSkip)
                } else if shortcuts.shortcut(for: shortcuts.recordingAction) != nil {
                    Button("Clear Shortcut", role: .destructive) {
                        shortcuts.stageShortcut(nil)
                    }
                    .accessibilityLabel("Clear \(shortcuts.recordingAction.title) shortcut")
                }
                Spacer()
                Button {
                    shortcuts.cancelRecording()
                    onCancel()
                } label: {
                    HStack(spacing: 8) {
                        Text("Cancel")
                        Text("esc").foregroundStyle(.secondary)
                    }
                    .font(.system(size: 12, weight: .medium))
                }
                if let owner = shortcuts.recordingConflict, let shortcut = shortcuts.pendingShortcut {
                    Button("Override Shortcuts", role: .destructive) {
                        confirmation = OverrideConfirmation(shortcut: shortcut, owner: owner, target: shortcuts.recordingAction)
                    }
                    .buttonStyle(PasketButtonStyle(isProminent: true))
                    .accessibilityHint("Opens a confirmation dialog. \(overrideMessage(for: owner))")
                    .accessibilityIdentifier("overrideRecordedShortcut")
                } else {
                    Button(isPasteQueueSetup ? "Save & Start Queue" : "Save Shortcut") {
                        if shortcuts.saveRecording() { onSave() }
                    }
                    .disabled(!shortcuts.canSaveRecording)
                    .buttonStyle(PasketButtonStyle(isProminent: true))
                    .accessibilityIdentifier("saveRecordedShortcut")
                }
            }
            .buttonStyle(PasketButtonStyle())
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
    }
}

private struct DockIconOptionButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.pasketReduceMotion) private var reduceMotion
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        let isInteracting = isEnabled && (isHovered || configuration.isPressed)
        configuration.label
            .background(alignment: .top) {
                PasketShape.control
                    .fill(.primary.opacity(isEnabled && configuration.isPressed ? 0.12 : isInteracting ? 0.06 : 0))
                    .frame(height: 72)
            }
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isInteracting)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

private struct AccentColorSwatchButtonStyle: ButtonStyle {
    let isSelected: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.pasketReduceMotion) private var reduceMotion
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        let isInteracting = isEnabled && (isHovered || configuration.isPressed)
        configuration.label
            .background {
                Circle().fill(.primary.opacity(isInteracting ? 0.08 : 0))
            }
            .overlay {
                Circle()
                    .strokeBorder(.primary.opacity(isInteracting && !isSelected ? 0.3 : 0))
                    .allowsHitTesting(false)
            }
            .scaleEffect(reduceMotion ? 1 : isEnabled && configuration.isPressed ? 0.94 : isInteracting ? 1.08 : 1)
            .contentShape(Circle())
            .onHover { isHovered = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isInteracting)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

private extension View {
    func settingsInput(isFocused: Bool, width: CGFloat? = nil, focus: @escaping () -> Void) -> some View {
        padding(.horizontal, 8)
            .frame(width: width, height: 26)
            .background {
                Button(action: focus) {
                    PasketShape.control.fill(.primary.opacity(0.035))
                }
                .buttonStyle(.plain)
                .focusable(false)
                .accessibilityHidden(true)
            }
            .overlay {
                PasketShape.control
                    .strokeBorder(isFocused ? Color.accentColor.opacity(0.6) : Color.primary.opacity(0.1))
                    .allowsHitTesting(false)
            }
    }
}

// Observe mouse clicks without consuming them or interfering with selection inside an input.
private struct SettingsFocusDismissal: NSViewRepresentable {
    var onDismiss: () -> Void

    func makeNSView(context: Context) -> ClickObserver {
        let view = ClickObserver()
        view.onDismiss = onDismiss
        return view
    }

    func updateNSView(_ nsView: ClickObserver, context: Context) {
        nsView.onDismiss = onDismiss
    }

    static func dismantleNSView(_ nsView: ClickObserver, coordinator: ()) {
        nsView.stopMonitoring()
    }

    final class ClickObserver: NSView {
        var onDismiss: (() -> Void)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopMonitoring()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                guard let self, let window = self.window, event.window === window,
                      window.attachedSheet == nil, let content = window.contentView else { return event }
                var hit = content.hitTest(content.convert(event.locationInWindow, from: nil))
                while let view = hit {
                    if let field = view as? NSTextField, field.isEditable { return event }
                    if let editor = view as? NSTextView, editor.isEditable { return event }
                    hit = view.superview
                }
                self.onDismiss?()
                return event
            }
        }

        func stopMonitoring() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}

private struct HistoryLimitDraft {
    var number: String
    var unlimited: Bool

    init(_ value: Int?, unit: Int = 1) {
        number = String((value ?? unit) / unit)
        unlimited = value == nil
    }

    var isValid: Bool {
        unlimited || (!number.isEmpty && number.allSatisfy(\.isNumber)
                      && Int(number).map { $0 > 0 && $0 <= Int.max / ClipboardRetention.mebibyte } == true)
    }

    func value(unit: Int = 1) -> Int? {
        unlimited ? nil : Int(number).map { $0 * unit }
    }
}

private struct HistoryRetentionDraft {
    var days: HistoryLimitDraft
    var items: HistoryLimitDraft
    var textCharacters: HistoryLimitDraft
    var text: HistoryLimitDraft
    var images: HistoryLimitDraft
    var autoRecycleUnavailableFiles: Bool

    init(_ settings: ClipboardRetention) {
        days = HistoryLimitDraft(settings.maximumAgeDays)
        items = HistoryLimitDraft(settings.maximumItems)
        textCharacters = HistoryLimitDraft(settings.maximumTextCharacters)
        text = HistoryLimitDraft(settings.maximumTextBytes, unit: ClipboardRetention.mebibyte)
        images = HistoryLimitDraft(settings.maximumImageBytes, unit: ClipboardRetention.mebibyte)
        autoRecycleUnavailableFiles = settings.autoRecycleUnavailableFiles
    }

    var settings: ClipboardRetention? {
        guard [days, items, textCharacters, text, images].allSatisfy(\.isValid),
              let maximumTextCharacters = textCharacters.value() else { return nil }
        let settings = ClipboardRetention(maximumItems: items.value(),
                                          maximumTextBytes: text.value(unit: ClipboardRetention.mebibyte),
                                          maximumImageBytes: images.value(unit: ClipboardRetention.mebibyte),
                                          maximumAgeDays: days.value(),
                                          autoRecycleUnavailableFiles: autoRecycleUnavailableFiles,
                                          maximumTextCharacters: maximumTextCharacters)
        return settings.isValid ? settings : nil
    }
}

#if PASKET_DIRECT
struct AutomaticInstallationRow: View {
    @ObservedObject var updates: AppUpdates

    var body: some View {
        SettingsToggleRow(
            title: "Automatically install updates",
            detail: "Download updates in the background and install them when you quit Pasket.",
            isOn: Binding(get: { updates.installsAutomatically }, set: updates.setInstallsAutomatically),
            accessibilityIdentifier: "automaticUpdateInstallation"
        )
        .disabled(!updates.checksAutomatically)
    }
}

struct UpdateSettingsView: View {
    @ObservedObject var updates: AppUpdates
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingsSectionHeader(title: "Updates")
            VStack(alignment: .leading, spacing: 12) {
                SettingsToggleRow(
                    title: "Automatically check for updates",
                    detail: "Check for new versions daily. Your clipboard history stays on this Mac.",
                    isOn: Binding(get: { updates.checksAutomatically }, set: updates.setChecksAutomatically),
                    accessibilityIdentifier: "automaticUpdateChecks"
                )
                Divider().opacity(0.35)
                AutomaticInstallationRow(updates: updates)
                Divider().opacity(0.35)
                SettingsToggleRow(
                    title: "Include test updates",
                    detail: "Get the latest test build alongside stable releases. Test builds may be less reliable. Turn this off to wait for the next stable release.",
                    isOn: Binding(get: { updates.channel.includesTestUpdates }, set: updates.setIncludesTestUpdates),
                    // Keep the existing identifier for accessibility clients.
                    accessibilityIdentifier: "includeBetaUpdates"
                )
                .disabled(updates.sessionInProgress)
                Divider().opacity(0.35)
                SettingsControlRow(title: "Version \(AppVersion.current.displayString)",
                                   detail: updates.availableVersion.map { "Version \($0) is available." }
                                       ?? (updates.channel.includesTestUpdates ? "Stable and test updates" : "Stable updates only")) {
                    Button("Check for Updates…", action: updates.checkForUpdates)
                        .buttonStyle(PasketButtonStyle())
                        .disabled(!updates.canCheck)
                        .accessibilityIdentifier("checkForUpdates")
                }
            }
            .padding(12)
            .modifier(SettingsCard())
            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(PasketButtonStyle())
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(18)
        .frame(width: 520)
        .controlSize(.small)
        .modifier(PasketSurface())
    }
}
#endif

private struct SettingsToggleRow: View {
    let title: String
    let detail: String
    @Binding var isOn: Bool
    let accessibilityIdentifier: String

    var body: some View {
        SettingsControlRow(title: title, detail: detail) {
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .fixedSize()
                .accessibilityLabel(title)
                .accessibilityIdentifier(accessibilityIdentifier)
                .accessibilityHint(detail)
        }
    }
}

private struct SettingsControlRow<Control: View>: View {
    let title: String
    var detail: String? = nil
    var warning: String? = nil
    @ViewBuilder var control: () -> Control

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                HStack(spacing: 0) {
                    SettingsTitle(title: title)
                    if let warning {
                        Image(systemName: "exclamationmark.circle")
                            .foregroundStyle(.secondary)
                            .padding(4)
                            .contentShape(Rectangle())
                            .accessibilityLabel("\(title) limitations")
                            .help(warning)
                    }
                }
                .font(.system(size: 13, weight: .medium))
                Spacer(minLength: 12)
                control()
            }
            .frame(minHeight: 24)
            if let detail {
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SettingsLabel: View {
    let title: String
    let detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SettingsTitle(title: title).font(.system(size: 13, weight: .medium))
            if let detail {
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private extension EnvironmentValues {
    @Entry var settingsSearchTerms: [String] = []
}

private struct SettingsTitle: View {
    let title: String
    @Environment(\.settingsSearchTerms) private var terms

    var body: some View {
        if terms.isEmpty {
            Text(title)
        } else {
            Text(highlightedTitle)
        }
    }

    private var highlightedTitle: AttributedString {
        var text = AttributedString(title)
        for term in terms {
            var start = text.startIndex
            while let range = text[start...].range(of: term, options: [.caseInsensitive, .diacriticInsensitive]),
                  range.upperBound > start {
                text[range].backgroundColor = Color.accentColor.opacity(0.18)
                start = range.upperBound
            }
        }
        return text
    }
}

struct SettingsSectionHeader: View {
    let title: String
    var category: SettingsCategory?
    var unsavedIdentifier: String?

    var body: some View {
        HStack(spacing: 4) {
            if let category {
                Text(category.rawValue)
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .medium))
                    .accessibilityHidden(true)
            }
            SettingsTitle(title: title)
            Spacer()
            if let unsavedIdentifier {
                Text("Unsaved changes")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.orange)
                    .accessibilityIdentifier(unsavedIdentifier)
            }
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

struct SettingsCard: ViewModifier {
    @Environment(\.pasketAppearance) private var appearance

    func body(content: Content) -> some View {
        content
            .background(.primary.opacity(appearance == .liquidGlass ? 0.08 : 0.035), in: PasketShape.card)
    }
}

struct ShortcutKeycaps: View {
    let shortcut: GlobalShortcut

    private var keys: [String] {
        let modifiers = String(shortcut.displayName.dropLast(shortcut.keyLabel.count))
        return modifiers.map(String.init) + [shortcut.keyLabel]
    }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                ShortcutKeycap(key: key)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(shortcut.displayName)
    }
}

struct ShortcutKeycap: View {
    static let height: CGFloat = 22
    let key: String

    var body: some View {
        Text(key)
            .font(.system(size: 12, weight: .medium, design: .monospaced))
            .frame(minWidth: 12)
            .padding(.horizontal, 5)
            .frame(height: Self.height)
            .background(.primary.opacity(0.045), in: PasketShape.compact)
            .overlay {
                PasketShape.compact.strokeBorder(.primary.opacity(0.08))
                    .allowsHitTesting(false)
            }
    }
}

struct PasketWindowDragRegion: NSViewRepresentable {
    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ nsView: DragView, context: Context) {}

    final class DragView: NSView {
        private var mouseDownEvent: NSEvent?

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .openHand)
        }

        override func mouseDown(with event: NSEvent) {
            mouseDownEvent = event
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start = mouseDownEvent, let window else { return }
            let distance = hypot(event.locationInWindow.x - start.locationInWindow.x,
                                 event.locationInWindow.y - start.locationInWindow.y)
            guard distance >= 8 else { return }
            // AppKit needs the original mouse-down event and may consume mouse-up.
            mouseDownEvent = nil
            window.performDrag(with: start)
        }

        override func mouseUp(with event: NSEvent) {
            mouseDownEvent = nil
        }
    }
}

struct ShortcutEventMonitor: NSViewRepresentable {
    var onFlagsChanged: ((NSEvent) -> Void)? = nil
    var onKeyDown: (NSEvent) -> Bool

    func makeNSView(context: Context) -> CaptureView {
        let view = CaptureView()
        view.onKeyDown = onKeyDown
        view.onFlagsChanged = onFlagsChanged
        return view
    }

    func updateNSView(_ nsView: CaptureView, context: Context) {
        nsView.onKeyDown = onKeyDown
        nsView.onFlagsChanged = onFlagsChanged
    }

    static func dismantleNSView(_ nsView: CaptureView, coordinator: ()) {
        nsView.stopMonitoring()
    }

    final class CaptureView: NSView {
        var onKeyDown: ((NSEvent) -> Bool)?
        var onFlagsChanged: ((NSEvent) -> Void)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopMonitoring()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
                guard let self, let window = self.window, window.isKeyWindow,
                      window.attachedSheet == nil, event.window === window else { return event }
                if event.type == .flagsChanged {
                    self.onFlagsChanged?(event)
                    return event
                }
                return self.onKeyDown?(event) == true ? nil : event
            }
        }

        func stopMonitoring() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}
