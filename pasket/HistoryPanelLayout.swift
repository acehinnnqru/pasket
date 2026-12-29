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
