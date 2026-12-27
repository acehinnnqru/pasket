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

nonisolated enum ClipboardImageBackground: String, CaseIterable, Sendable {
    case transparent = "None"
    case aurora = "Aurora"
    case sunset = "Sunset"
    case mint = "Mint"
    case graphite = "Graphite"

    var gap: Int { self == .transparent ? 12 : 16 }
    var inset: Int { self == .transparent ? 0 : 32 }

    // Share sRGB stops between the menu swatches and the exported PNG.
    var colors: [CGColor] {
        let stops: [Int] = switch self {
        case .transparent: []
        case .aurora: [0x78DCFF, 0x6276F8, 0xB46AF2]
        case .sunset: [0xFFB873, 0xFC728A, 0xDA509D]
        case .mint: [0xA6F5CE, 0x38CEB6, 0x188DA6]
        case .graphite: [0x596172, 0x343947, 0x171923]
        }
        return stops.map { rgb in
            CGColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                    blue: CGFloat(rgb & 255) / 255, alpha: 1)
        }
    }
}

nonisolated struct ClipboardImageMergeStyle: Sendable {
    var background: ClipboardImageBackground = .transparent
    // Follow the background default until the user explicitly chooses a corner style.
    private var roundedOverride: Bool?
    var roundedCorners: Bool {
        get { roundedOverride ?? (background != .transparent) }
        set { roundedOverride = newValue }
    }

    init(background: ClipboardImageBackground = .transparent, roundedCorners: Bool? = nil) {
        self.background = background
        roundedOverride = roundedCorners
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

    func canvas(for sizes: [(width: Int, height: Int)], background: ClipboardImageBackground) throws
        -> (width: Int, height: Int, frames: [CGRect]) {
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
        let width = widths.reduce(0, +) + (columns - 1) * background.gap + 2 * background.inset
        let height = heights.reduce(0, +) + (heights.count - 1) * background.gap + 2 * background.inset
        guard width <= ClipboardLimits.imagePixels / height else { throw ClipboardStorageError.largeImage }

        // Fill rows from the top while Core Graphics draws from the bottom left.
        var x = background.inset, top = height - background.inset
        var frames: [CGRect] = []
        for (index, size) in sizes.enumerated() {
            let column = index % columns, row = index / columns
            if column == 0, row > 0 {
                x = background.inset
                top -= heights[row - 1] + background.gap
            }
            frames.append(CGRect(x: x + (widths[column] - size.width) / 2,
                                 y: top - (heights[row] - size.height) / 2 - size.height,
                                 width: size.width, height: size.height))
            x += widths[column] + background.gap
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
