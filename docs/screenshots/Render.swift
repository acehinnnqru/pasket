import Carbon.HIToolbox
import CoreImage
import Metal
import SwiftUI
@testable import pasket

// Give native controls their active appearance inside this process. The helper
// stays prohibited from activation and never asks macOS to bring it forward.
private final class ScreenshotApplication: NSApplication {
    override var isActive: Bool { true }
}

private final class ScreenshotPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

// Render the same views as the app, without launching its menu bar or opening user history.
@main @MainActor
struct Screenshots {
    let output: URL
    let defaults: UserDefaults
    let appearance: AppearancePreferences
    let accent: AccentColorPreferences
    private let renderer: WindowRenderer

    static func main() {
        let app = ScreenshotApplication.shared
        app.setActivationPolicy(.prohibited)
        app.appearance = NSAppearance(named: .aqua)
        Task {
            do {
                let suite = "PasketScreenshots.\(UUID())"
                let defaults = UserDefaults(suiteName: suite)!
                let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
                let board = NSPasteboard.withUniqueName()
                defer {
                    board.releaseGlobally()
                    defaults.removePersistentDomain(forName: suite)
                    try? FileManager.default.removeItem(at: directory)
                }
                let screenshots = Screenshots(output: URL(fileURLWithPath: CommandLine.arguments[1]),
                                              defaults: defaults, appearance: AppearancePreferences(defaults: defaults),
                                              accent: AccentColorPreferences(defaults: defaults),
                                              renderer: try WindowRenderer())
                try await screenshots.render(directory: directory, board: board)
            } catch {
                print("Could not render README screenshots. \(error)")
                exit(1)
            }
            exit(0)
        }
        app.run()
    }

