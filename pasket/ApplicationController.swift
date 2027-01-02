import AppKit
import OSLog
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    #if PASKET_BENCHMARK
    private let benchmark = AppBenchmark()
    var controller: ApplicationController { benchmark.controller }
    #else
    let controller = ApplicationController(store: ClipboardStore(), setup: AppSetup())
    #endif
    private var launchTask: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if PASKET_BENCHMARK
        launchTask = Task { await benchmark.run() }
        #else
        // Capture the launch event before yielding to the asynchronous startup task.
        let isLoginItemLaunch = AppLaunch.isLoginItemLaunch(NSAppleEventManager.shared().currentAppleEvent)
        launchTask = Task {
            let ready = await AppRelaunch.waitForPreviousInstance()
            guard !Task.isCancelled else { return }
            guard ready else {
                NSApplication.shared.terminate(nil)
                return
            }
            controller.start(showHistoryOnLaunch: !isLoginItemLaunch)
        }
        #endif
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        controller.reopen()
        return false
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        controller.finishWindowActivation()
    }

    #if PASKET_DIRECT
    func applicationDidChangeScreenParameters(_ notification: Notification) {
        controller.fitUpdateWindowToScreen()
    }
    #endif

    func applicationWillTerminate(_ notification: Notification) {
        controller.shortcuts.stop()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        launchTask?.cancel()
        controller.shortcuts.stop()
        controller.store.stop()
        Task {
            await controller.finishPendingWork()
            if let error = controller.store.storageError, !controller.store.isStorageBlocked {
                let alert = NSAlert()
                alert.messageText = "History Has Unsaved Changes"
                alert.informativeText = error
                alert.addButton(withTitle: "Cancel")
                alert.addButton(withTitle: "Quit Without Saving")
                if alert.runModal() == .alertFirstButtonReturn {
                    controller.resumeAfterCancelledTermination()
                    sender.reply(toApplicationShouldTerminate: false)
                    return
                }
            }
            if controller.isRelaunchRequested {
                do {
                    try await AppRelaunch.launchReplacement()
                } catch {
                    let alert = NSAlert()
                    alert.messageText = "Could Not Reopen Pasket"
                    alert.informativeText = "Pasket will stay open. Try quitting and reopening it manually. \(error.localizedDescription)"
                    alert.addButton(withTitle: "OK")
                    alert.runModal()
                    controller.resumeAfterCancelledTermination()
                    sender.reply(toApplicationShouldTerminate: false)
                    return
                }
            }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

@MainActor
final class ApplicationController: NSObject, NSWindowDelegate {
    let store: ClipboardStore
    let shortcuts = GlobalShortcutManager()
    let pasteController: ClipboardPasteController
    let dockIcon = DockIconPreferences()
    let accentColor = AccentColorPreferences()
    let appearance = AppearancePreferences()
    let loginItem = LoginItemPreferences()
    let imageSavePreferences = ClipboardImageSavePreferences()
    let setup: AppSetup
    let historyStatistics = HistoryStatistics()
    private(set) var isRelaunchRequested = false

    private var panel: ClipboardPanel?
    private var panelFocus: HistoryPanelFocus?
    private lazy var historyWindows = HistoryWindows(appearance: appearance, accentColor: accentColor)
    private var pins: [UUID: ClipboardPinPanel] = [:]
    private var settingsWindow: NSWindow?
    private var statisticsWindow: NSWindow?
    private var managementWindow: NSWindow?
    private var aboutWindow: NSWindow?
    #if PASKET_DIRECT
    private var updateWindow: NSWindow?
    private let updateLayout = UpdateWindowLayout()
    #endif
    private var setupWindow: NSWindow?
    private weak var pendingKeyWindow: NSWindow?
    private var hasStartedHistory = false
    private var previousApplication: NSRunningApplication?
    private var startupTask: Task<Void, Never>?
    private var settingsFieldEditor = SettingsFieldEditor()
    private var isHidingPanel = false
    private var isSavingImage = false
    private var imageSavePanel: NSSavePanel?
    private var queueShortcutObserver: NSObjectProtocol?

    private var standaloneWindows: [NSWindow] {
        var windows = [settingsWindow, managementWindow, statisticsWindow, aboutWindow]
        #if PASKET_DIRECT
        windows.append(updateWindow)
        #endif
        return windows.compactMap { $0 }
    }

    private var reduceMotion: Bool {
        appearance.motion.reducesMotion(system: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }

    init(store: ClipboardStore, setup: AppSetup, pasteController: ClipboardPasteController? = nil) {
        self.store = store
        self.setup = setup
        self.pasteController = pasteController ?? ClipboardPasteController(toasts: store.toasts, systemAccess: store.systemAccess)
        super.init()
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(activeSpaceDidChange(_:)),
            name: NSWorkspace.activeSpaceDidChangeNotification, object: nil
        )
        dockIcon.onChange = { [weak self] in self?.applyDockPreferences() }
        store.pasteQueue.onActiveChange = { [weak self] active in
            guard let self else { return }
            if !shortcuts.setPasteQueueActive(active) {
                store.pasteQueue.cancel()
                store.toasts.show(shortcuts.errorMessage, source: .notice, title: "Paste Queue Could Not Start", style: .warning)
            }
            if !active { self.pasteController.cancel() }
        }
    }

    #if PASKET_BENCHMARK
    var benchmarkPanel: NSPanel? { panel }
    var benchmarkStartup: Task<Void, Never>? { startupTask }
    weak var benchmarkManagement: HistoryManagement?
    func benchmarkPin() async -> NSPanel? {
        await pinSelection()
        return pins.values.first
    }
    #endif

    func start(showHistoryOnLaunch: Bool = true) {
        applyDockPreferences()
        #if PASKET_DIRECT
        AppUpdates.shared.start { [weak self] in self?.presentUpdate($0) }
        #endif
        shortcuts.onInvoke = { [weak self] in self?.togglePanel() }
        shortcuts.onPasteNext = { [weak self] in self?.pasteNextQueuedItem() }
        shortcuts.start()
        if queueShortcutObserver == nil {
            queueShortcutObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
            ) { [weak self] notification in
                MainActor.assumeIsolated {
                    guard let self, self.store.pasteQueue.isActive,
                          let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                    if app.processIdentifier == ProcessInfo.processInfo.processIdentifier {
                        self.shortcuts.suspendPasteQueueShortcut()
                        return
                    }
                    self.resumePasteQueueShortcut()
                }
            }
        }
        setup.refresh(hasShortcut: shortcuts.hasHistoryShortcut)
        if setup.step == .complete {
            finishSetup(showHistory: showHistoryOnLaunch)
        } else {
            showSetup()
        }
    }

    func togglePanel() {
        guard imageSavePanel == nil, panel?.attachedSheet == nil, settingsWindow?.attachedSheet == nil,
              managementWindow?.attachedSheet == nil else { return }
        if panel?.isVisible == true {
            hidePanel()
        } else {
            showPanel()
        }
    }

    func reopen() {
        if setupWindow != nil {
            showSetup()
            return
        }
        let windows = standaloneWindows
        if let window = windows.first(where: \.isKeyWindow) ?? windows.first(where: { $0.isVisible || $0.isMiniaturized }) {
            bringWindowToFront(window)
        } else {
            showPanel()
        }
    }

    func showPanel() {
        guard imageSavePanel == nil else { return }
        guard setupWindow == nil else { showSetup(); return }
        if let panel, panel.isVisible {
            guard panel.attachedSheet == nil else { return }
            panel.makeKeyAndOrderFront(nil)
            return
        }
        pasteController.prepareForPresentation()
        let signposter = HistoryPerformance.signposter
        let newPanel = panel == nil
        let interval = signposter.beginInterval("History Panel Show", id: signposter.makeSignpostID(),
                                                "newPanel=\(newPanel, privacy: .public)")
        previousApplication = nil
        if let frontmost = NSWorkspace.shared.frontmostApplication,
           frontmost.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousApplication = frontmost
            resumePasteQueueShortcut()
        }
        if panel == nil {
            let panel = ClipboardPanel(
                contentRect: NSRect(x: 0, y: 0, width: TimelineFrames.defaultWidth, height: TimelineFrames.height),
                styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            panel.isReleasedWhenClosed = false
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.level = .floating
            panel.acceptsMouseMovedEvents = true
            // Join the invoking desktop without remaining over other Spaces during a switch.
            panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            panel.isMovableByWindowBackground = false
            panel.hidesOnDeactivate = false
            panel.delegate = self
            let host = NSHostingView(rootView: ContentView(
                store: store,
                shortcuts: shortcuts,
                pasteController: pasteController,
                onDismiss: { [weak self] in self?.hidePanel() },
                onPreviewOpened: { [weak self] in self?.hidePanel(restorePreviousApplication: false) },
                onPasteCopiedItem: { [weak self] key in self?.pasteCopiedItem(invocationKeyCode: key) },
                onOpenSettings: { [weak self] in self?.showSettings() },
                onOpenManagement: { [weak self] in self?.showManagement() },
                onPin: { [weak self] in Task { await self?.pinSelection() } },
                onSaveImage: { [weak self] image in Task { await self?.saveImage(image) } },
                imageSavePreferences: imageSavePreferences,
                onStartPasteQueue: { [weak self] items, key in self?.startPasteQueue(items, invocationKeyCode: key) },
                onPasteNext: { [weak self] key in self?.pasteNextQueuedItem(invocationKeyCode: key) },
                onRelaunch: { [weak self] in self?.requestRelaunch() },
                appearance: appearance, historyWindows: historyWindows
            ).modifier(PasketAccentColor(preferences: accentColor))
                .modifier(PasketAppearance(preferences: appearance)))
            host.sizingOptions = []
            panel.contentView = host
            panel.clipToPanelShape()
            self.panel = panel
        }
        store.prepareForPresentation()
        if let panel {
            positionPanel(panel)
            // Let the nonactivating panel borrow keyboard focus without deactivating the editor.
            #if PASKET_BENCHMARK
            // App-only diagnostics drive selection directly and need no keyboard focus.
            let takeFocus = RenderProbe.active?.appOnly != true
            #else
            let takeFocus = true
            #endif
            if takeFocus {
                panelFocus = HistoryPanelFocus(panel: panel, sourceApplication: previousApplication) { [weak self] in
                    guard let self, imageSavePanel == nil else { return }
                    hidePanel(restorePreviousApplication: false)
                }
            }
            panel.present(takingFocus: takeFocus, reduceMotion: reduceMotion)
            // Register the Normal mode key monitor before dispatching the first key.
            if newPanel && shortcuts.vimModeEnabled { panel.contentView?.layoutSubtreeIfNeeded() }
        }
        signposter.endInterval("History Panel Show", interval)
        if panel?.isVisible == true { historyStatistics.recordEvent() }
    }

    private func positionPanel(_ panel: NSPanel) {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let screen {
            historyWindows.position(panel, in: screen.visibleFrame)
        }
    }

    func hidePanel(restorePreviousApplication: Bool = true) {
        guard !isHidingPanel else { return }
        isHidingPanel = true
        defer { isHidingPanel = false }
        panelFocus = nil
        imageSavePanel?.cancel(nil)
        pasteController.cancel()
        let applicationToRestore = previousApplication
        previousApplication = nil
        historyWindows.hidePreview()
        store.invalidatePresentation()
        // AppKit can animate ordering out without holding on to the editor's key focus.
        // A lost focus or Space change must take the panel offscreen immediately.
        panel?.animationBehavior = restorePreviousApplication && !reduceMotion ? .utilityWindow : .none
        panel?.orderOut(nil)
        if restorePreviousApplication, let applicationToRestore,
           !applicationToRestore.isTerminated, !applicationToRestore.isActive {
            applicationToRestore.activate()
        }
    }

    private func pinSelection() async {
        guard let panel, panel.isVisible, let selection = await store.pinSelection(), panel.isVisible else { return }
        let screen = panel.screen?.visibleFrame ?? panel.frame
        hidePanel()
        let windows = selection.map { preparePin($0.content, id: $0.id) }
        positionNewPins(windows.filter { !$0.isVisible }, on: screen)
        let reduceMotion = self.reduceMotion
        for window in windows { window.present(takingFocus: false, reduceMotion: reduceMotion) }
    }

    private func preparePin(_ content: ClipboardPin, id: UUID) -> ClipboardPinPanel {
        // A copied file can keep its history ID even when its contents change.
        if let previous = pins[id], previous.imageLayout != content.imageLayout { previous.close() }
        let window = pins[id] ?? makePinWindow(for: content)
        window.title = content.title
        let minimum = window.imageLayout?.minimumSize ?? ClipboardPin.minimumWindowSize
        let hosting = NSHostingView(rootView: ClipboardPinView(
            content: content,
            captureFilters: store.captureFilters,
            opacity: window.alphaValue,
            onOpacityChange: { [weak window] in window?.alphaValue = $0 },
            onClose: { [weak window] in window?.close() }
        ).frame(minWidth: minimum.width, minHeight: minimum.height)
            .modifier(PasketAccentColor(preferences: accentColor))
            .modifier(PasketAppearance(preferences: appearance)))
        hosting.sizingOptions = [.minSize]
        window.contentView = hosting
        pins[id] = window
        return window
    }

    private func positionNewPins(_ windows: [ClipboardPinPanel], on screen: NSRect) {
        // Stagger top-left corners together so a large image cannot completely cover a smaller one.
        guard let width = windows.map({ $0.frame.width }).max(),
              let height = windows.map({ $0.frame.height }).max() else { return }
        let step: CGFloat = 24
        let span = CGFloat(windows.count - 1) * step
        let offset = CGFloat((pins.count - windows.count) % 6) * step
        var x = max(screen.minX, min(screen.midX - width / 2 + offset, screen.maxX - width - span))
        var y = min(screen.maxY, max(screen.midY + height / 2 - offset, screen.minY + height + span))
        for window in windows {
            window.setFrameTopLeftPoint(NSPoint(x: x, y: y))
            x += step
            y -= step
            if x + width > screen.maxX { x = screen.minX }
            if y - height < screen.minY { y = screen.maxY }
        }
    }

    private func makePinWindow(for content: ClipboardPin) -> ClipboardPinPanel {
        let size = content.windowSize
        let window = ClipboardPinPanel(contentRect: NSRect(origin: .zero, size: size),
                                       styleMask: [.borderless, .resizable, .nonactivatingPanel],
                                       backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = content.imageLayout == nil
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.hidesOnDeactivate = false
        window.isMovableByWindowBackground = false
        if let layout = content.imageLayout {
            window.imageLayout = layout
            window.acceptsMouseMovedEvents = true
            window.contentAspectRatio = layout.imageSize
        }
        window.delegate = self
        return window
    }

    private func saveImage(_ image: ClipboardImage, management: HistoryManagement? = nil) async {
        guard !isSavingImage, !store.pasteQueue.isPasting,
              let window = management == nil ? panel : managementWindow,
              window.isVisible, window.attachedSheet == nil else { return }
        isSavingImage = true
        defer { isSavingImage = false }

        let presentation = store.presentationID
        do {
            let data = try await store.imageData(for: image)
            guard management != nil || store.presentationID == presentation,
                  window.isVisible, window.attachedSheet == nil,
                  !store.pasteQueue.isPasting else { return }
            let savePanel = NSSavePanel()
            savePanel.title = "Save Image"
            savePanel.nameFieldStringValue = "Clipboard Image"
            savePanel.allowedContentTypes = [image.isGIF ? .gif : .png]
            if let directory = imageSavePreferences.directoryURL { savePanel.directoryURL = directory }
            imageSavePanel = savePanel
            let response = await savePanel.beginSheetModal(for: window)
            imageSavePanel = nil
            guard response == .OK, let destination = savePanel.url else { return }
            defer { destination.stopAccessingSecurityScopedResource() }
            try await Task.detached { try data.write(to: destination, options: .atomic) }.value
            if management == nil {
                store.toasts.show(destination.lastPathComponent, source: .imageSave, title: "Image Saved", style: .success)
            }
        } catch {
            if let management {
                management.error = "Could not save the image. \(error.localizedDescription)"
            } else {
                store.toasts.show(error.localizedDescription, source: .imageSave, title: "Could Not Save Image", style: .error)
            }
        }
    }

    private func pasteCopiedItem(invocationKeyCode: UInt32?) {
        let target = previousApplication.map { pasteTarget($0) }
        let presentation = store.presentationID
        guard let changeCount = store.copiedChangeCount else { return }
        Task {
            guard store.presentationID == presentation, panel?.isVisible == true else { return }
            await pasteController.paste(to: target, invocationKeyCode: invocationKeyCode,
                                        expectedChangeCount: changeCount) { [weak self] in self?.hidePanel() }
        }
    }

    private func startPasteQueue(_ items: [ClipboardItem], invocationKeyCode: UInt32?) {
        guard !store.isDebugMode, !store.isCopying, !store.isSearching,
              store.pasteQueue.start(items) else { return }
        pasteNextQueuedItem(invocationKeyCode: invocationKeyCode)
    }

    func pasteNextQueuedItem(invocationKeyCode panelKey: UInt32? = nil) {
        guard imageSavePanel == nil, !shortcuts.isRecording, !store.pasteQueue.isPasting,
              store.pasteQueue.checkClipboard(), store.systemAccess.request == nil else { return }
        let application = panel?.isVisible == true ? previousApplication : NSWorkspace.shared.frontmostApplication
        guard let application, application.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              pasteTarget(application).canPrepareForPaste else {
            store.pasteQueue.cancel()
            store.toasts.show("Open history from the app where you want to paste, then choose Paste Next.",
                              source: .notice, title: "Choose a Paste Destination", style: .information)
            return
        }
        let target = pasteTarget(application)
        guard resumePasteQueueShortcut() else { return }
        let invocationKeyCode = panelKey ?? shortcuts.pasteNextShortcut?.keyCode
        let presentation = store.presentationID
        Task {
            let delivered = await store.pasteQueue.advance(copy: { [self] id, isCurrent in
                guard target.canPrepareForPaste, store.presentationID == presentation else { return nil }
                let copied = await store.copyItem(id, isCurrent: {
                    isCurrent() && target.canPrepareForPaste
                        && store.presentationID == presentation
                })
                return copied ? store.copiedChangeCount : nil
            }, paste: { [self] changeCount in
                await pasteController.paste(to: target, invocationKeyCode: invocationKeyCode,
                                            expectedChangeCount: changeCount) { [weak self] in
                    if self?.panel?.isVisible == true { self?.hidePanel() }
                }
            })
            if !delivered, panel?.isVisible != true,
               pasteController.needsPermission || store.copyError != nil {
                let needsPermission = pasteController.needsPermission
                let message = store.copyError
                showPanel()
                if needsPermission { store.systemAccess.present(.accessibility) }
                else {
                    store.toasts.show(message, source: .notice, title: "Paste Queue Stopped", style: .warning)
                }
            }
        }
    }

    private func pasteTarget(_ application: NSRunningApplication) -> ClipboardPasteController.Target {
        let canRestoreFocus = panel?.isVisible == true
        return ClipboardPasteController.Target(application: application, canRestoreFocus: {
            canRestoreFocus && NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier
        })
    }

    @discardableResult
    private func resumePasteQueueShortcut() -> Bool {
        guard shortcuts.resumePasteQueueShortcut() else {
            store.pasteQueue.cancel()
            store.toasts.show(shortcuts.errorMessage, source: .notice, title: "Paste Queue Stopped", style: .warning)
            return false
        }
        return true
    }

    private var presentationScreen: NSScreen? {
        (panel?.isVisible == true ? panel?.screen : nil)
            ?? NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }
            ?? NSScreen.main
    }

    func showAbout() {
        guard imageSavePanel == nil, panel?.attachedSheet == nil else { return }
        shortcuts.suspendPasteQueueShortcut()
        let screen = presentationScreen
        if panel?.isVisible == true { hidePanel(restorePreviousApplication: false) }
        if aboutWindow == nil {
            let host = NSHostingView(rootView: AboutView(
                dockIcon: dockIcon, onClose: { [weak self] in self?.aboutWindow?.close() }
            ).modifier(PasketAccentColor(preferences: accentColor))
                .modifier(PasketAppearance(preferences: appearance)))
            let window = PasketWindow(title: "About Pasket", size: host.fittingSize)
            window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            window.delegate = self
            window.contentView = host
            window.center(on: screen)
            aboutWindow = window
        }
        if let window = aboutWindow { bringWindowToFront(window) }
    }

    #if PASKET_DIRECT
    private func presentUpdate(_ presentation: UpdateSession.Presentation) {
        if presentation == .hide {
            let window = updateWindow
            updateWindow = nil
            window?.close()
            return
        }
        let screen = presentationScreen
        if presentation == .focus {
            shortcuts.suspendPasteQueueShortcut()
            if panel?.isVisible == true, panel?.attachedSheet == nil { hidePanel(restorePreviousApplication: false) }
        }
        if updateWindow == nil {
            updateLayout.visibleFrame = screen?.visibleFrame
            let host = NSHostingView(rootView: UpdateWindowView(
                updates: .shared, dockIcon: dockIcon, layout: updateLayout
            ).modifier(PasketAccentColor(preferences: accentColor))
                .modifier(PasketAppearance(preferences: appearance)))
            let window = PasketWindow(title: "Pasket Update", size: host.fittingSize)
            window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            window.delegate = self
            window.contentView = host
            window.center(on: screen)
            updateWindow = window
        }
        guard let window = updateWindow else { return }
        if presentation == .focus {
            bringWindowToFront(window)
        } else if !window.isVisible {
            // Scheduled updates remain reachable from the menu without interrupting typing.
            window.orderBack(nil)
        }
    }

    func windowDidChangeScreen(_ notification: Notification) {
        if notification.object as? NSWindow === updateWindow { fitUpdateWindowToScreen() }
    }

    func windowDidResize(_ notification: Notification) {
        if notification.object as? NSWindow === updateWindow { fitUpdateWindowToScreen() }
    }

    func fitUpdateWindowToScreen() {
        guard let window = updateWindow, let screen = window.screen else { return }
        updateLayout.visibleFrame = screen.visibleFrame
        // The hosting view grows downward when a short progress view gains release notes.
        guard let bounds = updateLayout.bounds else { return }
        let y = max(bounds.minY, min(window.frame.minY, bounds.maxY - window.frame.height))
        if y != window.frame.minY { window.setFrameOrigin(NSPoint(x: window.frame.minX, y: y)) }
    }
    #endif

    func showSettings() {
        guard imageSavePanel == nil else { return }
        guard setupWindow == nil else { showSetup(); return }
        shortcuts.suspendPasteQueueShortcut()
        let screen = presentationScreen
        hidePanel(restorePreviousApplication: false)
        if settingsWindow == nil {
            let window = PasketWindow(title: "Pasket Settings", size: NSSize(width: 600, height: 520))
            window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            window.delegate = self
            window.contentView = NSHostingView(rootView: ShortcutSettingsView(
                shortcuts: shortcuts,
                store: store,
                dockIcon: dockIcon,
                accentColor: accentColor,
                appearance: appearance,
                loginItem: loginItem,
                imageSavePreferences: imageSavePreferences,
                onChooseImageSaveFolder: { [weak self] in Task { await self?.chooseImageSaveFolder() } },
                onChooseExcludedApps: { [weak self] in Task { await self?.chooseExcludedApps() } },
                onClose: { [weak self] in self?.settingsWindow?.close() }
            ).modifier(PasketAccentColor(preferences: accentColor))
                .modifier(PasketAppearance(preferences: appearance)))
            window.clipToPanelShape()
            settingsWindow = window
        }
        settingsWindow?.center(on: screen)
        if let window = settingsWindow { bringWindowToFront(window) }
    }

    private func chooseExcludedApps() async {
        guard let window = settingsWindow, window.attachedSheet == nil else { return }
        let panel = NSOpenPanel()
        panel.title = "Exclude Apps from Clipboard History"
        panel.prompt = "Exclude"
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = true
        guard await panel.beginSheetModal(for: window) == .OK else { return }
        let apps = panel.urls.compactMap { url in
            defer { url.stopAccessingSecurityScopedResource() }
            return ClipboardCaptureFilters.Application(url: url)
        }
        store.captureFilters.add(apps)
        if apps.count < panel.urls.count {
            let alert = NSAlert()
            alert.messageText = "Some Apps Could Not Be Excluded"
            alert.informativeText = "Pasket needs a bundle identifier for each app. Pause collection before copying from apps missing from the list."
            _ = await alert.beginSheetModal(for: window)
        }
    }

    private func chooseImageSaveFolder() async {
        guard let window = settingsWindow, window.attachedSheet == nil else { return }
        let openPanel = NSOpenPanel()
        openPanel.title = "Choose Default Image Save Folder"
        openPanel.prompt = "Choose"
        openPanel.canChooseDirectories = true
        openPanel.canChooseFiles = false
        if let directory = imageSavePreferences.directoryURL { openPanel.directoryURL = directory }
        guard await openPanel.beginSheetModal(for: window) == .OK, let directory = openPanel.url else { return }
        do {
            defer { directory.stopAccessingSecurityScopedResource() }
            try imageSavePreferences.setDirectory(directory)
        } catch {
            guard settingsWindow === window, window.isVisible else { return }
            let alert = NSAlert()
            alert.messageText = "Could Not Set Default Folder"
            alert.informativeText = error.localizedDescription
            _ = await alert.beginSheetModal(for: window)
        }
    }

    func showManagement() {
        guard imageSavePanel == nil else { return }
        guard setupWindow == nil else { showSetup(); return }
        shortcuts.suspendPasteQueueShortcut()
        if panel?.isVisible == true { hidePanel(restorePreviousApplication: false) }
        if managementWindow == nil {
            let window = PasketWindow(title: "Pasket Management", size: NSSize(width: 1120, height: 700),
                                      styleMask: [.borderless, .miniaturizable, .resizable])
            window.delegate = self
            let model = HistoryManagement(store: store)
            #if PASKET_BENCHMARK
            benchmarkManagement = model
            #endif
            let host = NSHostingView(rootView: HistoryManagementView(
                model: model, onClose: { [weak window] in window?.close() },
                onSaveImage: { [weak self] image in Task { await self?.saveImage(image, management: model) } }
            ).modifier(PasketAccentColor(preferences: accentColor))
                .modifier(PasketAppearance(preferences: appearance)))
            host.sizingOptions = [.minSize]
            window.contentView = host
            window.clipToPanelShape()
            window.center()
            window.setFrameAutosaveName("PasketManagement")
            managementWindow = window
        }
        guard let window = managementWindow else { return }
        #if PASKET_BENCHMARK
        if RenderProbe.active?.appOnly == true {
            window.orderBack(nil)
            return
        }
        #endif
        bringWindowToFront(window)
    }

    func showStatistics() {
        guard imageSavePanel == nil else { return }
        guard setupWindow == nil else { showSetup(); return }
        shortcuts.suspendPasteQueueShortcut()
        let screen = presentationScreen
        hidePanel(restorePreviousApplication: false)
        if statisticsWindow == nil {
            let window = PasketWindow(title: "Pasket Statistics", size: NSSize(width: 640, height: 600))
            window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            window.delegate = self
            window.contentView = NSHostingView(rootView: HistoryStatisticsWindowView(
                statistics: historyStatistics,
                copyStatistics: store.copyStatistics,
                onClose: { [weak self] in self?.statisticsWindow?.close() }
            ).modifier(PasketAccentColor(preferences: accentColor))
                .modifier(PasketAppearance(preferences: appearance)))
            window.center(on: screen)
            statisticsWindow = window
        }
        if let window = statisticsWindow { bringWindowToFront(window) }
    }

    private func bringWindowToFront(_ window: NSWindow) {
        // Request activation during the menu action, then take focus after menu tracking ends.
        NSApplication.shared.activate()
        RunLoop.main.perform(inModes: [.default]) { [weak self, weak window] in
            MainActor.assumeIsolated {
                guard let self, let window, self.standaloneWindows.contains(window) else { return }
                let application = NSApplication.shared
                if application.isHidden { application.unhide(nil) }
                if window.isMiniaturized { window.deminiaturize(nil) }
                window.makeKeyAndOrderFront(nil)
                if !application.isActive {
                    // Menu dismissal can restore the previous app. Retry with the window visible.
                    self.pendingKeyWindow = window
                    window.orderFrontRegardless()
                    application.activate()
                }
            }
        }
    }

    func finishWindowActivation() {
        guard let window = pendingKeyWindow else { return }
        pendingKeyWindow = nil
        // AppKit can finish activating after ordering the window. Respect any newer focus or sheet.
        guard NSApplication.shared.keyWindow == nil, window.isVisible,
              window.attachedSheet == nil, standaloneWindows.contains(window) else { return }
        window.makeKey()
    }

    private func showSetup() {
        if setupWindow == nil {
            let window = PasketWindow(title: "Welcome to Pasket", size: NSSize(width: 560, height: 580))
            window.contentView = NSHostingView(rootView: PasketSetupView(
                setup: setup,
                shortcuts: shortcuts,
                onRequestPermission: { [weak self] permission in self?.requestSetupPermission(permission) },
                onFinish: { [weak self] in self?.finishSetup() },
                onRelaunch: { [weak self] in self?.requestRelaunch() },
                onResize: { [weak self] height in
                    DispatchQueue.main.async { [weak self] in
                        guard let window = self?.setupWindow, abs(window.frame.height - height) > 0.5 else { return }
                        var frame = window.frame
                        frame.origin.y = frame.maxY - height
                        frame.size.height = height
                        window.setFrame(frame, display: true)
                    }
                }
            ).modifier(PasketAccentColor(preferences: accentColor))
                .modifier(PasketAppearance(preferences: appearance)))
            window.clipToPanelShape()
            window.center()
            setupWindow = window
        }
        NSApplication.shared.activate()
        setupWindow?.makeKeyAndOrderFront(nil)
    }

    private func requestSetupPermission(_ permission: SystemAccessController.Permission) {
        switch permission {
        case .clipboard:
            // Trigger the system request so Pasket can appear in clipboard privacy settings.
            if NSPasteboard.general.accessBehavior == .default || NSPasteboard.general.accessBehavior == .ask {
                _ = NSPasteboard.general.string(forType: .string)
            }
            if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Pasteboard") {
                NSWorkspace.shared.open(url)
            }
        case .accessibility:
            pasteController.openAccessibilitySettings()
        }
    }

    private func finishSetup(showHistory: Bool = true) {
        guard setup.step == .complete else { return }
        if shortcuts.isRecording { shortcuts.cancelRecording() }
        setupWindow?.close()
        setupWindow = nil
        if !hasStartedHistory {
            hasStartedHistory = true
            startupTask = Task { await store.start() }
        }
        if showHistory { showPanel() }
    }

    private func applyDockPreferences() {
        let application = NSApplication.shared
        let policy: NSApplication.ActivationPolicy = dockIcon.showInDock ? .regular : .accessory
        if application.activationPolicy() != policy {
            // AppKit may hide the app during a Dock policy change. Restore Settings last.
            let visibleWindows = standaloneWindows.filter(\.isVisible)
            application.setActivationPolicy(policy)
            for window in visibleWindows.reversed() { bringWindowToFront(window) }
        }
        guard let image = NSImage(named: NSImage.Name(dockIcon.color.assetName)) else { return }
        application.applicationIconImage = image
    }

    func finishPendingWork() async {
        await startupTask?.value
        store.stop()
        await store.flush()
    }

    private func requestRelaunch() {
        guard !isRelaunchRequested else { return }
        isRelaunchRequested = true
        pasteController.cancel()
        store.systemAccess.dismiss()
        NSApplication.shared.terminate(nil)
    }

    func resumeAfterCancelledTermination() {
        isRelaunchRequested = false
        if hasStartedHistory { store.resumeMonitoring() }
        shortcuts.start()
    }

    @objc private func activeSpaceDidChange(_ notification: Notification) {
        guard let panel, panel.isVisible, !panel.isOnActiveSpace else { return }
        // Changing Spaces need not resign the panel's borrowed keyboard focus.
        hidePanel(restorePreviousApplication: false)
    }

    func windowWillReturnFieldEditor(_ sender: NSWindow, to client: Any?) -> Any? {
        guard sender === settingsWindow else { return nil }
        return settingsFieldEditor.editor(for: client)
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        #if PASKET_DIRECT
        if window === updateWindow {
            updateWindow = nil
            AppUpdates.shared.session.close()
            return
        }
        #endif
        if let id = pins.first(where: { $0.value === window })?.key {
            pins[id] = nil
            return
        }
        if window === managementWindow {
            // A closing window can outlive its controller reference and hold the autosave name.
            window.setFrameAutosaveName("")
            managementWindow = nil
            return
        }
        if window === aboutWindow {
            aboutWindow = nil
            return
        }
        if window === statisticsWindow {
            statisticsWindow = nil
            return
        }
        guard window === settingsWindow else { return }
        if shortcuts.isRecording { shortcuts.cancelRecording() }
        // Closing under the pointer may not send a hover exit to the hosted controls.
        // Recreate the window next time so transient interaction state cannot survive closing.
        settingsWindow = nil
        settingsFieldEditor = SettingsFieldEditor()
    }
}

