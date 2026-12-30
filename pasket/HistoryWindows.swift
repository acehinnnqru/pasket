import AppKit
import SwiftUI

// The child belongs to one history presentation. Showing or resizing it must
// never take key status from the search field or activate the paste target.
final class HistoryWindows {
    private static let previewExitKey = "timelinePreviewExit"
    private weak var panel: NSPanel?
    private var child: NSPanel?
    private let appearance: AppearancePreferences
    let accentColor: AccentColorPreferences
    private var frames: TimelineFrames?

    init(appearance: AppearancePreferences, accentColor: AccentColorPreferences) {
        self.accentColor = accentColor
        self.appearance = appearance
    }

    func position(_ panel: NSPanel, in screen: CGRect) {
        self.panel = panel
        apply(TimelineFrames(in: screen, width: appearance.timelineWidth,
                             previewWidth: appearance.timelinePreviewWidth))
    }

    private func apply(_ frames: TimelineFrames) {
        self.frames = frames
        panel?.setFrame(frames.history, display: true)
        child?.setFrame(frames.preview, display: true)
    }

    func hidePreview() {
        guard let child else { return }
        panel?.removeChildWindow(child)
        child.orderOut(nil)
        child.contentView = nil
        self.child = nil
    }

    // Keep the child attached and interactive until the hover dismissal completes.
    func fadeOutPreview(completion: @escaping @MainActor () -> Void) {
        guard let layer = child?.contentView?.layer else { completion(); return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.duration = 0.08
        fade.timingFunction = CAMediaTimingFunction(name: .easeIn)
        fade.fillMode = .forwards
        fade.isRemovedOnCompletion = false
        CATransaction.begin()
        CATransaction.setCompletionBlock {
            Task { @MainActor in completion() }
        }
        layer.add(fade, forKey: Self.previewExitKey)
        CATransaction.commit()
    }

    func cancelPreviewFadeOut() {
        child?.contentView?.layer?.removeAnimation(forKey: Self.previewExitKey)
    }

    func present<Detail: View>(_ detail: Detail, reduceMotion: Bool) {
        guard let panel, panel.isVisible, let frames else { return }
        if let host = child?.contentView as? NSHostingView<Detail> {
            host.rootView = detail
            return
        }
        let window = TimelineDetailPanel(contentRect: frames.preview, styleMask: [.borderless, .nonactivatingPanel],
                                         backing: .buffered, defer: false)
        window.title = "Timeline Preview"
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.appearance = panel.appearance
        window.backgroundColor = .clear
        window.level = panel.level
        window.hasShadow = true
        window.hidesOnDeactivate = false
        window.animationBehavior = .none
        window.collectionBehavior = panel.collectionBehavior
        window.acceptsMouseMovedEvents = true
        let host = NSHostingView(rootView: detail)
        host.sizingOptions = []
        window.contentView = host
        window.setFrame(frames.preview, display: false)
        child = window
        panel.addChildWindow(window, ordered: .above)
        window.orderFrontRegardless()
        window.applyClipboardEntrance(animated: !appearance.keepTimelinePreviewOpen && !reduceMotion)
    }

    func resetWidth(preview: Bool) {
        if preview { appearance.timelinePreviewWidth = TimelineFrames.defaultPreviewWidth }
        else { appearance.timelineWidth = TimelineFrames.defaultWidth }
        if let panel, let screen = panel.screen { position(panel, in: screen.visibleFrame) }
    }

    func resize(preview: Bool, left: Bool, to x: CGFloat, finished: Bool) {
        guard let frames, let screen = panel?.screen?.visibleFrame else { return }
        let result = frames.resized(in: screen, preview: preview, left: left, to: x, previewVisible: child != nil)
        apply(result)
        if finished {
            if preview { appearance.timelinePreviewWidth = result.preview.width }
            else { appearance.timelineWidth = result.history.width }
        }
    }
}

private final class TimelineDetailPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// Keep the same hosting view as the preview data changes, preserving scrolling
// and text selection when unrelated history state updates.
struct TimelinePreviewHost<Detail: View>: NSViewRepresentable {
    let windows: HistoryWindows
    let detail: Detail?

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        if let detail { windows.present(detail, reduceMotion: context.environment.pasketReduceMotion) }
        else { windows.hidePreview() }
    }
}

struct HistoryResizeEdges: ViewModifier {
    let windows: HistoryWindows?
    var preview = false

    func body(content: Content) -> some View {
        content.overlay {
            if let windows {
                HStack(spacing: 0) {
                    WidthHandle(windows: windows, preview: preview, left: true).frame(width: 6)
                    Spacer(minLength: 0)
                    WidthHandle(windows: windows, preview: preview, left: false).frame(width: 6)
                }
                .padding(.vertical, PasketShape.panelRadius)
            }
        }
    }
}

private struct WidthHandle: NSViewRepresentable {
    let windows: HistoryWindows
    let preview: Bool
    let left: Bool

    func makeNSView(context: Context) -> Handle { Handle() }

    func updateNSView(_ view: Handle, context: Context) {
        view.onReset = { [weak windows] in windows?.resetWidth(preview: preview) }
        view.onResize = { [weak windows] x, finished in
            windows?.resize(preview: preview, left: left, to: x, finished: finished)
        }
        view.left = left
    }

    final class Handle: NSView {
        var onReset: (() -> Void)?
        var onResize: ((CGFloat, Bool) -> Void)?
        var left = false
        private var offset: CGFloat?
        private var dragged = false

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .resizeLeftRight)
        }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 { onReset?(); return }
            guard let window else { return }
            offset = event.locationInWindow.x - (left ? 0 : window.frame.width)
            dragged = false
        }

        override func mouseDragged(with event: NSEvent) {
            dragged = true
            resize(event, finished: false)
        }

        override func mouseUp(with event: NSEvent) {
            if dragged { resize(event, finished: true) }
            offset = nil
            dragged = false
        }

        private func resize(_ event: NSEvent, finished: Bool) {
            guard let window, let offset else { return }
            let x = window.convertPoint(toScreen: event.locationInWindow).x - offset
            onResize?(x.rounded(), finished)
        }
    }
}