    func render(directory: URL, board: NSPasteboard) async throws {
        let persistence = ClipboardPersistence(directory: directory)
        let remote = UUID()
        let sync = ClipboardSyncPreferences(defaults: defaults, computerName: { "Home Mac" })
        sync.updateDevices([remote.uuidString: "Studio Mac"])
        let store = ClipboardStore(directory: directory, pasteboard: board,
                                   filterPreferences: ClipboardFilterPreferences(defaults: defaults),
                                   statisticsDefaults: defaults, captureFilters: ClipboardCaptureFilters(defaults: defaults),
                                   syncPreferences: sync,
                                   syncDrive: ClipboardSyncDrive(identityToken: { nil }, containerURL: { nil }))
        appearance.selectMotion(.reduced)
        accent.select(.blue)
        let shortcuts = GlobalShortcutManager(defaults: defaults)

        let sample = try await seed(persistence, remote: remote)
        await store.start()
        // Stop collection before showing sync enabled in the sample settings.
        store.stop()
        store.prepareForPresentation()
        await store.flush()
        guard store.items.count == sample.count else { throw ClipboardStorageError.invalidHistory }
        let icons = sample.icons
        let contact = sample.contact
        for icon in icons { await store.loadThumbnail(for: icon) }

        func historyPanel(preview: Bool = false, width: CGFloat = TimelineFrames.defaultWidth) -> NSPanel {
            appearance.keepTimelinePreviewOpen = preview
            let windows = preview ? HistoryWindows(appearance: appearance, accentColor: accent) : nil
            let view = ContentView(store: store, shortcuts: shortcuts, pasteController: ClipboardPasteController(),
                                   onDismiss: {}, onPasteCopiedItem: { _ in }, onOpenSettings: {},
                                   appearance: appearance, historyWindows: windows)
            return panel(view, width: width, height: TimelineFrames.height, windows: windows)
        }

        store.query = "Preview"
        await store.flush()
        store.jumpToTime(of: icons[0].id)
        await store.flush()
        guard store.canReturnToSearch, store.selectedID == icons[0].id else {
            throw ClipboardStorageError.invalidHistory
        }
        await store.loadPreview(for: icons[0])
        try await save("history", historyPanel(preview: true), preview: true)

        store.query = "Mail"
        await store.flush()
        store.toggleMarks(contact.map(\.id))
        try await save("paste-together", historyPanel())

        store.query = ""
        await store.flush()
        store.selectedID = contact[1].id
        // The name has already been pasted. The job title and email remain.
        store.pasteQueue.start(Array(contact.dropLast().reversed()))
        try await save("paste-queue", historyPanel())
        store.pasteQueue.cancel()

        store.selectedID = nil
        store.toggleMarks(icons.map(\.id))
        let options = historyPanel(width: 860) // Leave all three thumbnails visible beside Options.
        try await input(kVK_Option, to: options)
        try await save("merge-images", options)

        let merged = try await persistence.mergedImage([icons[0], icons[2]], layout: .horizontal,
                                                       style: .init(background: .aurora))
        func pin(_ content: ClipboardPin) -> NSPanel {
            let view = ClipboardPinView(content: content, captureFilters: store.captureFilters, opacity: 1,
                                        onOpacityChange: { _ in }, onClose: {})
            let size = content.windowSize
            let window = panel(view, width: size.width, height: size.height.rounded(.up))
            window.hasShadow = content.imageLayout == nil
            return window
        }
        try await save("pins", pin(.text(sample.brief.content)), pin(.image(NSImage(data: merged.png)!, animated: nil)))

        store.selectedID = sample.brief.id
        let share = ClipboardShareView(store: store, reverse: false, directory: nil, onClose: {})
        try await save("share-as-image", panel(share, width: 520, height: 472))

        store.selectedID = contact[2].id
        shortcuts.vimModeEnabled = true
        try await save("vim", historyPanel())
        store.selectedID = sample.meeting.id
        await store.loadSelection()
        let visual = historyPanel()
        try await input(kVK_ANSI_V, characters: "v", to: visual)
        try await input(kVK_DownArrow, to: visual)
        try await input(kVK_DownArrow, to: visual)
        try await input(kVK_Space, to: visual)
        try await input(kVK_ANSI_4, characters: "$", modifiers: .shift, to: visual)
        try await save("vim-visual", visual)
        shortcuts.vimModeEnabled = false

        appearance.sourceAppStyle = .icon
        appearance.sourceDeviceStyle = .icon
        let manager = HistoryManagement(store: store)
        await manager.reload(manager.request(at: .now))
        manager.toggleGroup(icons.map(\.id))
        manager.select(sample.link.id)
        let management = HistoryManagementView(model: manager, onClose: {}, onSaveImage: { _ in })
        try await save("management", panel(management, width: 1120, height: 600))

        let settings = ShortcutSettingsView(
            shortcuts: shortcuts, store: store, dockIcon: DockIconPreferences(defaults: defaults),
            accentColor: accent, appearance: appearance, loginItem: LoginItemPreferences(),
            imageSavePreferences: ClipboardImageSavePreferences(defaults: defaults)
        )
        sync.setEnabled(true)
        let search = panel(settings, width: 600, height: 520)
        try await input(kVK_ANSI_F, characters: "f", modifiers: .command, to: search)
        // The native field editor attaches asynchronously after the search expands.
        for _ in 0..<40 {
            if search.firstResponder is NSTextView { break }
            search.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(50))
        }
        guard let field = search.firstResponder as? NSTextView else { throw CocoaError(.featureUnsupported) }
        field.insertText("iCloud", replacementRange: field.selectedRange())
        search.makeFirstResponder(nil)
        try await save("sync", search)
        let privacy = panel(settings, width: 600, height: 520)
        for category in SettingsCategory.allCases {
            if category == .privacy { break }
            try await input(kVK_DownArrow, to: privacy)
        }
        try await save("privacy", privacy)