private extension NSWindow {
    func center(on screen: NSScreen?) {
        guard let visibleFrame = screen?.visibleFrame else { return }
        setFrameOrigin(NSPoint(x: visibleFrame.midX - frame.width / 2,
                               y: visibleFrame.midY - frame.height / 2))
    }

    func clipToPanelShape() {
        // AppKit adds the sheet dimmer beside the hosting view, outside PasketSurface's clip.
        guard let frameView = contentView?.superview else { return }
        frameView.wantsLayer = true
        frameView.layer?.cornerCurve = .continuous
        frameView.layer?.cornerRadius = PasketShape.panelRadius
        frameView.layer?.masksToBounds = true
    }
}

private class ClipboardPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func present(takingFocus: Bool, reduceMotion: Bool) {
        let wasVisible = isVisible
        animationBehavior = .none
        if takingFocus { makeKeyAndOrderFront(nil) }
        else { orderFrontRegardless() }
        applyClipboardEntrance(animated: !wasVisible && !reduceMotion)
    }
}

extension NSPanel {
    func applyClipboardEntrance(animated: Bool) {
        // Animate only the rendering. The window stays interactive at its final size
        // and a pin's user-controlled alpha never becomes part of the transition.
        guard let layer = contentView?.layer else { return }
        let key = "clipboardEntrance"
        layer.removeAnimation(forKey: key)
        guard animated else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = 0.12
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(fade, forKey: key)
    }
}

private final class ClipboardPinPanel: ClipboardPanel {
    var imageLayout: ClipboardImagePinLayout?

    override func sendEvent(_ event: NSEvent) {
        guard let imageLayout, let screen else { return super.sendEvent(event) }
        let factor: CGFloat
        switch event.type {
        case .magnify:
            factor = 1 + event.magnification
        case .scrollWheel:
            guard event.momentumPhase.isEmpty, event.scrollingDeltaY != 0 else { return }
            let delta = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.005 : 0.1)
            factor = exp(delta)
        default:
            return super.sendEvent(event)
        }
        let target = imageLayout.zoomedFrame(frame, factor: factor, anchor: mouseLocationOutsideOfEventStream,
                                             in: screen.visibleFrame)
        setFrame(backingAlignedRect(target, options: .alignAllEdgesNearest), display: true)
    }
}

private final class PasketWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    convenience init(title: String, size: NSSize, styleMask: StyleMask = .borderless) {
        self.init(contentRect: NSRect(origin: .zero, size: size), styleMask: styleMask, backing: .buffered, defer: false)
        self.title = title
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = false
    }
}
