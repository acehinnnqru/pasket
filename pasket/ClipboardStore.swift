import AppKit
import Observation
import OSLog

enum ClipboardPin {
    case text(String)
    case password(String)
    case image(NSImage, animated: NSImage?)
    case files([ClipboardFile])
}

nonisolated enum ClipboardShareItem: Sendable {
    case text(String)
    case image(CGImage)
}

@MainActor @Observable
final class ClipboardStore {
    let filterPreferences: ClipboardFilterPreferences
    let captureFilters: ClipboardCaptureFilters
    let syncPreferences: ClipboardSyncPreferences
    private(set) var syncError: String?
    let copyStatistics: HistoryStatistics
    let toasts = PasketToastCenter()
    let systemAccess = SystemAccessController()
    let pasteQueue: ClipboardPasteQueue
    var nextPasteTitle: String {
        guard let next = pasteQueue.next else { return "" }
        return captureFilters.maskPasswords ? next.passwordMask ?? next.title : next.title
    }
    private var searchText = ""
    var query: String {
        get { searchText }
        set {
            guard searchText != newValue else { return }
            searchText = newValue
            scheduleReload()
        }
    }
    var filter: ClipboardFilter = .all { didSet { if filter != oldValue { scheduleReload() } } }
    var sourceFilter: HistorySourceKey? { didSet { if sourceFilter != oldValue { scheduleReload() } } }
    private(set) var selection = ClipboardSelection() {
        didSet {
            if selection.focusedID != oldValue.focusedID {
                selectedDetail = nil
                jumpTarget = nil
            }
        }
    }
    var selectedID: ClipboardItem.ID? {
        get { selection.focusedID }
        set {
            selectsFirstResultOnReload = false
            selection.selectOnly(newValue)
        }
    }
    var selectedIDs: Set<UUID> { selection.ids }
    var markedIDs: Set<UUID> { selection.markedIDs }
    var selectedItems: [ClipboardItem] { filteredItems.filter { selectedIDs.contains($0.id) } }
    var presentationID = UUID()
    private(set) var copyError: String? {
        didSet { toasts.show(copyError, source: .copy, title: "Could Not Copy", style: .error) }
    }
    private(set) var storageError: String? {
        didSet { updateStorageToast() }
    }
    private(set) var notice: String?
    private(set) var isLoading = true
    private(set) var isPaused = false
    private(set) var isCopying = false
    private(set) var copiedChangeCount: Int?
    private(set) var isDeletingUnavailableFiles = false
    private(set) var clipboardAccessDenied = false {
        didSet {
            if !clipboardAccessDenied { systemAccess.dismiss(.clipboard) }
        }
    }
    private(set) var items: [ClipboardItem] = [] {
        didSet {
            cachedNavigation = nil
            cachedSummaries = nil
        }
    }
    private(set) var resultReferences: [ClipboardHistoryReference] = [] {
        didSet {
            if resultReferences != oldValue {
                layoutRevision = UUID()
                cachedNavigation = nil
            }
        }
    }
    // The input can advance while the previous result is still on screen.
    private var publishedQuery = ""
    var resultQuery: String { isDebugMode ? query : publishedQuery }
    private struct SavedSearch {
        let query: String
        let level: ClipboardSearch.Level
        let selection: ClipboardSelection
        let offset: Double
    }

    let viewport = HistoryViewportPosition()
    private var savedSearch: SavedSearch?
    var canReturnToSearch: Bool { savedSearch != nil && query.isEmpty }
    private(set) var restoredSearchOffset: Double?
    private(set) var jumpTarget: UUID?
    // Wait for the layout without keywords, even when the result already had focus.
    var timelineJumpID: UUID? { resultQuery.isEmpty ? jumpTarget : nil }
    private(set) var historyRevision = UUID()
    // Changing the search or the filters doesn't change the sidebar totals.
    private(set) var historyCountsRevision = UUID()
    var visibleCountsRevision: UUID? { isPresented ? historyCountsRevision : nil }
    private(set) var failedHistoryIDs: Set<UUID> = []
    private(set) var totalCount = 0
    private(set) var matchingCount = 0
    private(set) var imageStorageBytes = 0
    private(set) var textStorageBytes = 0
    private(set) var retentionSettings = ClipboardRetention.default {
        didSet { monitor.maximumTextCharacters = retentionSettings.maximumTextCharacters }
    }
    private(set) var needsRetentionReview = false {
        didSet { updateRetentionToast() }
    }
    private(set) var retentionError: String?
    private(set) var isApplyingRetention = false
    private(set) var isSearching = false
    var isLoadingMore: Bool { pages.isLoading }
    private(set) var searchLevel = ClipboardSearch.Level.literal
    private(set) var isLoadingBroaderMatches = false
    var canLoadBroaderMatches: Bool {
        !isDebugMode && !publishedQuery.isEmpty && searchLevel.next != nil
    }
    private(set) var isSelectingRecentCopies = false
    private var recentCopies = ClipboardRecentCopies()
    private var recentSelectionIDs: [UUID]?
    private var selectedDetail: ClipboardItem?
    let thumbnails = HistoryThumbnails()
    private(set) var previewID: UUID?
    private(set) var previewImage: NSImage?
    private(set) var previewAnimatedImage: NSImage?
    private(set) var missingPreviews: Set<UUID> = []
    private(set) var unavailableItems: Set<UUID> = []
    private(set) var imageOCRStatus = ClipboardOCRStatus()
    private(set) var isUpdatingImageOCRSettings = false
    private(set) var imageOCRError: String?

    #if DEBUG
    private(set) var isDebugMode = false
    private var debugItems: [ClipboardItem] = []
    #else
    var isDebugMode: Bool { false }
    #endif

    var displayedItems: [ClipboardItem] {
        #if DEBUG
        if isDebugMode { return debugItems }
        #endif
        return items
    }

    private var shouldPauseMonitoring: Bool { isPaused || storageBlocked || isDebugMode }

    @ObservationIgnored private let persistence: ClipboardPersistence
    @ObservationIgnored private let pasteboard: NSPasteboard
    @ObservationIgnored private let monitor: ClipboardMonitor
    @ObservationIgnored private let syncDrive: ClipboardSyncDrive
    @ObservationIgnored private var syncTimer: Timer?
    @ObservationIgnored private var identityObserver: NSObjectProtocol?
    @ObservationIgnored private var syncTask: Task<Void, Never>?
    @ObservationIgnored private var syncRequested = false
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var captureTask: Task<Void, Never>?
    @ObservationIgnored private var imageOCRTask: Task<Void, Never>?
    @ObservationIgnored private var imageOCRWorkRequested = false
    @ObservationIgnored private var imageOCRSettingsRevision = 0
    @ObservationIgnored private var imageOCRBackfillAfter = ContinuousClock.now
    @ObservationIgnored private var imageOCRRefreshTask: Task<Void, Never>?
    @ObservationIgnored private var imageOCRResultsDirty = false
    @ObservationIgnored private var captureGeneration = 0
    @ObservationIgnored private var storageBlocked = false
    @ObservationIgnored private var hasStarted = false
    @ObservationIgnored private var stopRequested = false
    @ObservationIgnored private var previewRequestID = UUID()
    @ObservationIgnored private var deletionCutoffs: [String: Date] = [:]
    @ObservationIgnored private var fileAvailabilityGeneration = 0
    @ObservationIgnored private var pendingMutations: [ClipboardMutation] = []
    @ObservationIgnored private var queryTask: Task<Void, Never>?
    @ObservationIgnored private var queryGeneration = 0
    @ObservationIgnored private var publishedResult: (generation: Int, filter: ClipboardFilter, source: HistorySourceKey?)?
    @ObservationIgnored private var cachedNavigation: HistoryNavigationIndex?
    @ObservationIgnored private var cachedSummaries: [UUID: ClipboardItem]?
    @ObservationIgnored private var layoutRevision = UUID()
    @ObservationIgnored private var layoutCache = ClipboardHistoryLayout.Cache()
    @ObservationIgnored private var isPreparingPresentation = false
    @ObservationIgnored private var selectsFirstResultOnReload = false
    @ObservationIgnored private var loadedLimit = ClipboardHistoryLayout.pageSize
    @ObservationIgnored private var resetsLoadedResults = false
    private let pages = HistoryPages()
    @ObservationIgnored private var historyPageError: String?
    @ObservationIgnored private var navigationTask: Task<Void, Never>?
    @ObservationIgnored private var retentionTimer: Timer?
    @ObservationIgnored private var wakeObserver: NSObjectProtocol?
    private(set) var isPresented = false
    @ObservationIgnored private var lastDismissal: (date: Date, filter: ClipboardFilter)?
    @ObservationIgnored private var lastAutoRecycleAt: Date?
    private let autoRecycleInterval: TimeInterval = 5 * 60
    private let pageSize = ClipboardHistoryLayout.pageSize

    init(directory: URL = ClipboardPersistence.applicationDirectory(), pasteboard: NSPasteboard = .general,
         filterPreferences: ClipboardFilterPreferences? = nil, statisticsDefaults: UserDefaults = .standard,
         captureFilters: ClipboardCaptureFilters? = nil, syncPreferences: ClipboardSyncPreferences? = nil,
         syncDrive: ClipboardSyncDrive = ClipboardSyncDrive()) {
        self.filterPreferences = filterPreferences ?? ClipboardFilterPreferences()
        self.captureFilters = captureFilters ?? ClipboardCaptureFilters()
        self.syncPreferences = syncPreferences ?? ClipboardSyncPreferences()
        self.syncDrive = syncDrive
        copyStatistics = HistoryStatistics(defaults: statisticsDefaults, storageKey: "clipboardDailyCopyCounts")
        persistence = ClipboardPersistence(directory: directory)
        self.pasteboard = pasteboard
        pasteQueue = ClipboardPasteQueue(clipboardChangeCount: { pasteboard.changeCount })
        monitor = ClipboardMonitor(pasteboard: pasteboard, filters: self.captureFilters)
        self.captureFilters.onChange = { [weak self] in
            // Never replay a pending copy when a restriction is removed.
            self?.captureGeneration += 1
            self?.monitor.checkpoint()
            self?.resetSync()
        }
        self.syncPreferences.onChange = { [weak self] in
            guard let self else { return }
            if monitor.skipsUniversalClipboard != self.syncPreferences.isEnabled { monitor.checkpoint() }
            resetSync()
        }
        monitor.onCapture = { [weak self] capture in self?.enqueue(capture) }
        monitor.onNotice = { [weak self] message in self?.setNotice(message) }
        monitor.onAccessChange = { [weak self] denied in self?.clipboardAccessDenied = denied }
    }

