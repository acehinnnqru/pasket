import CoreGraphics
import Foundation

nonisolated enum ClipboardTextSeparator: String, CaseIterable, Identifiable {
    case newline, space, blankLine, none
    var id: Self { self }
    var title: String {
        switch self {
        case .newline: "New Line"
        case .space: "Space"
        case .blankLine: "Blank Line"
        case .none: "None"
        }
    }
    var value: String {
        switch self {
        case .newline: "\n"
        case .space: " "
        case .blankLine: "\n\n"
        case .none: ""
        }
    }
}

nonisolated enum ClipboardImageMergeLayout: CaseIterable, Sendable {
    case horizontal, vertical, grid

    static func defaultLayout(for count: Int) -> Self {
        count > 2 ? .grid : .horizontal
    }

    var title: String {
        switch self {
        case .horizontal: "Side by Side"
        case .vertical: "Top to Bottom"
        case .grid: "Grid"
        }
    }

    func canvas(for sizes: [(width: Int, height: Int)]) throws -> (width: Int, height: Int, frames: [CGRect]) {
        let columns = switch self {
        case .horizontal: sizes.count
        case .vertical: 1
        case .grid: Int(ceil(sqrt(Double(sizes.count))))
        }
        var widths = Array(repeating: 0, count: columns)
        var heights = Array(repeating: 0, count: (sizes.count + columns - 1) / columns)
        for (index, size) in sizes.enumerated() {
            widths[index % columns] = max(widths[index % columns], size.width)
            heights[index / columns] = max(heights[index / columns], size.height)
        }
        let width = widths.reduce(0, +)
        let height = heights.reduce(0, +)
        guard width <= ClipboardLimits.imagePixels / height else { throw ClipboardStorageError.largeImage }

        // Fill rows from the top while Core Graphics draws from the bottom left.
        var x = 0, top = height
        var frames: [CGRect] = []
        for (index, size) in sizes.enumerated() {
            let column = index % columns, row = index / columns
            if column == 0, row > 0 {
                x = 0
                top -= heights[row - 1]
            }
            frames.append(CGRect(x: x + (widths[column] - size.width) / 2,
                                 y: top - (heights[row] - size.height) / 2 - size.height,
                                 width: size.width, height: size.height))
            x += widths[column]
        }
        return (width, height, frames)
    }
}

nonisolated enum ClipboardBatch {
    static func canMergeImages(_ items: [ClipboardItem]) -> Bool {
        items.count > 1 && items.allSatisfy(\.hasImagePreview)
    }

    static func canCombine(_ items: [ClipboardItem]) -> Bool {
        !items.isEmpty && (items.allSatisfy { [.text, .link, .email].contains($0.kind) }
            || items.allSatisfy { $0.kind == .file }
            || items.allSatisfy { $0.kind == .image })
    }

    static let unsupportedMessage = "Paste Together supports text, links, and emails together, a group of images, or a group of files. Use a paste queue for mixed content."
}
