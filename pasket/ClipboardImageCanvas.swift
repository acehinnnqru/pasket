import AppKit
import SwiftUI
import VisionKit

struct ClipboardImagePinLayout: Equatable {
    let imageSize: CGSize

    var stacksControls: Bool { imageSize.height > imageSize.width }

    // Two 32 × 28 buttons with a 6-point gap and inset on each side.
    private var minimumScale: CGFloat {
        let controls = stacksControls ? CGSize(width: 44, height: 74) : CGSize(width: 82, height: 40)
        return min(fitScale, max(controls.width / imageSize.width, controls.height / imageSize.height))
    }

    private var fitScale: CGFloat { min(480 / imageSize.width, 400 / imageSize.height) }

    var minimumSize: CGSize { size(at: minimumScale) }
    var initialSize: CGSize { size(at: max(minimumScale, min(1, fitScale))) }

    private func size(at scale: CGFloat) -> CGSize {
        CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
    }

    func zoomedFrame(_ frame: CGRect, factor: CGFloat, anchor: CGPoint, in screen: CGRect) -> CGRect {
        let limit = min(screen.width / imageSize.width, screen.height / imageSize.height)
        let scale = min(limit, max(minimumScale, frame.width * factor / imageSize.width))
        let newSize = size(at: scale)
        // Keep the point under the pointer stationary until a screen edge intervenes.
        let x = frame.minX + anchor.x * (1 - newSize.width / frame.width)
        let y = frame.minY + anchor.y * (1 - newSize.height / frame.height)
        return CGRect(x: max(screen.minX, min(x, screen.maxX - newSize.width)),
                      y: max(screen.minY, min(y, screen.maxY - newSize.height)),
                      width: newSize.width, height: newSize.height)
    }
}

struct ClipboardImageCanvas: NSViewRepresentable {
    var image: NSImage?

    func makeNSView(context: Context) -> ClipboardImageCanvasView {
        ClipboardImageCanvasView()
    }

    func updateNSView(_ nsView: ClipboardImageCanvasView, context: Context) {
        nsView.setImage(image)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ClipboardImageCanvasView,
                      context: Context) -> CGSize? {
        // The image must not contribute its pixel dimensions to the panel's layout.
        CGSize(width: proposal.width ?? 0, height: proposal.height ?? 0)
    }
}

final class ClipboardImageCanvasView: NSView {
    private var sourceImage: NSImage?
    private(set) var bitmap: CGImage?

    var imageContentsRect: CGRect {
        guard let bitmap, bounds.width > 0, bounds.height > 0 else { return .zero }
        let scale = min(bounds.width / CGFloat(bitmap.width), bounds.height / CGFloat(bitmap.height))
        let size = CGSize(width: CGFloat(bitmap.width) * scale, height: CGFloat(bitmap.height) * scale)
        return CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                      width: size.width, height: size.height)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    required init?(coder: NSCoder) { return nil }

    func setImage(_ image: NSImage?) {
        guard sourceImage !== image else { return }
        sourceImage = image
        bitmap = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        needsDisplay = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.clear(bounds)
        let rect = imageContentsRect
        guard let bitmap, !rect.isEmpty else { return }
        context.interpolationQuality = .high
        context.draw(bitmap, in: rect)
    }
}

struct ClipboardSelectableImageCanvas: NSViewRepresentable {
    let image: NSImage
    let resetsSelection: Bool
    let onSelectionChange: (String) -> Void

    static var isSupported: Bool { ImageAnalyzer.isSupported }

    func makeNSView(context: Context) -> PreviewView {
        PreviewView()
    }