    var filteredItems: [ClipboardItem] {
        if !isDebugMode { return items }
        return debugMatches(query: query, filter: filter, sourceFilter: sourceFilter)
    }

    private func debugMatches(query: String, filter: ClipboardFilter, sourceFilter: HistorySourceKey?) -> [ClipboardItem] {
        let search = ClipboardSearch(query)
        return displayedItems.filter { item in
            if let sourceFilter, HistorySourceKey(item.source) != sourceFilter { return false }
            guard filter == .images ? item.hasImagePreview : filter.kind == nil || filter.kind == item.kind else { return false }
            return search.rank(item) > 0
        }.sorted { $0.copiedAt > $1.copiedAt }
    }

    var historyReferences: [ClipboardHistoryReference] {
        isDebugMode ? filteredItems.map { ClipboardHistoryReference(id: $0.id, copiedAt: $0.copiedAt, hasImagePreview: $0.hasImagePreview) }
            : resultReferences
    }

    func historyFacets() async throws -> HistoryFacets {
        if !isDebugMode { return try await persistence.historyFacets() }
        var facets = HistoryFacets()
        for item in displayedItems {
            facets.add(kind: item.kind, hasImagePreview: item.hasImagePreview, source: item.source, count: 1)
        }
        return facets
    }

    // Management reads from the same actor without publishing into the paste panel.
    func managementResults(_ request: HistoryManagement.Request) async throws -> ClipboardResultSnapshot {
        guard !isDebugMode else {
            let matches = debugMatches(query: request.query, filter: request.filter, sourceFilter: request.source)
                .filter { $0.copiedAt >= (request.since ?? .distantPast) }
            let references = matches.map { ClipboardHistoryReference(id: $0.id, copiedAt: $0.copiedAt,
                                                                    hasImagePreview: $0.hasImagePreview) }
            return ClipboardResultSnapshot(references: references, page: ClipboardPage(items: matches,
                matchingCount: matches.count, totalCount: displayedItems.count, imageBytes: 0, textBytes: 0))
        }
        return try await persistence.resultSnapshot(query: request.query, filter: request.filter, source: request.source,
            limit: ClipboardHistoryLayout.pageSize, since: request.since)
    }

    // Both timelines already know the exact result IDs. Don't repeat search,
    // sorting or aggregate queries to hydrate a distant page.
    func historyPage(_ references: ArraySlice<ClipboardHistoryReference>) async throws -> [UUID: ClipboardItem]? {
        let page = try await persistence.summaries(for: references.map(\.id))
        // A missing or recopied item means the index needs refreshing.
        return references.allSatisfy { page[$0.id]?.copiedAt == $0.copiedAt } ? page : nil
    }

    func managementItem(_ id: UUID) async throws -> ClipboardItem? {
        if isDebugMode { return displayedItems.first { $0.id == id } }
        return try await persistence.item(id)
    }

    func historyImage(_ item: ClipboardItem, thumbnail: Bool, refreshFile: Bool = false) async throws -> NSImage? {
        #if DEBUG
        if isDebugMode { return ClipboardSamples.image }
        #endif
        let bitmap: CGImage
        if let image = item.image {
            bitmap = try await persistence.previewImage(image, thumbnail: thumbnail)
        } else if let file = item.imageFile {
            let preview = try await persistence.previewImageFile(file, thumbnail: thumbnail)
            try Task.checkCancellation()
            if refreshFile { updateFiles([preview.file], for: item.id, replacing: item.files) }
            bitmap = preview.image
        } else { return nil }
        return NSImage(cgImage: bitmap, size: NSSize(width: bitmap.width, height: bitmap.height))
    }

    func exportHistory(_ ids: [UUID], to directory: URL) async throws -> URL {
        guard !ids.isEmpty, canToggleCollection else { throw CocoaError(.fileReadUnknown) }
        return try await persistence.exportHistory(ids, to: directory, maskPasswords: captureFilters.maskPasswords)
    }

    func historyLayout() -> ClipboardHistoryLayout {
        if isDebugMode { return ClipboardHistoryLayout(historyReferences) }
        return layoutCache.layout(for: resultReferences, revision: layoutRevision)
    }

    var historySummaries: [UUID: ClipboardItem] {
        let rows = filteredItems
        if !isDebugMode, let cachedSummaries { return cachedSummaries }
        let result = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
        if !isDebugMode { cachedSummaries = result }
        return result
    }

    private var navigation: HistoryNavigationIndex {
        if isDebugMode { return HistoryNavigationIndex(references: historyReferences, items: filteredItems) }
        if let cachedNavigation { return cachedNavigation }
        let index = HistoryNavigationIndex(references: resultReferences, items: items)
        cachedNavigation = index
        return index
    }

    private var selectionOrder: [UUID] { navigation.order }

    var selectedHistoryIDs: [UUID] {
        let index = navigation
        let references = historyReferences
        return selectedIDs.compactMap(index.referenceOffset).sorted().map { references[$0].id }
    }

    var selectedItem: ClipboardItem? {
        guard let item = filteredItems.first(where: { $0.id == selectedID }) else { return nil }
        return previewDetail(for: item) ?? item
    }

    // A summary can end in the middle of a URL and still look like a valid link.
    func previewDetail(for item: ClipboardItem, hoverDetail: ClipboardItem? = nil) -> ClipboardItem? {
        let detail = item.id == selectedID ? selectedDetail : hoverDetail
        guard !isDebugMode, let detail, detail.id == item.id, detail.copiedAt == item.copiedAt else { return nil }
        return detail
    }
    var canSelectText: Bool {
        guard !isDebugMode, !isLoading, !isSearching, !storageBlocked,
              let item = selectedItem, [.text, .link, .email].contains(item.kind),
              !item.content.isEmpty else { return false }
        return !captureFilters.maskPasswords || item.passwordMask == nil
    }
    // Visual mode needs the full text, including characters beyond the history summary.
    var selectableTextItem: ClipboardItem? {
        guard let item = selectedDetail, item.id == selectedID, item.copiedAt == selectedItem?.copiedAt,
              canSelectText else { return nil }
        return item
    }
    var isStorageBlocked: Bool { storageBlocked }
    var canToggleCollection: Bool { !isDebugMode && !isLoading && !isStorageBlocked }
    var canCopySelection: Bool {
        !isDebugMode && !selectedIDs.isEmpty && selectedItems.count == selectedIDs.count
            && selectedIDs.isDisjoint(with: unavailableItems) && !isLoading && !isCopying
    }
    var canCombineSelection: Bool { selectedItems.count == selectedIDs.count && ClipboardBatch.canCombine(selectedItems) }
    var canMergeSelection: Bool {
        let selected = selectedItems
        return selected.count == selectedIDs.count && ClipboardBatch.canMergeImages(selected)
    }
    var hasMoreItems: Bool { !isDebugMode && items.count < matchingCount }

    var canPinSelection: Bool {
        canCopySelection && !isSearching && !isStorageBlocked && !pasteQueue.isPasting
    }

    var canShareSelection: Bool {
        canPinSelection && selectedItems.allSatisfy { item in
            item.kind != .file || (!item.files.isEmpty && item.files.allSatisfy(\.isImage))
        }
    }

    func shareSelection(reverse: Bool = false) async -> [ClipboardShareItem]? {
        guard canShareSelection else { return nil }
        let presentation = presentationID
        let ids = selectedIDs
        let selection = selectedItems
        let maskPasswords = captureFilters.maskPasswords
        func isCurrent() -> Bool {
            !Task.isCancelled && presentationID == presentation && selectedIDs == ids && !isSearching
                && captureFilters.maskPasswords == maskPasswords
        }

        // Bound the decoded inputs as well as the final canvas. A Finder copy can
        // contain many images even when only one history entry is selected.
        var remainingPixels = ClipboardLimits.imagePixels
        var contents: [ClipboardShareItem] = []
        func appendImage(_ image: CGImage) throws {
            remainingPixels -= image.width * image.height
            guard remainingPixels >= 0 else { throw ClipboardStorageError.largeImage }
            contents.append(.image(image))
        }

        do {
            for item in reverse ? selection.reversed() : selection {
                guard isCurrent() else { return nil }
                switch item.kind {
                case .text, .link, .email:
                    guard let detail = await loadHoverDetail(for: item), detail.kind == item.kind else {
                        throw ClipboardStorageError.invalidHistory
                    }
                    let text = maskPasswords ? detail.passwordMask ?? detail.content : detail.content
                    contents.append(.text(text))
                case .image:
                    guard let image = item.image else { throw ClipboardStorageError.missingImage }
                    try appendImage(await persistence.previewImage(image))
                case .file:
                    var files: [ClipboardFile] = []
                    for file in item.files {
                        guard isCurrent() else { return nil }
                        let preview = try await persistence.previewImageFile(file, includeAnimation: false)
                        try appendImage(preview.image)
                        files.append(preview.file)
                    }
                    guard isCurrent() else { return nil }
                    updateFiles(files, for: item.id, replacing: item.files)
                }
            }
        } catch {
            guard isCurrent() else { return nil }
            let message = (error as? ClipboardStorageError) == .largeImage
                ? "The selected images are too large. Select fewer images and try again."
                : "An item is unavailable. Check your selection and try again."
            toasts.show(message, source: .notice, title: "Could Not Share Selection", style: .error)
            return nil
        }
        guard isCurrent(), canShareSelection, selectedItems.elementsEqual(selection, by: {
            $0.id == $1.id && $0.copiedAt == $1.copiedAt && $0.isConcealed == $1.isConcealed
        }) else { return nil }
        return contents
    }

    func pinSelection() async -> [(id: UUID, content: ClipboardPin)]? {
        guard canPinSelection else { return nil }
        let presentation = presentationID
        let ids = selectedIDs
        let selection = selectedItems
        func isCurrent() -> Bool {
            !Task.isCancelled && presentationID == presentation && selectedIDs == ids && !isSearching
        }

        // Prepare the entire selection before dismissing history or showing any windows.
        var pins: [(id: UUID, content: ClipboardPin)] = []
        for item in selection {
            guard isCurrent() else { return nil }
            guard let content = await pinContent(for: item, isCurrent: isCurrent) else {
                if isCurrent() {
                    toasts.show("An item is unavailable. Check your selection and try again.",
                                source: .notice, title: "Could Not Pin Selection", style: .error)
                }
                return nil
            }
            pins.append((item.id, content))
        }
        guard isCurrent(), canPinSelection, selectedItems.elementsEqual(selection, by: {
            $0.id == $1.id && $0.copiedAt == $1.copiedAt
        }) else { return nil }
        return pins
    }