        let statistics = HistoryStatistics(defaults: defaults)
        let week = zip(statistics.days(count: 7), [42, 68, 51, 87, 64, 95, 73])
        statistics.initializeIfNeeded(with: Dictionary(uniqueKeysWithValues: week.map {
            (HistoryStatistics.dayKey($0.date, timeZone: .current), $1)
        }))
        let chart = HistoryStatisticsWindowView(statistics: statistics, copyStatistics: statistics, onClose: {})
        try await save("statistics", panel(chart, width: 640, height: 600))
    }

    func seed(_ persistence: ClipboardPersistence, remote: UUID) async throws
        -> (icons: [ClipboardItem], contact: [ClipboardItem], brief: ClipboardItem, meeting: ClipboardItem,
            link: ClipboardItem, count: Int) {
        let notes = ClipboardSource(name: "Notes", bundleIdentifier: "com.apple.Notes")
        let safari = ClipboardSource(name: "Safari", bundleIdentifier: "com.apple.Safari")
        let mail = ClipboardSource(name: "Mail", bundleIdentifier: "com.apple.mail")
        let preview = ClipboardSource(name: "Preview", bundleIdentifier: "com.apple.Preview")
        let today = Calendar.current.date(bySettingHour: 10, minute: 24, second: 0, of: .now)!
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: today)!.addingTimeInterval(4 * 3600)
        let brief = ClipboardItem.text("""
            Dock icon review

            Which two colors are easiest to tell apart at a small size?

            Send the final pair to Maya by Friday.
            """, source: notes, at: today)
        var link = ClipboardItem.text("https://example.com/icons", source: safari, at: today.addingTimeInterval(-4))
        link.deviceID = remote
        var icons = [ClipboardItem]()
        for color in [DockIconColor.blue, .mint, .orange] {
            let url = URL(fileURLWithPath: "pasket/Assets.xcassets/\(color.assetName).imageset/icon.png")
            let date = today.addingTimeInterval(-600 - Double(icons.count) * 4)
            icons.append(try await persistence.importImage(Data(contentsOf: url), source: preview, at: date))
        }
        let contact = [
            ClipboardItem.text("maya@example.com", source: mail, at: yesterday),
            ClipboardItem.text("Product Designer", source: mail, at: yesterday.addingTimeInterval(-4)),
            ClipboardItem.text("Maya Chen", source: mail, at: yesterday.addingTimeInterval(-8))
        ]
        let meeting = ClipboardItem.text("""
            Dock icon review with Maya
            Friday, 10:30–11:00 AM
            https://example.com/meet/icon-review

            Agenda
            • Check the icons against light and dark wallpapers.
            • Compare the blue and orange versions at 32 pixels.
            • Pick two colors for the release notes.

            Before the call
            Send the latest mockups to maya@example.com.
            """, source: mail, at: yesterday.addingTimeInterval(-3600))
        let history = [brief, link] + icons + contact + [
            ClipboardItem.text("App icon color palette", source: notes, at: yesterday.addingTimeInterval(-1800)),
            ClipboardItem.text("https://example.com/style-guide", source: safari, at: yesterday.addingTimeInterval(-1805)),
            meeting,
            ClipboardItem.text("studio@example.com", source: mail, at: yesterday.addingTimeInterval(-3605))
        ]
        try await persistence.save(ClipboardHistory(items: history))
        return (icons, contact, brief, meeting, link, history.count)
    }

    func panel(_ view: some View, width: CGFloat, height: CGFloat, windows: HistoryWindows? = nil) -> NSPanel {
        let edge = NSScreen.screens.map(\.frame.maxX).max() ?? 0
        let rect = NSRect(x: edge + 500, y: 0, width: width, height: height)
        let panel = ScreenshotPanel(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        windows?.position(panel, in: rect.insetBy(dx: -500, dy: 0))
        let host = NSHostingView(rootView: view.modifier(PasketAppearance(preferences: appearance))
            .modifier(PasketAccentColor(preferences: accent))
            .environment(\.appearsActive, true))
        host.sizingOptions = []
        panel.contentView = host
        panel.orderFrontRegardless()
        panel.makeKey()
        return panel
    }

    // Send events to the offscreen view's own handlers only.
    func input(_ key: Int, characters: String = "", modifiers: NSEvent.ModifierFlags = [], to panel: NSPanel) async throws {
        try await Task.sleep(for: .milliseconds(150))
        let option = key == kVK_Option
        let event = NSEvent.keyEvent(with: option ? .flagsChanged : .keyDown, location: .zero,
                                    modifierFlags: option ? [.option] : modifiers, timestamp: 0, windowNumber: 0,
                                    context: nil, characters: characters, charactersIgnoringModifiers: characters,
                                    isARepeat: false, keyCode: UInt16(key))!
        func handle(_ view: NSView) -> Bool {
            if let capture = view as? ShortcutEventMonitor.CaptureView {
                if option, let flags = capture.onFlagsChanged {
                    flags(event)
                    return true
                }
                if !option, capture.onKeyDown?(event) == true { return true }
            }
            return view.subviews.contains(where: handle)
        }
        guard handle(panel.contentView!) else { throw CocoaError(.featureUnsupported) }
    }

    func save(_ name: String, _ panels: NSPanel..., preview: Bool = false) async throws {
        defer {
            for panel in panels {
                panel.orderOut(nil)
                panel.contentView = nil
            }
        }
        try await Task.sleep(for: .milliseconds(500))
        let windows = panels.flatMap { [$0] + ($0.childWindows ?? []) }
        guard windows.count == panels.count + (preview ? 1 : 0) else { throw CocoaError(.fileReadUnknown) }
        let url = output.appendingPathComponent("\(name).png")
        try renderer.write(windows, to: url)
        print(url.lastPathComponent)
    }
}

