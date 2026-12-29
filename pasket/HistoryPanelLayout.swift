import AppKit
import ApplicationServices
import Observation

nonisolated enum HistoryPanelMode: String, CaseIterable, Sendable {
    case full, compact

    var title: String { rawValue.capitalized }
}

nonisolated enum FullHistoryView: String, CaseIterable, Sendable {
    case timeline, list

    var title: String { rawValue.capitalized }
    var layout: HistoryPanelLayout { self == .timeline ? .timeline : .standard }
}

// Keep the live panel independent of the user's saved opening preference.
@MainActor @Observable
final class HistoryPanelPresentation {
    var layout: HistoryPanelLayout

    init(layout: HistoryPanelLayout = .timeline) {
        self.layout = layout
    }
}

nonisolated enum HistoryPanelLayout: String, CaseIterable, Sendable {
    case standard, compact, timeline

    var size: CGSize {
        switch self {
        case .standard: CGSize(width: 800, height: 520)
        case .compact: CGSize(width: 440, height: 384)
        case .timeline: CGSize(width: 920, height: 580)
        }
    }

    func frame(in screen: CGRect, near caret: CGRect? = nil) -> CGRect {
        var origin = CGPoint(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2)
        if self == .compact, let caret {
            let below = caret.minY - 8 - size.height
            let above = caret.maxY + 8
            if below >= screen.minY || above + size.height <= screen.maxY {
                origin.x = min(max(screen.minX, caret.minX - 18), screen.maxX - size.width)
                origin.y = below >= screen.minY ? below : above
            }
        }
        return CGRect(origin: origin, size: size)
    }

    // Read only the selection geometry, without requesting additional permissions.
    @MainActor static func caretFrame(in application: NSRunningApplication) -> CGRect? {
        guard AXIsProcessTrusted(), let primary = NSScreen.screens.first else { return nil }
        let app = AXUIElementCreateApplication(application.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.05)
        var element: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &element) == .success,
              let element, CFGetTypeID(element) == AXUIElementGetTypeID() else { return nil }
        let field = element as! AXUIElement
        AXUIElementSetMessagingTimeout(field, 0.05)
        var range: CFTypeRef?
        var bounds: CFTypeRef?
        var rect = CGRect.zero
        guard AXUIElementCopyAttributeValue(field, kAXSelectedTextRangeAttribute as CFString, &range) == .success,
              let range, AXUIElementCopyParameterizedAttributeValue(
                field, kAXBoundsForRangeParameterizedAttribute as CFString, range, &bounds) == .success,
              let bounds, CFGetTypeID(bounds) == AXValueGetTypeID(),
              AXValueGetValue(bounds as! AXValue, .cgRect, &rect), rect.height > 0 else { return nil }
        rect.origin.y = primary.frame.maxY - rect.maxY
        return rect
    }
}