    private func pinContent(for item: ClipboardItem, isCurrent: () -> Bool) async -> ClipboardPin? {
        if item.hasImagePreview {
            if previewID == item.id, let previewImage {
                return .image(previewImage, animated: previewAnimatedImage)
            }
            if let preview = await readPreview(for: item, isCurrent: isCurrent) {
                return .image(preview.image, animated: preview.animated)
            }
            // A readable image file can still be pinned as a file if decoding fails.
            guard item.kind == .file, !unavailableItems.contains(item.id) else { return nil }
        }
        if item.kind == .file {
            // An original can disappear after the panel's last availability check.
            if !item.hasImagePreview, !(await isMediaAvailable(item)) {
                if isCurrent() { unavailableItems.insert(item.id) }
                return nil
            }
            return .files(item.files)
        }
        // History summaries only carry the first 500 characters.
        let detail: ClipboardItem
        if let loaded = previewDetail(for: item) {
            detail = loaded
        } else {
            guard let loaded = try? await loadFullItem(item.id) else { return nil }
            detail = loaded
        }
        return detail.passwordMask == nil ? .text(detail.content) : .password(detail.content)
    }

    func start() async {
        guard !hasStarted else { return }
        hasStarted = true
        await load()
        resetSync()
        if !stopRequested { monitor.start() }
        monitor.setPaused(shouldPauseMonitoring)
        await refreshFileAvailability()
        if !stopRequested { startRetentionChecks() }
        requestImageOCRWork()
    }

    func stop() {
        pasteQueue.cancel()
        stopRequested = true
        resetSync()
        imageOCRTask?.cancel()
        cancelImageOCRSearchRefresh()
        monitor.stop()
        retentionTimer?.invalidate()
        retentionTimer = nil
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        wakeObserver = nil
    }

    func resumeMonitoring() {
        stopRequested = false
        resetSync()
        monitor.start()
        monitor.setPaused(shouldPauseMonitoring)
        startRetentionChecks()
        requestImageOCRWork()
    }

    private func load() async {
        isLoading = true
        do {
            let baseline = copyStatistics.isInitialized ? nil : try await persistence.historicalCopyCounts()
            let history = try await persistence.loadSettings()
            if let baseline {
                copyStatistics.initializeIfNeeded(with: baseline)
            }
            isPaused = history.isPaused
            retentionSettings = history.retention ?? .default
            needsRetentionReview = history.retention == nil
            storageBlocked = false
            storageError = nil
            if needsRetentionReview {
                let result = try await persistence.applyRetention(.default)
                if case .applied = result { needsRetentionReview = false }
            } else {
                try await persistence.apply([.maintenance])
            }
            try await refreshResults()
            historyCountsRevision = UUID()
        } catch {
            storageBlocked = true
            storageError = "Could not load history. \(error.localizedDescription) Collection is stopped. Retry after checking the history file."
        }
        isLoading = false
        if !storageBlocked { await refreshImageOCRStatus() }
    }

    func retryStorage() async {
        if storageBlocked {
            await load()
            resetSync()
            monitor.setPaused(shouldPauseMonitoring)
            requestImageOCRWork()
        } else {
            persist([])
            await saveTask?.value
        }
    }

    func setImageOCREnabled(_ enabled: Bool) async {
        await updateImageOCRSettings { try await $0.setImageOCREnabled(enabled) }
    }

    func startImageOCRBackfill() async {
        await updateImageOCRSettings { try await $0.startImageOCRBackfill() }
    }

    func setImageOCRBackfillPaused(_ paused: Bool) async {
        await updateImageOCRSettings { try await $0.setImageOCRBackfillPaused(paused) }
    }

    private func updateImageOCRSettings(
        _ update: (ClipboardPersistence) async throws -> ClipboardOCRStatus
    ) async {
        guard !isLoading, !storageBlocked, !isDebugMode, !isUpdatingImageOCRSettings else { return }
        isUpdatingImageOCRSettings = true
        imageOCRSettingsRevision += 1
        do {
            let wasEnabled = imageOCRStatus.isEnabled
            imageOCRStatus = try await update(persistence)
            imageOCRError = nil
            if wasEnabled && !imageOCRStatus.isEnabled {
                imageOCRTask?.cancel()
                requestImageOCRSearchRefresh()
            }
        } catch {
            imageOCRError = "Could not update image text search. \(error.localizedDescription)"
        }
        isUpdatingImageOCRSettings = false
        requestImageOCRWork()
    }

    func refreshImageOCRStatus() async {
        guard !isLoading, !storageBlocked, !isDebugMode, !isUpdatingImageOCRSettings else { return }
        let revision = imageOCRSettingsRevision
        do {
            let status = try await persistence.imageOCRStatus()
            if revision == imageOCRSettingsRevision, imageOCRStatus != status { imageOCRStatus = status }
        } catch {
            if revision == imageOCRSettingsRevision {
                imageOCRError = "Could not read image text search settings. \(error.localizedDescription)"
            }
        }
    }

    private var canRunImageOCR: Bool {
        hasStarted && !isLoading && !stopRequested && !storageBlocked && !isDebugMode
            && !isUpdatingImageOCRSettings && imageOCRStatus.isEnabled
    }

    private var historyIsBusy: Bool {
        isSearching || isLoadingMore || isLoadingBroaderMatches || isCopying || pasteQueue.isPasting
            || isApplyingRetention || !pendingMutations.isEmpty
    }

    private var canRunImageOCRBackfill: Bool {
        !historyIsBusy && !imageOCRStatus.isBackfillPaused && ContinuousClock.now >= imageOCRBackfillAfter
    }

    private func deferImageOCRBackfill() {
        imageOCRBackfillAfter = ContinuousClock.now + .milliseconds(350)
    }

    private func affectsImageOCR(_ mutation: ClipboardMutation) -> Bool {
        switch mutation {
        case .upsert(let item, _): item.image != nil
        case .deleteFingerprint(let fingerprint): fingerprint.hasPrefix("image:")
        case .delete, .clear, .maintenance: true
        default: false
        }
    }

    private func requestImageOCRWork() {
        guard canRunImageOCR else { return }
        imageOCRWorkRequested = true
        guard imageOCRTask == nil else { return }
        imageOCRTask = Task(priority: .utility) { [weak self] in
            guard let self else { return }
            defer {
                imageOCRTask = nil
                if imageOCRWorkRequested { requestImageOCRWork() }
            }
            imageOCRWorkRequested = false
            await runImageOCR()
        }
    }

    private func runImageOCR() async {
        do {
            while canRunImageOCR, !Task.isCancelled {
                if historyIsBusy {
                    try await Task.sleep(for: .milliseconds(250))
                    continue
                }
                let includeBackfill = canRunImageOCRBackfill
                guard let job = try await persistence.nextImageOCRJob(includeBackfill: includeBackfill) else {
                    await refreshImageOCRStatus()
                    guard !includeBackfill, imageOCRStatus.backfillRemaining > 0,
                          !imageOCRStatus.isBackfillPaused else { return }
                    try await Task.sleep(for: .milliseconds(250))
                    continue
                }
                guard canRunImageOCR, !Task.isCancelled else { return }
                if historyIsBusy || (job.isBackfill && !canRunImageOCRBackfill) {
                    try await Task.sleep(for: .milliseconds(250))
                    continue
                }
                let recognition = Task.detached(priority: .utility) { await ClipboardImageOCR.recognize(job.imageURL) }
                let result = await withTaskCancellationHandler {
                    await recognition.value
                } onCancel: {
                    recognition.cancel()
                }
                guard canRunImageOCR, !Task.isCancelled else { return }
                if try await persistence.finishImageOCR(result, for: job) {
                    switch result {
                    case .text(let text):
                        if isSearchingImageHistory, query.split(whereSeparator: \.isWhitespace).contains(where: {
                            text.localizedStandardContains($0)
                        }) {
                            requestImageOCRSearchRefresh()
                        }
                    case .unavailable:
                        markImageUnavailable(job.id)
                    case .failed:
                        imageOCRError = "Some images could not be recognized. Use Index Existing Images to retry."
                    }
                    if job.isBackfill { await refreshImageOCRStatus() }
                }
                try await Task.sleep(for: .milliseconds(150))
            }
        } catch is CancellationError {
            return
        } catch {
            imageOCRError = "Could not index images. \(error.localizedDescription)"
        }
    }

    private func withdrawUnavailableImage(_ id: UUID, image: ClipboardImage) async {
        guard !storageBlocked, !isDebugMode else { return }
        do {
            if try await persistence.invalidateImageOCR(id: id, image: image) {
                markImageUnavailable(id)
                requestImageOCRSearchRefresh()
            }
        } catch {
            imageOCRError = "Could not update image text search. \(error.localizedDescription)"
        }
    }

    private func markImageUnavailable(_ id: UUID) {
        guard items.contains(where: { $0.id == id }) else { return }
        unavailableItems.insert(id)
        missingPreviews.insert(id)
        thumbnails.remove(id)
        if previewID == id { clearPreview() }
    }

    private var isSearchingImageHistory: Bool {
        (filter == .all || filter == .images) && !ClipboardSearch(query).isEmpty
    }

    private func cancelImageOCRSearchRefresh() {
        imageOCRResultsDirty = false
        imageOCRRefreshTask?.cancel()
    }

    private func requestImageOCRSearchRefresh() {
        guard isSearchingImageHistory, !isDebugMode, !stopRequested, !storageBlocked, !isLoading else { return }
        imageOCRResultsDirty = true
        guard imageOCRRefreshTask == nil else { return }
        imageOCRRefreshTask = Task { [weak self] in
            guard let self else { return }
            defer {
                let needsRefresh = imageOCRResultsDirty
                imageOCRResultsDirty = false
                imageOCRRefreshTask = nil
                if needsRefresh { requestImageOCRSearchRefresh() }
            }
            do {
                while imageOCRResultsDirty && isSearchingImageHistory {
                    try await Task.sleep(for: .milliseconds(350))
                    guard isSearchingImageHistory, !storageBlocked, !isLoading, !isDebugMode else { return }
                    if historyIsBusy { continue }
                    imageOCRResultsDirty = false
                    queryGeneration += 1
                    try await refreshResults()
                }
            } catch is CancellationError {
                return
            } catch {
                imageOCRResultsDirty = false
                imageOCRError = "Could not refresh image text search. \(error.localizedDescription)"
            }
        }
    }

    func setPaused(_ paused: Bool) {
        guard canToggleCollection else { return }
        captureGeneration += 1
        isPaused = paused
        resetSync()
        monitor.setPaused(shouldPauseMonitoring)
        setNotice(nil)
        persist([.settings(isPaused: isPaused)])
        if !paused { requestClipboardAccessIfNeeded() }
    }