// A bitmap redraw skips the backdrop that Liquid Glass samples. Composite the
// actual layer trees and a fixed wallpaper in one pass, without capturing a screen.
@MainActor
private struct WindowRenderer {
    let queue: MTLCommandQueue
    let context: CIContext
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    init() throws {
        guard let queue = MTLCreateSystemDefaultDevice()?.makeCommandQueue() else {
            throw CocoaError(.featureUnsupported)
        }
        self.queue = queue
        context = CIContext(mtlCommandQueue: queue)
    }

    func write(_ windows: [NSWindow], to url: URL) throws {
        let layers = try windows.map { window -> CALayer in
            guard let view = window.contentView else { throw CocoaError(.fileReadUnknown) }
            view.layoutSubtreeIfNeeded()
            view.displayIfNeeded()
            guard let layer = view.layer else { throw CocoaError(.fileReadUnknown) }
            return layer
        }
        CATransaction.flush()
        guard let scale = windows.first?.backingScaleFactor, let height = layers.map(\.bounds.height).max() else {
            throw CocoaError(.fileReadUnknown)
        }
        let inset: CGFloat = 32
        let width = layers.map(\.bounds.width).reduce(0, +) + CGFloat(layers.count - 1) * TimelineFrames.gap
        let bounds = CGRect(x: 0, y: 0, width: (width + 2 * inset) * scale, height: (height + 2 * inset) * scale).integral
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: Int(bounds.width), height: Int(bounds.height), mipmapped: false
        )
        descriptor.usage = [.renderTarget, .shaderRead, .shaderWrite]
        guard let texture = queue.device.makeTexture(descriptor: descriptor) else { throw CocoaError(.fileWriteUnknown) }
        let renderer = CARenderer(mtlTexture: texture, options: [
            kCARendererColorSpace: colorSpace, kCARendererMetalCommandQueue: queue
        ])
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let desktop = wallpaper(in: bounds)
        // Each window is disposable. Move its finished content into the scene
        // only after the app has laid out its native fields, previews and menus.
        var x = inset
        for (window, layer) in zip(windows, layers) {
            layer.removeFromSuperlayer()
            layer.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
            layer.frame.origin = CGPoint(x: x * scale, y: (bounds.midY - layer.frame.height / 2).rounded())
            if window.hasShadow {
                // WindowServer normally casts this shadow. Keep the glass interior clear.
                let outline = RoundedRectangle(cornerRadius: PasketShape.panelRadius, style: .continuous)
                layer.shadowPath = outline.path(in: layer.bounds).cgPath
                    .copy(strokingWithWidth: 7, lineCap: .round, lineJoin: .round, miterLimit: 1)
                layer.shadowOpacity = 0.34
                layer.shadowRadius = 10
                layer.shadowOffset = CGSize(width: 0, height: 5)
            }
            desktop.addSublayer(layer)
            x += layer.bounds.width + TimelineFrames.gap
        }
        renderer.layer = desktop
        renderer.bounds = bounds
        CATransaction.commit()
        CATransaction.flush()
        renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
        renderer.addUpdate(bounds)
        renderer.render()
        renderer.endFrame()

        // Core Image reads the texture on the same Metal queue, after composition.
        guard let image = CIImage(mtlTexture: texture, options: [.colorSpace: colorSpace]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try context.writePNGRepresentation(of: image, to: url, format: .RGBA8, colorSpace: colorSpace)
    }

    private func wallpaper(in bounds: CGRect) -> CALayer {
        let desktop = CAGradientLayer()
        desktop.frame = bounds
        let aurora = ClipboardImageBackground.aurora.colors
        desktop.type = .radial
        desktop.colors = [aurora[0], NSColor.white.cgColor] + aurora
        desktop.locations = [0, 0.42, 0.47, 0.64, 1]
        desktop.startPoint = CGPoint(x: 0.15, y: 1.6)
        desktop.endPoint = CGPoint(x: 1.53, y: -0.87)
        return desktop
    }
}