    func updateNSView(_ nsView: PreviewView, context: Context) {
        nsView.onSelectionChange = onSelectionChange
        nsView.setImage(image, resetsSelection: resetsSelection)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: PreviewView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 0, height: proposal.height ?? 0)
    }

    static func dismantleNSView(_ nsView: PreviewView, coordinator: ()) {
        nsView.onSelectionChange = nil
        nsView.stopAnalysis()
    }

    final class PreviewView: NSView, ImageAnalysisOverlayViewDelegate {
        private static let analyzer = ImageAnalyzer()
        private let canvas = ClipboardImageCanvasView()
        private let overlay = ImageAnalysisOverlayView()
        private var image: NSImage?
        private var analysisTask: Task<Void, Never>?
        private var startedAnalysis = false
        private var resetsSelection = false
        var onSelectionChange: ((String) -> Void)?

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            canvas.frame = bounds
            canvas.autoresizingMask = [.width, .height]
            addSubview(canvas)
            overlay.frame = bounds
            overlay.autoresizingMask = [.width, .height]
            overlay.delegate = self
            overlay.preferredInteractionTypes = .textSelection
            overlay.isSupplementaryInterfaceHidden = true
            overlay.isHidden = true
            addSubview(overlay)
            overlay.addTrackingArea(NSTrackingArea(rect: .zero,
                                                  options: [.mouseMoved, .cursorUpdate, .activeAlways, .inVisibleRect],
                                                  owner: self, userInfo: nil))
        }

        required init?(coder: NSCoder) { return nil }

        func setImage(_ image: NSImage, resetsSelection: Bool) {
            if self.image !== image {
                stopAnalysis()
                self.image = image
                canvas.setImage(image)
                overlay.setContentsRectNeedsUpdate()
                updateVisibility()
            }
            if resetsSelection && !self.resetsSelection && overlay.hasActiveTextSelection {
                overlay.resetSelection()
            }
            self.resetsSelection = resetsSelection
        }

        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            overlay.setContentsRectNeedsUpdate()
        }

        override func cursorUpdate(with event: NSEvent) {
            updateTextCursor(at: event.locationInWindow)
        }

        override func mouseMoved(with event: NSEvent) {
            updateTextCursor(at: event.locationInWindow)
        }

        private func updateTextCursor(at windowPoint: CGPoint) {
            // Timeline's child panel leaves the keyboard with its parent.
            guard let window, window.isKeyWindow || window.parent?.isKeyWindow == true,
                  visibleRect.contains(convert(windowPoint, from: nil)) else { return }
            let point = overlay.convert(windowPoint, from: nil)
            let cursor: NSCursor = !overlay.isHidden && overlay.hasText(at: point) ? .iBeam : .arrow
            cursor.set()
        }

        private func refreshTextCursor() {
            guard let window else { return }
            updateTextCursor(at: window.mouseLocationOutsideOfEventStream)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self)
            if let window {
                center.addObserver(self, selector: #selector(updateVisibility),
                                   name: NSWindow.didChangeOcclusionStateNotification, object: window)
            }
            updateVisibility()
        }

        override func viewDidHide() {
            super.viewDidHide()
            updateVisibility()
        }

        override func viewDidUnhide() {
            super.viewDidUnhide()
            updateVisibility()
        }

        private var isPreviewVisible: Bool {
            guard let window else { return false }
            return window.isVisible && window.occlusionState.contains(.visible) && !isHiddenOrHasHiddenAncestor
        }

        @objc private func updateVisibility() {
            guard isPreviewVisible else {
                stopAnalysis()
                return
            }
            guard !startedAnalysis, let bitmap = canvas.bitmap else { return }
            startedAnalysis = true
            analysisTask = Task { [weak self] in
                do {
                    // Skip previews passed over during rapid keyboard navigation.
                    try await Task.sleep(for: .milliseconds(200))
                    try Task.checkCancellation()
                    let analysis = try await Self.analyzer.analyze(bitmap, orientation: .up,
                                                                  configuration: .init(.text))
                    try Task.checkCancellation()
                    guard let self, isPreviewVisible, analysis.hasResults(for: .text) else { return }
                    overlay.analysis = analysis
                    overlay.isHidden = false
                    refreshTextCursor()
                } catch {
                    // Live Text is optional. The bitmap remains usable if analysis is unavailable.
                }
            }
        }

        func stopAnalysis() {
            analysisTask?.cancel()
            analysisTask = nil
            startedAnalysis = false
            if overlay.hasActiveTextSelection { overlay.resetSelection() }
            overlay.isHidden = true
            overlay.analysis = nil
            refreshTextCursor()
        }

        func contentsRect(for overlayView: ImageAnalysisOverlayView) -> CGRect {
            let rect = overlayView.convert(canvas.imageContentsRect, from: canvas)
            let bounds = overlayView.bounds
            guard !rect.isEmpty, !bounds.isEmpty else { return .zero }
            // VisionKit maps recognized text into a unit rectangle, independent of the view size.
            return CGRect(x: (rect.minX - bounds.minX) / bounds.width,
                          y: (rect.minY - bounds.minY) / bounds.height,
                          width: rect.width / bounds.width,
                          height: rect.height / bounds.height)
        }

        func overlayView(_ overlayView: ImageAnalysisOverlayView, shouldBeginAt point: CGPoint,
                         forAnalysisType analysisType: ImageAnalysisOverlayView.InteractionTypes) -> Bool {
            overlayView.hasText(at: point) || overlayView.hasActiveTextSelection
        }

        func overlayView(_ overlayView: ImageAnalysisOverlayView, shouldShowMenuForEvent event: NSEvent,
                         atPoint point: CGPoint) -> Bool {
            // Command-C routes selected text through the clipboard store.
            false
        }

        func textSelectionDidChange(_ overlayView: ImageAnalysisOverlayView) {
            // AppKit may report a reset while SwiftUI is updating the representable.
            Task { @MainActor [weak self] in
                guard let self else { return }
                onSelectionChange?(overlay.hasActiveTextSelection ? overlay.selectedText : "")
            }
        }
    }
}

struct ClipboardAnimatedImageCanvas: NSViewRepresentable {
    let image: NSImage

    func makeNSView(context: Context) -> ImageView {
        let view = ImageView()
        view.animates = false
        view.imageScaling = .scaleProportionallyUpOrDown
        return view
    }

    func updateNSView(_ nsView: ImageView, context: Context) {
        if nsView.image !== image { nsView.image = image }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ImageView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 0, height: proposal.height ?? 0)
    }

    static func dismantleNSView(_ nsView: ImageView, coordinator: ()) {
        nsView.animates = false
        nsView.image = nil
    }

    final class ImageView: NSImageView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
            if let window {
                center.addObserver(self, selector: #selector(windowOcclusionDidChange(_:)),
                                   name: NSWindow.didChangeOcclusionStateNotification, object: window)
            }
            updatePlayback()
        }

        @objc private func windowOcclusionDidChange(_ notification: Notification) {
            updatePlayback()
        }

        private func updatePlayback() {
            let shouldAnimate = window.map { $0.isVisible && $0.occlusionState.contains(.visible) } ?? false
            if animates != shouldAnimate { animates = shouldAnimate }
        }
    }
}