    func requestClipboardAccessIfNeeded() {
        guard !isDebugMode, !isLoading, !storageBlocked else { return }
        clipboardAccessDenied = pasteboard.accessBehavior == .alwaysDeny
        if clipboardAccessDenied { systemAccess.present(.clipboard) }
    }

    func applyRetention(_ settings: ClipboardRetention,
                        confirmed: ClipboardRetentionPlan? = nil) async -> ClipboardRetentionPlan? {
        guard !isDebugMode, !isLoading, !storageBlocked, !isApplyingRetention else { return nil }
        isApplyingRetention = true
        defer { isApplyingRetention = false }
        retentionError = nil
        await flush()
        guard pendingMutations.isEmpty, storageError == nil else {
            retentionError = "Save pending history changes before applying history limits."
            return nil
        }
        do {
            let result = try await persistence.applyRetention(settings, confirmed: confirmed)
            historyCountsRevision = UUID()
            switch result {
            case .confirmationRequired(let plan): return plan
            case .applied:
                retentionSettings = settings
                needsRetentionReview = false
                requestSync()
                try await refreshResults()
                if imageOCRStatus.isEnabled { requestImageOCRWork() }
            }
        } catch {
            retentionError = "Could not apply history limits. \(error.localizedDescription)"
        }
        return nil
    }

    func checkRetention() async {
        guard !stopRequested, !isDebugMode, !isLoading, !storageBlocked, !needsRetentionReview else { return }
        persist([.maintenance])
        await saveTask?.value
    }

