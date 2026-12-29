import CoreGraphics
import Foundation

nonisolated enum HistoryPanelLayout: String, CaseIterable, Sendable {
    case timeline, list

    var title: String { rawValue.capitalized }

    static let size = CGSize(width: 800, height: 520)

    static func frame(in screen: CGRect) -> CGRect {
        CGRect(origin: CGPoint(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2), size: size)
    }
}

// Keep the pointer over the same row when the companion appears. Reserve its
// space before the dwell starts, only shifting the centered frame if needed.
nonisolated struct TimelineFrames: Equatable {
    static let defaultWidth: CGFloat = 680
    static let minimumWidth: CGFloat = 600
    static let minimumPreviewWidth: CGFloat = 280
    static let defaultPreviewWidth: CGFloat = 360
    static let gap: CGFloat = 12

    let history: CGRect
    let preview: CGRect

    private init(history: CGRect, preview: CGRect) {
        self.history = history
        self.preview = preview
    }

    init(in screen: CGRect, width: CGFloat, previewWidth: CGFloat, originX: CGFloat? = nil) {
        let available = screen.width - Self.gap
        let maxWidth = max(Self.minimumWidth, available - Self.minimumPreviewWidth)
        let width = min(max(width, Self.minimumWidth), maxWidth)
        let detail = min(max(previewWidth, Self.minimumPreviewWidth),
                         max(Self.minimumPreviewWidth, available - width))
        let centered = HistoryPanelLayout.frame(in: screen)
        let ideal = originX ?? (centered.midX - width / 2)
        let leftFits = ideal - screen.minX >= detail + Self.gap
        let rightFits = screen.maxX - (ideal + width) >= detail + Self.gap
        let onLeft = !rightFits && leftFits
        let maxX = screen.maxX - width - (onLeft ? 0 : detail + Self.gap)
        let x = max(screen.minX, min(ideal, maxX))
        history = CGRect(x: x, y: centered.minY, width: width, height: centered.height)
        let previewX = onLeft ? x - Self.gap - detail : history.maxX + Self.gap
        // On exceptionally narrow displays only, overlap the far edge rather than go offscreen.
        preview = CGRect(x: max(screen.minX, min(previewX, screen.maxX - detail)),
                         y: history.minY, width: detail, height: history.height)
    }

    // The opposite edge stays put. An attached neighbor on the dragged edge
    // moves with it, without changing width or flipping sides during the drag.
    func resized(in screen: CGRect, preview resizingPreview: Bool, left: Bool, to x: CGFloat,
                 previewVisible: Bool = true) -> Self {
        var target = resizingPreview ? preview : history
        var neighbor = resizingPreview ? history : preview
        let minimum = resizingPreview ? Self.minimumPreviewWidth : Self.minimumWidth
        let movesNeighbor = left == (neighbor.minX < target.minX)
        let reserve = movesNeighbor && previewVisible ? neighbor.width + Self.gap : 0
        let limit = left ? target.maxX - screen.minX : screen.maxX - target.minX
        let proposed = left ? target.maxX - x : x - target.minX
        let width = min(max(minimum, proposed), max(minimum, limit - reserve))
        let delta = (width - target.width) * (left ? -1 : 1)
        if left { target.origin.x += delta }
        target.size.width = width
        if !previewVisible {
            // While hidden the preview can change sides to accommodate the new history frame.
            return Self(in: screen, width: target.width, previewWidth: preview.width, originX: target.minX)
        }
        if movesNeighbor { neighbor.origin.x += delta }
        return resizingPreview ? Self(history: neighbor, preview: target) : Self(history: target, preview: neighbor)
    }
}