    private func startRetentionChecks() {
        guard retentionTimer == nil else { return }
        retentionTimer = Timer.scheduledTimer(withTimeInterval: 3_600, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in await self?.checkRetention() }
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in await self?.checkRetention() }
        }
    }

    // Predict the opening filter on dismissal, then check it again on open.
    // The interval may have expired or the preference may have changed while hidden.
    private func resetPresentationFilters(at date: Date) -> Bool {
        let openingFilter: ClipboardFilter
        if let lastDismissal, filterPreferences.memory.retainsFilter(closedAt: lastDismissal.date, reopeningAt: date) {
            openingFilter = lastDismissal.filter
        } else {
            openingFilter = .all
        }
        guard !query.isEmpty || sourceFilter != nil || filter != openingFilter else { return false }
        isPreparingPresentation = true
        sourceFilter = nil
        query = ""
        filter = openingFilter
        isPreparingPresentation = false
        return true
    }

    func prepareForPresentation(at date: Date = .now) {
        savedSearch = nil
        restoredSearchOffset = nil
        recentSelectionIDs = nil
        let filtersChanged = resetPresentationFilters(at: date)
        lastDismissal = nil
        isPresented = true
        selectedID = filteredItems.first?.id
        copyError = nil
        if !isDebugMode {
            updateRetentionToast()
            updateStorageToast()
            presentPasswordHintIfNeeded()
        }
        presentationID = UUID()
        let status: String
        if reuseResultsForPresentation() {
            status = "reused"
        } else if (!filtersChanged && isSearching) || scheduleReload() {
            // A quick reopen can join the reset already in progress.
            // The current items may still belong to the previous search or type filter.
            selectsFirstResultOnReload = true
            status = "reload"
        } else {
            status = isDebugMode ? "debug" : "unavailable"
        }
        HistoryPerformance.signposter.emitEvent("History Presentation Result",
            "status=\(status, privacy: .public) references=\(self.resultReferences.count, privacy: .public)")
        Task { await refreshFileAvailability() }
    }

    private func reuseResultsForPresentation() -> Bool {
        guard !isLoading, !storageBlocked, !isDebugMode, !isSearching, !isApplyingRetention,
              storageError == nil, pendingMutations.isEmpty, publishedQuery.isEmpty,
              publishedResult?.generation == queryGeneration, publishedResult?.filter == filter,
              publishedResult?.source == sourceFilter else { return false }
        // Discard page loads from the previous viewport before reducing the loaded summaries.
        queryGeneration += 1
        publishedResult?.generation = queryGeneration
        loadedLimit = pageSize
        if items.count > pageSize {
            items = Array(items.prefix(pageSize))
            pruneCaches()
        }
        return true
    }

    func invalidatePresentation(at date: Date = .now) {
        savedSearch = nil
        restoredSearchOffset = nil
        jumpTarget = nil
        if isPresented {
            lastDismissal = (date, filter)
            isPresented = false
            selectsFirstResultOnReload = false
            // Restore the first page while hidden through the usual generation-checked read.
            if !stopRequested, !isDebugMode, !isLoading, !storageBlocked,
               resetPresentationFilters(at: date) {
                selectsFirstResultOnReload = scheduleReload()
            }
            autoRecycleUnavailableFilesIfNeeded(at: date)
        }
        presentationID = UUID()
        toasts.dismissTransient()
        toasts.dismiss(source: .password)
        systemAccess.dismiss()
    }

    private func autoRecycleUnavailableFilesIfNeeded(at date: Date) {
        guard !stopRequested, !isDebugMode, !isLoading, !storageBlocked, !needsRetentionReview,
              !isDeletingUnavailableFiles, retentionSettings.autoRecycleUnavailableFiles,
              lastAutoRecycleAt.map({ date.timeIntervalSince($0) >= autoRecycleInterval }) ?? true else { return }
        // Reserve the interval before queuing work so rapid dismissals cannot schedule another scan.
        lastAutoRecycleAt = date
        persist([.deleteUnavailableFiles])
    }

    #if DEBUG
    func setDebugMode(_ enabled: Bool) {
        guard isDebugMode != enabled else { return }
        pasteQueue.cancel()
        captureGeneration += 1
        debugItems = enabled ? ClipboardSamples.makeItems() : []
        isDebugMode = enabled
        resetSync()
        historyCountsRevision = UUID()
        if enabled {
            imageOCRTask?.cancel()
            cancelImageOCRSearchRefresh()
        }
        else { requestImageOCRWork() }
        queryGeneration += 1
        queryTask?.cancel()
        isSearching = false
        monitor.setPaused(shouldPauseMonitoring)
        clearPreview()
        setNotice(nil)
        toasts.dismissAll()
        systemAccess.dismiss()
        prepareForPresentation()
    }
    #endif

    func reconcileSelection() {
        copyError = nil
        selection.reconcile(with: selectionOrder, fallback: filteredItems.first?.id)
    }

    func select(_ id: UUID, command: Bool = false, shift: Bool = false) {
        selectsFirstResultOnReload = false
        let index = navigation
        selection.select(id, in: index.order, command: command, shift: shift, indexOf: { index.offsets[$0] })
        hydrateSelection()
        copyError = nil
    }

    func toggleMarks(_ ids: [UUID]) {
        guard !isSearching, !ids.isEmpty else { return }
        let order = selectionOrder
        guard Set(ids).isSubset(of: order) else { return }
        let next = markedIDs.isSuperset(of: ids) ? markedIDs.subtracting(ids) : markedIDs.union(ids)
        selectsFirstResultOnReload = false
        if next.isEmpty {
            selection.selectOnly(ids.first)
        } else {
            selection.selectMarked(order.filter { next.contains($0) })
            if let first = ids.first { selection.focus(first) }
        }
        hydrateSelection()
        copyError = nil
    }

    func toggleSelectionMark() {
        selectsFirstResultOnReload = false
        selection.toggleMark()
        copyError = nil
    }

    func hasRecentCopies(at date: Date = .now) -> Bool {
        !isDebugMode && recentCopies.batch(at: date).count > 1
    }

    func canSelectRecentCopies(at date: Date = .now) -> Bool {
        !isDebugMode && !isLoading && !isSearching && !isLoadingMore && !isSelectingRecentCopies
            && !isStorageBlocked && query.isEmpty && filter == .all && sourceFilter == nil
            && hasRecentCopies(at: date)
            && (recentSelectionIDs ?? recentCopies.batch(at: date)).count > 1
    }

    func selectRecentCopies() async {
        guard canSelectRecentCopies() else { return }
        let candidates = recentSelectionIDs ?? recentCopies.batch(at: .now)
        let presentation = presentationID
        isSelectingRecentCopies = true
        defer { isSelectingRecentCopies = false }
        // A burst may extend beyond the first page of history. Load it before selecting.
        while hasMoreItems && !Set(candidates).isSubset(of: Set(items.map(\.id))) {
            let previousCount = items.count
            await loadMore()
            guard presentationID == presentation, query.isEmpty, filter == .all, sourceFilter == nil,
                  !isDebugMode, !isLoading, !isStorageBlocked, !isSearching else { return }
            if items.count == previousCount { return }
        }
        let visibleIDs = Set(filteredItems.map(\.id))
        let available = candidates.filter { visibleIDs.contains($0) }
        guard available.count > 1 else { return }
        recentSelectionIDs = available
        selectsFirstResultOnReload = false
        selection.selectMarked(available)
        copyError = nil
    }

    func jumpToTime(of id: UUID) {
        guard !isSearching, !isLoading, !storageBlocked, !resultQuery.isEmpty, !query.isEmpty,
              navigation.referenceOffset(for: id) != nil else { return }
        let search = SavedSearch(query: query, level: searchLevel, selection: selection, offset: viewport.offset)
        moveSelection(to: id)
        searchText = ""
        scheduleReload(jumpingTo: id, search: search)
    }

    func returnToSearch() {
        guard canReturnToSearch, let savedSearch else { return }
        searchText = savedSearch.query
        selectsFirstResultOnReload = false
        selection = savedSearch.selection
        scheduleReload(search: savedSearch)
        if isDebugMode {
            reconcileSelection()
            finishSearchReturn()
        }
    }

    private func finishSearchReturn() {
        guard let savedSearch, !query.isEmpty else { return }
        restoredSearchOffset = savedSearch.offset
        self.savedSearch = nil
    }

    func moveSelection(to id: UUID, extending: Bool = false) {
        let index = navigation
        guard index.offsets[id] != nil else { return }
        selectsFirstResultOnReload = false
        selection.move(to: id, in: index.order, extending: extending, indexOf: { index.offsets[$0] })
        hydrateSelection()
        copyError = nil
    }

    func moveSelection(by offset: Int, extending: Bool = false) {
        let index = navigation
        let order = index.order
        guard !order.isEmpty else { return }
        selectsFirstResultOnReload = false
        let current = selectedID.flatMap { index.offsets[$0] } ?? (offset > 0 ? -1 : order.count)
        if offset > 0, current + offset >= order.count, canLoadBroaderMatches {
            let generation = queryGeneration
            navigationTask = Task { [weak self] in
                guard let self else { return }
                await loadBroaderMatches()
                guard generation == queryGeneration else { return }
                let expanded = selectionOrder
                guard expanded.count > order.count else { return }
                moveSelection(to: expanded[min(current + offset, expanded.count - 1)], extending: extending)
            }
            return
        }
        moveSelection(to: order[min(max(current + offset, 0), order.count - 1)], extending: extending)
    }

    private func hydrateSelection() {
        guard !isDebugMode else { return }
        let loaded = historySummaries
        guard !selectedIDs.allSatisfy({ loaded[$0] != nil }) else { return }
        let index = navigation
        let missing = selectedIDs.filter { loaded[$0] == nil }.compactMap(index.referenceOffset)
        guard let first = missing.min(), let last = missing.max() else { return }
        navigationTask = Task { await loadHistory(in: first..<(last + 1)) }
    }

    func delete(_ id: UUID) {
        deleteItems([id])
    }

    func deleteItems(_ ids: Set<UUID>) {
        guard !isDebugMode, !storageBlocked, !isLoading, !isCopying else { return }
        let loaded = Set(items.map(\.id))
        if !ids.isSubset(of: loaded) {
            let indices = resultReferences.indices.filter { ids.contains(resultReferences[$0].id) }
            guard let first = indices.first, let last = indices.last else { return }
            let generation = queryGeneration
            navigationTask = Task {
                await loadHistory(in: first..<(last + 1))
                guard generation == queryGeneration, ids.isSubset(of: Set(items.map(\.id))) else { return }
                deleteItems(ids)
            }
            return
        }
        removeFromHistory(items.filter { ids.contains($0.id) })
    }

    func deleteFromManagement(_ ids: Set<UUID>) async throws {
        // A different filter or a distant page can hide any of these IDs in the paste panel.
        guard !ids.isEmpty, canToggleCollection, !isCopying else { throw CocoaError(.fileWriteUnknown) }
        let deleted = try await persistence.summaries(for: Array(ids))
        guard canToggleCollection, !isCopying, deleted.count == ids.count else { throw CocoaError(.fileReadNoSuchFile) }
        removeFromHistory(Array(deleted.values))
        await saveTask?.value
        if storageError != nil { throw CocoaError(.fileWriteUnknown) }
    }

    private func removeFromHistory(_ deleted: [ClipboardItem]) {
        guard !deleted.isEmpty else { return }
        let ids = Set(deleted.map(\.id))
        if pasteQueue.entries.contains(where: { ids.contains($0.id) }) { pasteQueue.cancel() }
        let index = items.firstIndex(where: { ids.contains($0.id) }) ?? 0
        let cutoff = Date()
        for item in deleted { deletionCutoffs[item.fingerprint] = cutoff }
        let pendingCapture = captureTask
        Task { [weak self] in
            await pendingCapture?.value
            for item in deleted where self?.deletionCutoffs[item.fingerprint] == cutoff {
                self?.deletionCutoffs[item.fingerprint] = nil
            }
        }
        let previousCount = resultReferences.count
        items.removeAll { ids.contains($0.id) }
        resultReferences.removeAll { ids.contains($0.id) }
        let fallback = items.isEmpty ? nil : items[min(index, items.count - 1)].id
        selection.reconcile(with: selectionOrder, fallback: fallback)
        for item in deleted {
            let id = item.id
            thumbnails.remove(id)
            if previewID == id { clearPreview() }
            missingPreviews.remove(id)
            unavailableItems.remove(id)
        }
        reconcileSelection()
        totalCount = max(0, totalCount - deleted.count)
        matchingCount = max(0, matchingCount - (previousCount - resultReferences.count))
        persist(deleted.map { .deleteFingerprint($0.fingerprint) })
    }

    func deleteUnavailableFiles() async {
        guard !isDebugMode, !storageBlocked, !isLoading, !isDeletingUnavailableFiles else { return }
        isDeletingUnavailableFiles = true
        defer { isDeletingUnavailableFiles = false }
        // Finish existing captures so an older capture cannot restore a removed entry.
        await flush()
        guard !isDebugMode, !storageBlocked, storageError == nil else { return }
        persist([.deleteUnavailableFiles])
        await saveTask?.value
        guard storageError == nil else { return }
        await refreshFileAvailability()
        setNotice("Unavailable file entries removed.", style: .success)
    }

    func clearHistory() {
        guard !isDebugMode, !storageBlocked, !isLoading else { return }
        savedSearch = nil
        restoredSearchOffset = nil
        pasteQueue.cancel()
        captureGeneration += 1
        recentCopies = ClipboardRecentCopies()
        recentSelectionIDs = nil
        deletionCutoffs = [:]
        monitor.checkpoint()
        items = []
        resultReferences = []
        publishedQuery = ""
        failedHistoryIDs = []
        historyRevision = UUID()
        totalCount = 0
        matchingCount = 0
        imageStorageBytes = 0
        selectedDetail = nil
        thumbnails.removeAll()
        clearPreview()
        missingPreviews = []
        unavailableItems = []
        selectedID = nil
        setNotice(nil)
        copyError = nil
        persist([.clear])
    }

    @discardableResult
    func copySelection(separator: ClipboardTextSeparator = .newline, reversed: Bool = false,
                       mergeLayout: ClipboardImageMergeLayout? = nil,
                       mergeStyle: ClipboardImageMergeStyle = .init()) async -> Bool {
        guard !pasteQueue.isPasting else { return false }
        if mergeLayout != nil, !canMergeSelection || !canCopySelection || isSearching || storageBlocked { return false }
        pasteQueue.cancel()
        return await copyItems(separator: separator, reversed: reversed,
                               mergeLayout: mergeLayout, mergeStyle: mergeStyle)
    }

    @discardableResult
    func copyItem(_ id: UUID, isCurrent: () -> Bool = { true }) async -> Bool {
        await copyItems([id], requestIsCurrent: isCurrent)
    }

    @discardableResult
    func copyImagePreviewText(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        return copyWithoutRecording(failure: "Could not copy the selected image text.") {
            $0.setString(text, forType: .string)
        }
    }

    @discardableResult
    func copyShareImage(_ png: Data) -> Bool {
        guard !png.isEmpty else { return false }
        return copyWithoutRecording(failure: "Could not copy the share image.") {
            $0.setData(png, forType: .png)
        }
    }

    private func copyWithoutRecording(failure: String, write: (NSPasteboard) -> Bool) -> Bool {
        guard !isCopying, !pasteQueue.isPasting else { return false }
        pasteQueue.cancel()
        copiedChangeCount = nil
        pasteboard.clearContents()
        let copied = write(pasteboard)
        monitor.checkpoint()
        copyError = copied ? nil : failure
        return copied
    }

    private func writeText(_ text: String, concealed: Bool) throws {
        let representation = NSPasteboardItem()
        guard representation.setString(text, forType: .string),
              !concealed || representation.setData(Data(), forType: .concealed) else {
            throw CocoaError(.fileWriteUnknown)
        }
        pasteboard.clearContents()
        guard pasteboard.writeObjects([representation]) else { throw CocoaError(.fileWriteUnknown) }
        copiedChangeCount = pasteboard.changeCount
    }

    func copyTextSelection(_ text: String) -> Bool {
        guard let original = selectableTextItem, !isCopying, !pasteQueue.isPasting, !text.isEmpty else { return false }
        guard text.contains(where: { !$0.isWhitespace }) else {
            copyError = "Select at least one non-space character."
            return false
        }
        guard text.dropFirst(retentionSettings.maximumTextCharacters).isEmpty else {
            copyError = "Select up to \(retentionSettings.maximumTextCharacters.formatted()) characters."
            return false
        }
        var item = ClipboardItem.text(text, source: original.source, at: .now)
        item.deviceID = syncPreferences.deviceID
        item.isConcealed = original.isConcealed
        guard !captureFilters.excludesApp(item.source.bundleIdentifier),
              !captureFilters.skipPasswords || item.passwordMask == nil else {
            copyError = "Your privacy settings exclude this selection from history."
            return false
        }
        pasteQueue.cancel()
        copiedChangeCount = nil
        defer { monitor.checkpoint() }
        do {
            try writeText(text, concealed: item.isConcealed == true)
        } catch {
            copyError = "Could not copy the selected text."
            return false
        }
        query = ""
        if let kind = filter.kind, kind != item.kind { filter = .all }
        insert(item, isExternalCopy: false)
        selectedID = items.first?.id
        // The save can reuse a duplicate ID outside the current page. Have an immediate
        // Return wait for that same refresh before resolving the normal paste target.
        selectsFirstResultOnReload = true
        isSearching = true
        return true
    }

    private func copyItems(_ requestedIDs: [UUID]? = nil, separator: ClipboardTextSeparator = .newline,
                           reversed: Bool = false, mergeLayout: ClipboardImageMergeLayout? = nil,
                           mergeStyle: ClipboardImageMergeStyle = .init(),
                           requestIsCurrent: () -> Bool = { true }) async -> Bool {
        guard !isDebugMode, !isCopying, !isLoading else { return false }
        copiedChangeCount = nil
        isCopying = true
        defer { isCopying = false }
        let presentation = presentationID
        let clipboardSnapshot = pasteboard.changeCount
        // Keep Paste available while searching, but resolve the latest results before copying.
        while isSearching {
            let generation = queryGeneration
            await queryTask?.value
            await saveTask?.value
            guard !Task.isCancelled, requestIsCurrent(), presentationID == presentation, !isDebugMode,
                  storageError == nil, pasteboard.changeCount == clipboardSnapshot else { return false }
            if generation == queryGeneration && isSearching { return false }
        }
        guard !Task.isCancelled, presentationID == presentation, !isDebugMode else { return false }
        let selectionSnapshot = selectedIDs
        var ids = requestedIDs ?? selectionOrder.filter { selectedIDs.contains($0) }
        if reversed { ids.reverse() }
        guard !ids.isEmpty else { return false }
        let generation = queryGeneration
        func isCurrent() -> Bool {
            !Task.isCancelled && requestIsCurrent() && pasteboard.changeCount == clipboardSnapshot
                && presentationID == presentation && generation == queryGeneration && !isDebugMode
                && (requestedIDs != nil || selectedIDs == selectionSnapshot)
        }
        var fullItems: [ClipboardItem] = []
        var failingItem: ClipboardItem?
        do {
            await saveTask?.value
            guard isCurrent() else { return false }
            for id in ids {
                let fullItem = try await loadFullItem(id)
                guard isCurrent() else { return false }
                guard let fullItem else {
                    copyError = "An item is no longer available. Select the items again."
                    return false
                }
                fullItems.append(fullItem)
            }
            guard let first = fullItems.first else { return false }
            if mergeLayout == nil, fullItems.count > 1, !ClipboardBatch.canCombine(fullItems) {
                copyError = ClipboardBatch.unsupportedMessage
                return false
            }
            failingItem = first
            switch (mergeLayout, first.kind) {
            case (let layout?, _):
                let merged = try await persistence.mergedImage(fullItems, layout: layout, style: mergeStyle)
                guard isCurrent() else {
                    try await persistence.discardImportedImage(merged.item)
                    return false
                }
                pasteboard.clearContents()
                guard pasteboard.setData(merged.png, forType: .png) else {
                    monitor.checkpoint()
                    copyError = "Could not write the merged image to the clipboard."
                    try await persistence.discardImportedImage(merged.item)
                    return false
                }
                copiedChangeCount = pasteboard.changeCount
                monitor.checkpoint()
                for (item, file) in zip(fullItems.filter({ $0.kind == .file }), merged.files) {
                    updateFiles([file], for: item.id, replacing: item.files)
                }
                query = ""
                sourceFilter = nil
                if filter == .files { filter = .images }
                insert(merged.item, isExternalCopy: false)
                let mergeGeneration = queryGeneration
                await saveTask?.value
                // The database may reuse an existing ID, including one outside the previous filter.
                if !Task.isCancelled, presentationID == presentation, mergeGeneration == queryGeneration,
                   selectedIDs == selectionSnapshot.intersection(items.map(\.id)),
                   let result = items.first(where: { $0.fingerprint == merged.item.fingerprint }) {
                    selectedID = result.id
                }
                return true
            case (nil, .image):
                var images: [NSPasteboardItem] = []
                for item in fullItems {
                    failingItem = item
                    guard let image = item.image else { throw ClipboardStorageError.missingImage }
                    let data = try await persistence.imageData(image)
                    guard isCurrent() else { return false }
                    let representation = NSPasteboardItem()
                    let type: NSPasteboard.PasteboardType = image.isGIF ? .gifImage : .png
                    guard representation.setData(data, forType: type) else { throw CocoaError(.fileWriteUnknown) }
                    images.append(representation)
                }
                guard isCurrent() else { return false }
                pasteboard.clearContents()
                guard pasteboard.writeObjects(images) else { throw CocoaError(.fileWriteUnknown) }
                copiedChangeCount = pasteboard.changeCount
            case (nil, .file):
                try ClipboardFileAccess.withResolvedFiles(fullItems.flatMap(\.files)) { urls, updatedFiles in
                    pasteboard.clearContents()
                    guard pasteboard.writeObjects(urls as [NSURL]) else { throw CocoaError(.fileWriteUnknown) }
                    copiedChangeCount = pasteboard.changeCount
                    var offset = 0
                    for item in fullItems {
                        let end = offset + item.files.count
                        updateFiles(Array(updatedFiles[offset..<end]), for: item.id, replacing: item.files)
                        offset = end
                    }
                }
            default:
                let text = fullItems.map(\.content).joined(separator: separator.value)
                try writeText(text, concealed: fullItems.contains { $0.isConcealed == true })
            }
            monitor.checkpoint()
            let now = Date()
            copyStatistics.recordEvent(at: now)
            var mutations: [ClipboardMutation] = []
            var recents: [ClipboardItem] = []
            for (index, item) in fullItems.enumerated() {
                let copiedAt = now.addingTimeInterval(-Double(index) * 0.001)
                if var recent = items.first(where: { $0.id == item.id }) {
                    recent.copiedAt = copiedAt
                    recents.append(recent)
                }
                mutations.append(.touch(item.id, copiedAt))
                unavailableItems.remove(item.id)
            }
            let copiedIDs = Set(ids)
            items.removeAll { copiedIDs.contains($0.id) }
            items.insert(contentsOf: recents, at: 0)
            persist(mutations)
            copyError = nil
            return true
        } catch {
            if mergeLayout != nil {
                guard isCurrent() else { return false }
                switch error as? ClipboardStorageError {
                case .largeImage:
                    copyError = "The merged image exceeds 40 million pixels or 20 MiB. Select fewer images or try another layout."
                case .imageBudget:
                    copyError = ClipboardStorageError.imageBudget.localizedDescription
                default:
                    copyError = "Could not merge the selected images. Check that every image is readable."
                }
                return false
            }
            monitor.checkpoint()
            if fullItems.count == 1, let item = failingItem, item.kind == .file || item.kind == .image {
                unavailableItems.insert(item.id)
                if let image = item.image, case .missingImage? = error as? ClipboardStorageError {
                    await withdrawUnavailableImage(item.id, image: image)
                }
            }
            copyError = failingItem?.kind == .file
                ? "A file is unavailable. Copy the original files again or remove the unavailable entry."
                : "Could not copy this item. \(error.localizedDescription)"
            return false
        }
    }

    @discardableResult
    private func updateFiles(_ files: [ClipboardFile], for id: UUID, replacing original: [ClipboardFile],
                             persistChanges: Bool = true) -> Bool {
        guard let index = items.firstIndex(where: { $0.id == id }), items[index].files == original,
              files != original else { return false }
        items[index].files = files
        items[index].content = files.map(\.path).joined(separator: "\n")
        items[index].title = Self.fileTitle(files)
        items[index].fingerprint = Self.fileFingerprint(files)
        if selectedDetail?.id == id { selectedDetail = items[index] }
        if persistChanges { persist([.upsert(items[index])]) }
        return true
    }

    func loadThumbnail(for item: ClipboardItem, entry: HistoryThumbnails.Entry? = nil) async {
        guard item.hasImagePreview else { return }
        let entry = entry ?? thumbnails.entry(for: item, keeping: selectedID)
        await thumbnails.load(entry) { [self] in
            do {
                return try await historyImage(item, thumbnail: true, refreshFile: true)
            } catch {
                let available = await isMediaAvailable(item)
                if !Task.isCancelled, !available, historySummaries[item.id]?.copiedAt == item.copiedAt {
                    unavailableItems.insert(item.id)
                    if let image = item.image { await withdrawUnavailableImage(item.id, image: image) }
                }
                return nil
            }
        }
    }

    func imageData(for image: ClipboardImage) async throws -> Data {
        try await persistence.imageData(image)
    }

    func imageToSave(for item: ClipboardItem) -> ClipboardImage? {
        guard item.kind == .image, !isDebugMode, !unavailableItems.contains(item.id) else { return nil }
        return item.image
    }

    // Resolve again on click. The original may have moved or disappeared since the preview opened.
    func revealFiles(for item: ClipboardItem, inFinder reveal: ([URL]) -> Void) throws {
        guard !isDebugMode, item.kind == .file, !item.files.isEmpty else { return }
        do {
            try ClipboardFileAccess.withResolvedFiles(item.files) { urls, files in
                updateFiles(files, for: item.id, replacing: item.files)
                unavailableItems.remove(item.id)
                reveal(urls)
            }
        } catch {
            unavailableItems.insert(item.id)
            throw error
        }
    }

    // Hovering and sharing summaries need the untruncated content without
    // replacing the selected detail used for paste and pin actions.
    func loadHoverDetail(for item: ClipboardItem) async -> ClipboardItem? {
        guard !isDebugMode else { return item }
        let presentation = presentationID
        guard let detail = try? await loadFullItem(item.id), !Task.isCancelled,
              presentationID == presentation, detail.copiedAt == item.copiedAt else { return nil }
        return detail
    }

    func loadPreview(for item: ClipboardItem?) async {
        guard !Task.isCancelled else { return }
        #if DEBUG
        if isDebugMode {
            clearPreview()
            if let item, item.hasImagePreview {
                previewID = item.id
                previewImage = ClipboardSamples.image
            }
            return
        }
        #endif
        guard let item, item.hasImagePreview else {
            clearPreview()
            return
        }
        guard previewID != item.id || previewImage == nil else { return }
        clearPreview()
        previewID = item.id
        missingPreviews.remove(item.id)
        let requestID = previewRequestID
        let presentation = presentationID
        guard let preview = await readPreview(for: item, isCurrent: {
            previewRequestID == requestID && presentationID == presentation
        }) else { return }
        previewImage = preview.image
        previewAnimatedImage = preview.animated
    }

    // Batch pins need the same bitmap and GIF as the preview without changing the focused row.
    private func readPreview(for item: ClipboardItem, isCurrent: () -> Bool) async -> (image: NSImage, animated: NSImage?)? {
        do {
            let preview: CGImage
            var animatedData: Data?
            if let image = item.image {
                preview = try await persistence.previewImage(image)
                if image.isGIF, !Task.isCancelled, isCurrent() {
                    animatedData = try? await persistence.imageData(image)
                }
            } else if let file = item.imageFile {
                let result = try await persistence.previewImageFile(file)
                guard !Task.isCancelled, isCurrent() else { return nil }
                updateFiles([result.file], for: item.id, replacing: item.files)
                preview = result.image
                animatedData = result.animatedData
            } else {
                return nil
            }
            guard !Task.isCancelled, isCurrent() else { return nil }
            let still = NSImage(cgImage: preview, size: NSSize(width: preview.width, height: preview.height))
            if let animatedData, let image = NSImage(data: animatedData), image.representations.contains(where: {
                guard let bitmap = $0 as? NSBitmapImageRep else { return false }
                return (bitmap.value(forProperty: .frameCount) as? Int ?? 0) > 1
            }) {
                return (still, image)
            }
            return (still, nil)
        } catch {
            let available = await isMediaAvailable(item)
            guard !Task.isCancelled, isCurrent() else { return nil }
            missingPreviews.insert(item.id)
            if !available {
                unavailableItems.insert(item.id)
                if let image = item.image { await withdrawUnavailableImage(item.id, image: image) }
            }
            return nil
        }
    }

    private func isMediaAvailable(_ item: ClipboardItem) async -> Bool {
        if let image = item.image { return await persistence.hasImage(image) }
        let files = item.files
        return await Task.detached(priority: .utility) { ClipboardFileAccess.areAvailable(files) }.value
    }

    private func clearPreview() {
        previewRequestID = UUID()
        previewID = nil
        previewImage = nil
        previewAnimatedImage = nil
    }

    func refreshFileAvailability() async {
        fileAvailabilityGeneration += 1
        let generation = fileAvailabilityGeneration
        let fileItems = items.filter { $0.kind == .file }
        guard !fileItems.isEmpty else { return }
        let result = await Task.detached(priority: .utility) {
            Dictionary(uniqueKeysWithValues: fileItems.map { item in
                (item.id, try? ClipboardFileAccess.withResolvedFiles(item.files) { _, updated in updated })
            })
        }.value
        guard fileAvailabilityGeneration == generation else { return }
        var changed = false
        let currentIDs = Set(items.map(\.id))
        let imageFileIDs = Set(fileItems.filter(\.hasImagePreview).map(\.id))
        for item in fileItems where currentIDs.contains(item.id) {
            let id = item.id
            if let updated = result[id] ?? nil {
                changed = updateFiles(updated, for: id, replacing: item.files, persistChanges: false) || changed
                unavailableItems.remove(id)
            } else {
                unavailableItems.insert(id)
                if imageFileIDs.contains(id) {
                    thumbnails.remove(id)
                    if previewID == id { clearPreview() }
                    missingPreviews.insert(id)
                }
            }
        }
        if changed {
            let refreshed = items.filter { item in fileItems.contains { $0.id == item.id && $0.files != item.files } }
            persist(refreshed.map { .upsert($0) })
        }
    }

    private var canSync: Bool {
        hasStarted && !stopRequested && !isLoading && !shouldPauseMonitoring && syncPreferences.isEnabled
    }

    private var syncAccount: ClipboardSyncAccount? {
        guard canSync else { return nil }
        return syncPreferences.account(for: syncDrive.identityToken())
    }

    private var syncTarget: ClipboardSyncTarget? {
        guard let account = syncAccount else { return nil }
        return ClipboardSyncTarget(accountID: account.id, skipPasswords: captureFilters.skipPasswords)
    }

    private func resetSync() {
        monitor.skipsUniversalClipboard = syncPreferences.isEnabled
        syncTask?.cancel()
        syncRequested = false
        syncTimer?.invalidate()
        syncTimer = nil
        if let identityObserver { NotificationCenter.default.removeObserver(identityObserver) }
        identityObserver = nil
        syncError = nil
        guard canSync else { return }
        identityObserver = NotificationCenter.default.addObserver(
            forName: .NSUbiquityIdentityDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.resetSync() }
        }
        syncTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.requestSync() }
        }
        requestSync()
    }

    private func requestSync() {
        guard canSync else { return }
        syncRequested = true
        guard syncTask == nil else { return }
        syncTask = Task(priority: .utility) { [weak self] in
            guard let self else { return }
            defer {
                syncTask = nil
                if syncRequested { requestSync() }
            }
            while syncRequested, !Task.isCancelled, canSync {
                syncRequested = false
                guard let account = syncAccount else {
                    syncError = ClipboardSyncError.noAccount.localizedDescription
                    return
                }
                let result = await syncDrive.exchange(in: account, persistence: persistence,
                    device: syncPreferences.currentDevice(), skipPasswords: captureFilters.skipPasswords,
                    excludedApps: Set(captureFilters.excludedApps.map(\.id)))
                if !Task.isCancelled {
                    syncPreferences.updateDevices(result.deviceNames)
                    syncError = result.error
                }
                if result.changed, !stopRequested, !isDebugMode {
                    if result.receivedPassword {
                        captureFilters.recordPasswordDetection()
                        presentPasswordHintIfNeeded()
                    }
                    historyCountsRevision = UUID()
                    persist([])
                    requestImageOCRWork()
                }
            }
        }
    }

    func syncNow() async {
        requestSync()
        while let task = syncTask { await task.value }
    }

    private func enqueue(_ capture: ClipboardCapture) {
        guard !isDebugMode else { return }
        deferImageOCRBackfill()
        pasteQueue.cancel()
        let previous = captureTask
        let generation = captureGeneration
        let target = syncTarget
        captureTask = Task { [weak self] in
            await previous?.value
            guard let self, generation == captureGeneration, !isPaused, !storageBlocked else { return }
            do {
                var item: ClipboardItem
                switch capture {
                case let .text(text, source, date, isConcealed):
                    var entry = ClipboardItem.text(text, source: source, at: date)
                    if isConcealed { entry.isConcealed = true }
                    item = entry
                case let .image(data, source, date):
                    item = try await persistence.importImage(data, source: source, at: date)
                case let .files(files, source, date):
                    item = ClipboardItem(kind: .file, title: Self.fileTitle(files), content: files.map(\.path).joined(separator: "\n"),
                                         source: source, copiedAt: date, fingerprint: Self.fileFingerprint(files), files: files)
                }
                let deletedAfterCapture = deletionCutoffs[item.fingerprint].map { item.copiedAt <= $0 } ?? false
                guard generation == captureGeneration, !isPaused, !deletedAfterCapture else {
                    if item.image != nil { try await persistence.discardImportedImage(item) }
                    return
                }
                if item.image != nil, !needsRetentionReview,
                   let budget = retentionSettings.maximumImageBytes, item.imageByteCount > budget {
                    try await persistence.discardImportedImage(item)
                    setNotice(ClipboardStorageError.imageBudget.localizedDescription)
                    return
                }
                item.deviceID = syncPreferences.deviceID
                insert(item, sync: target)
            } catch {
                if generation == captureGeneration { setNotice(error.localizedDescription) }
            }
        }
    }

    private func insert(_ item: ClipboardItem, isExternalCopy: Bool = true, sync: ClipboardSyncTarget? = nil) {
        copyStatistics.recordEvent(at: item.copiedAt)
        var recent = item
        if let existing = items.firstIndex(where: { $0.fingerprint == item.fingerprint }) {
            let previous = items.remove(at: existing)
            recent.id = previous.id
            if previous.isConcealed == true { recent.isConcealed = true }
        }
        // Only external captures enter a batch; pasting old history also updates copiedAt.
        if isExternalCopy { recentCopies.record(recent.id, at: recent.copiedAt) }
        let restoredImage = recent.image != nil && (unavailableItems.contains(recent.id) || missingPreviews.contains(recent.id))
        if recent.kind == .file || restoredImage {
            if recent.kind == .file { fileAvailabilityGeneration += 1 }
            unavailableItems.remove(recent.id)
            missingPreviews.remove(recent.id)
            thumbnails.remove(recent.id)
            if previewID == recent.id { clearPreview() }
        }
        items.insert(recent, at: 0)
        setNotice(nil)
        if isExternalCopy, recent.passwordMask != nil {
            captureFilters.recordPasswordDetection()
            presentPasswordHintIfNeeded()
        }
        reconcileSelection()
        let target = sync.flatMap { $0.accountID == syncAccount?.id ? $0 : nil }
        persist([.upsert(recent, sync: target)] + (item.image == nil ? [] : [.completeImageImport(item.id)]))
    }

    private func pruneCaches() {
        let ids = Set(items.map(\.id))
        thumbnails.removeAll { !ids.contains($0) }
        if let previewID, !ids.contains(previewID) { clearPreview() }
        missingPreviews.formIntersection(ids)
        unavailableItems.formIntersection(ids)
    }

    private func presentPasswordHintIfNeeded() {
        guard isPresented, !isDebugMode, captureFilters.takePasswordHint() else { return }
        let storage = syncPreferences.isEnabled && !captureFilters.skipPasswords
            ? "iCloud syncs the full text, even when masked."
            : "History stores the full text on this Mac. Masking only changes what you see."
        toasts.show("\(storage) You can skip future passwords in Settings → Privacy.",
                    source: .password, title: "Possible Password Detected", style: .warning, action: .reviewHistory)
    }

    private func setNotice(_ message: String?, style: PasketToast.Style = .warning) {
        notice = message
        toasts.show(message, source: .notice,
                    title: style == .success ? "Cleanup Complete" : "Clipboard Notice", style: style)
    }

    private func updateStorageToast() {
        toasts.show(storageError, source: .storage, title: "History Storage Needs Attention",
                    style: .error, action: .retryStorage)
    }

    private func updateRetentionToast() {
        toasts.show(needsRetentionReview
                    ? "Review history limits to enable automatic cleanup. Your existing history has been kept." : nil,
                    source: .retention, title: "Review History Limits",
                    style: .information, action: .reviewHistory)
    }

    private func persist(_ mutations: [ClipboardMutation]) {
        guard !storageBlocked else { return }
        cancelImageOCRSearchRefresh()
        pendingMutations.append(contentsOf: mutations)
        queryGeneration += 1
        let previousSave = saveTask
        saveTask = Task { [weak self, persistence] in
            await previousSave?.value
            guard let self else { return }
            let batch = pendingMutations
            do {
                if !batch.isEmpty {
                    try await persistence.apply(batch)
                    historyCountsRevision = UUID()
                    pendingMutations.removeFirst(batch.count)
                    requestSync()
                }
                storageError = nil
                if pendingMutations.isEmpty { try await refreshResults() }
                if imageOCRStatus.isEnabled, batch.contains(where: affectsImageOCR) { requestImageOCRWork() }
            } catch {
                isSearching = false
                storageError = "History could not be saved. Changes may be lost after quitting. \(error.localizedDescription)"
            }
        }
    }

    @discardableResult
    private func scheduleReload(jumpingTo id: UUID? = nil, search: SavedSearch? = nil) -> Bool {
        jumpTarget = id
        savedSearch = search
        restoredSearchOffset = nil
        guard hasStarted, !isLoading, !storageBlocked, !isDebugMode, !isPreparingPresentation else { return false }
        deferImageOCRBackfill()
        cancelImageOCRSearchRefresh()
        loadedLimit = pageSize
        resetsLoadedResults = true
        queryGeneration += 1
        let generation = queryGeneration
        queryTask?.cancel()
        isSearching = true
        // Enqueue the persistence read before SwiftUI processes the input change.
        queryTask = Task.immediate { [weak self] in
            guard let self else { return }
            if !pendingMutations.isEmpty { await saveTask?.value }
            guard !Task.isCancelled, generation == queryGeneration else { return }
            guard pendingMutations.isEmpty else { isSearching = false; return }
            do {
                try await refreshResults()
                if generation == queryGeneration { await refreshFileAvailability() }
            }
            catch is CancellationError { }
            catch { if generation == queryGeneration { storageError = "Could not search history. \(error.localizedDescription)" } }
            if generation == queryGeneration { isSearching = false }
        }
        return true
    }

    private func refreshResults(expanding: Bool = false) async throws {
        let generation = queryGeneration
        let requestedQuery = query
        let requestedFilter = filter
        let requestedSource = sourceFilter
        let normalizedQuery = requestedQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let resets = resetsLoadedResults
        // Either side of a timestamp jump can be many pages into the list.
        let jumpIDs: Set<UUID> = savedSearch == nil ? [] : selectedIDs
        let initialLevel = normalizedQuery.isEmpty ? .literal : savedSearch?.level ?? ClipboardSearch.Level.literal
        var level = resets ? initialLevel : searchLevel
        if expanding, let next = level.next { level = next }
        let previousCount = expanding ? resultReferences.count : 0
        let limit = expanding ? loadedLimit + pageSize : loadedLimit
        var snapshot: ClipboardResultSnapshot
        repeat {
            snapshot = try await persistence.resultSnapshot(query: requestedQuery, filter: requestedFilter,
                source: requestedSource, limit: limit,
                retainingIDs: resets ? jumpIDs : Set(items.map(\.id)), level: level)
            #if PASKET_BENCHMARK
            RenderProbe.active?.matcherEvaluations += snapshot.matcherEvaluations
            #endif
            guard generation == queryGeneration, !isDebugMode else { return }
            if normalizedQuery.isEmpty || snapshot.references.count > previousCount || level.next == nil { break }
            level = level.next!
        } while true
        let page = snapshot.page
        guard generation == queryGeneration, !isDebugMode else { return }
        // Publish the selected item's full metadata together with the result summaries.
        // If navigation changes during the read, resolve the latest selection first.
        var detail: ClipboardItem?
        while true {
            let previousSelection = selectedID
            let selectsFirst = selectsFirstResultOnReload
            let candidates = resets ? page.items.map(\.id) : snapshot.references.map(\.id)
            let nextSelection = selectsFirst ? page.items.first?.id
                : (candidates.first(where: { $0 == previousSelection }) ?? page.items.first?.id)
            if let nextSelection {
                detail = try await persistence.item(nextSelection)
            } else {
                detail = nil
            }
            guard generation == queryGeneration, !isDebugMode else { return }
            if selectedID == previousSelection, selectsFirstResultOnReload == selectsFirst { break }
        }
        items = page.items
        searchLevel = level
        loadedLimit = max(loadedLimit, min(limit, snapshot.references.count))
        resultReferences = snapshot.references
        publishedQuery = normalizedQuery
        publishedResult = (generation, requestedFilter, requestedSource)
        failedHistoryIDs = []
        clearHistoryPageError()
        resetsLoadedResults = false
        historyRevision = UUID()
        totalCount = page.totalCount
        matchingCount = page.matchingCount
        imageStorageBytes = page.imageBytes
        textStorageBytes = page.textBytes
        pruneCaches()
        if selectsFirstResultOnReload { selectedID = page.items.first?.id }
        if resets {
            copyError = nil
            selection.reconcile(with: page.items.map(\.id), fallback: page.items.first?.id)
        } else {
            reconcileSelection()
        }
        selectedDetail = detail
        isSearching = false
        finishSearchReturn()
        hydrateSelection()
    }

    func loadMore() async {
        guard hasMoreItems, !isLoadingMore, !isSearching, !storageBlocked else { return }
        let loaded = Set(items.map(\.id))
        guard let index = resultReferences.firstIndex(where: { !loaded.contains($0.id) }) else { return }
        await loadHistory(in: index..<min(index + pageSize, resultReferences.count))
    }

    func loadBroaderMatches() async {
        guard canLoadBroaderMatches, !isLoadingBroaderMatches, !isLoadingMore,
              !isSearching, !isLoading, !storageBlocked else { return }
        isLoadingBroaderMatches = true
        defer { isLoadingBroaderMatches = false }
        let generation = queryGeneration
        await saveTask?.value
        guard generation == queryGeneration, pendingMutations.isEmpty else { return }
        do { try await refreshResults(expanding: true) }
        catch is CancellationError { }
        catch {
            if generation == queryGeneration { storageError = "Could not expand search. \(error.localizedDescription)" }
        }
    }

    func retryHistoryRow(_ id: UUID) async {
        guard let index = navigation.referenceOffset(for: id) else { return }
        await loadHistory(in: index..<(index + 1))
    }

    func loadHistory(in range: Range<Int>) async {
        guard !isDebugMode, !isLoading, !isSearching, !storageBlocked, !range.isEmpty else { return }
        let generation = queryGeneration
        await saveTask?.value
        guard generation == queryGeneration, pendingMutations.isEmpty else { return }
        let revision = historyRevision
        await pages.load(range, references: resultReferences, revision: revision, generation: generation,
                         isLoaded: { historySummaries[$0] != nil }) { [self] references in
            @MainActor func isCurrent() -> Bool {
                generation == queryGeneration && revision == historyRevision && !isDebugMode
            }
            guard isCurrent() else { return }
            do {
                let page = try await historyPage(references)
                guard isCurrent() else { return }
                guard let page else {
                    try await refreshResults()
                    return
                }
                // Replace just this page in the ordered, possibly sparse list.
                // The rest of the result index can contain thousands of unloaded IDs.
                let index = navigation
                let start = index.insertionPoint(for: references.startIndex, in: items)
                let end = index.insertionPoint(for: references.endIndex, in: items)
                items.replaceSubrange(start..<end, with: references.compactMap { page[$0.id] })
                cachedNavigation = index
                if start <= loadedLimit {
                    while loadedLimit < items.count, loadedLimit < resultReferences.count,
                          items[loadedLimit].id == resultReferences[loadedLimit].id { loadedLimit += 1 }
                }
                failedHistoryIDs.subtract(references.map(\.id))
                if failedHistoryIDs.isEmpty { clearHistoryPageError() }
                await refreshFileAvailability()
            } catch {
                guard isCurrent() else { return }
                failedHistoryIDs.formUnion(references.map(\.id))
                historyPageError = "Could not load more history. \(error.localizedDescription)"
                storageError = historyPageError
            }
        }
    }

    private func clearHistoryPageError() {
        if let historyPageError, storageError == historyPageError { storageError = nil }
        historyPageError = nil
    }

    func loadSelection() async {
        guard !isDebugMode, let id = selectedID else { return }
        let generation = queryGeneration
        do {
            let detail = try await loadFullItem(id)
            guard selectedID == id, generation == queryGeneration, !isDebugMode else { return }
            selectedDetail = detail
        } catch {
            copyError = "Could not load this item. \(error.localizedDescription)"
        }
    }

    private func loadFullItem(_ id: UUID) async throws -> ClipboardItem? {
        for case .upsert(let item, _) in pendingMutations.reversed() where item.id == id { return item }
        return try await persistence.item(id)
    }

    // Used by termination and tests to wait for queued imports and atomic writes.
    func flush() async {
        var generation: Int
        repeat {
            generation = queryGeneration
            await captureTask?.value
            await navigationTask?.value
            await queryTask?.value
            await saveTask?.value
            await pages.flush()
        } while generation != queryGeneration || pages.isLoading
        await loadSelection()
    }

    func pollClipboard() { monitor.poll() }

    private static func fileTitle(_ files: [ClipboardFile]) -> String {
        files.count == 1 ? files[0].name : "\(files.count) files · \(files.first?.name ?? "")"
    }

    private static func fileFingerprint(_ files: [ClipboardFile]) -> String {
        "files:" + ClipboardItem.digest((try? JSONEncoder().encode(files.map(\.path))) ?? Data())
    }
}

#if DEBUG
@MainActor
private enum ClipboardSamples {
    static func makeItems() -> [ClipboardItem] {
        let date = Date()
        let calendar = Calendar.current
        func daysAgo(_ days: Int) -> Date {
            calendar.date(byAdding: .day, value: -days, to: date) ?? date
        }
        var entries = [
            ClipboardItem.text("A little space for your next big idea.\n\nCollect the things that inspire you, keep useful details close, and pick up right where you left off.",
                               source: ClipboardSource(name: "Notes", bundleIdentifier: "com.apple.Notes"), at: date),
            ClipboardItem.text("https://example.com/design/journal",
                               source: ClipboardSource(name: "Safari", bundleIdentifier: "com.apple.Safari"), at: date),
            ClipboardItem(kind: .image, title: "Mountain afternoon", content: "Sample landscape illustration",
                          source: ClipboardSource(name: "Preview", bundleIdentifier: "com.apple.Preview"),
                          copiedAt: daysAgo(1), fingerprint: "sample:landscape",
                          image: ClipboardImage(fileName: "sample.png", thumbnailName: "sample-thumb.png",
                                                byteCount: 48_000, thumbnailByteCount: 4_000, width: 640, height: 400)),
            ClipboardItem.text("hello@example.com", source: ClipboardSource(name: "Mail", bundleIdentifier: "com.apple.mail"),
                               at: daysAgo(1)),
            ClipboardItem(kind: .file, title: "Brand Guidelines.pdf", content: "/Sample/Documents/Brand Guidelines.pdf",
                          source: ClipboardSource(name: "Finder", bundleIdentifier: "com.apple.finder"),
                          copiedAt: daysAgo(3), fingerprint: "sample:document",
                          files: [ClipboardFile(path: "/Sample/Documents/Brand Guidelines.pdf", name: "Brand Guidelines.pdf",
                                                byteCount: 2_400_000, isSecurityScoped: true)]),
            ClipboardItem.text("Weekend plans\nVisit the bookshop, find a sunny spot, and start a new chapter.",
                               source: ClipboardSource(name: "Notes", bundleIdentifier: "com.apple.Notes"), at: daysAgo(6)),
            ClipboardItem.text("Good design makes room for the things that matter.",
                               source: ClipboardSource(name: "Safari", bundleIdentifier: "com.apple.Safari"), at: daysAgo(12)),
            ClipboardItem.text("https://example.com/reading-list",
                               source: ClipboardSource(name: "Safari", bundleIdentifier: "com.apple.Safari"), at: daysAgo(24)),
            ClipboardItem.text("Project notes\nKeep the first version focused on the essentials.",
                               source: ClipboardSource(name: "Notes", bundleIdentifier: "com.apple.Notes"), at: daysAgo(45)),
            ClipboardItem.text("https://example.com/archive/inspiration",
                               source: ClipboardSource(name: "Safari", bundleIdentifier: "com.apple.Safari"), at: daysAgo(60))
        ]
        for index in entries.indices { entries[index].fingerprint = "sample:\(index)" }
        return entries
    }

    static let image = NSImage(size: NSSize(width: 640, height: 400), flipped: false) { bounds in
        NSColor(calibratedRed: 0.86, green: 0.92, blue: 0.95, alpha: 1).setFill()
        bounds.fill()
        NSColor(calibratedRed: 0.97, green: 0.77, blue: 0.43, alpha: 1).setFill()
        NSBezierPath(ovalIn: NSRect(x: 450, y: 260, width: 76, height: 76)).fill()
        for (points, color) in [
            ([NSPoint(x: 0, y: 0), NSPoint(x: 230, y: 320), NSPoint(x: 480, y: 0)],
             NSColor(calibratedRed: 0.42, green: 0.59, blue: 0.62, alpha: 1)),
            ([NSPoint(x: 200, y: 0), NSPoint(x: 470, y: 245), NSPoint(x: 720, y: 0)],
             NSColor(calibratedRed: 0.24, green: 0.43, blue: 0.45, alpha: 1))
        ] {
            color.setFill()
            let mountain = NSBezierPath()
            mountain.move(to: points[0])
            mountain.line(to: points[1])
            mountain.line(to: points[2])
            mountain.close()
            mountain.fill()
        }
        return true
    }
}
#endif
