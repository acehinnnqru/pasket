import AppKit
import CoreImage
import CoreText
import SwiftUI
import UniformTypeIdentifiers

nonisolated struct ClipboardShareImage: Sendable, Transferable {
    let image: CGImage
    let png: Data
    let background: ClipboardImageBackground

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { $0.png }
            .suggestedFileName("Pasket.png")
    }

    private typealias Pin = ClipboardTextPinLayout
    private static let scale: CGFloat = 3
    private static let margin = 2 * Pin.horizontalInset
    private static let gap = Pin.verticalInset
    private static let width = Pin.width + 2 * margin
    private static let maximumHeight = CGFloat(ClipboardLimits.imagePixels) / (width * scale * scale)

    private enum Content {
        case text(CTFrame)
        case image(CGImage)
    }

    private struct Element {
        let content: Content
        let rect: CGRect
    }

    // Keep Core Text measurement, drawing and PNG encoding off the UI thread.
    @concurrent static func render(_ items: [ClipboardShareItem],
                                   background: ClipboardImageBackground) async throws -> Self {
        guard !items.isEmpty, background != .transparent else { throw ClipboardStorageError.invalidImage }
        let dark = background == .graphite
        let (elements, contentHeight) = try layout(items, dark: dark)
        // Center small selections on a landscape canvas. Long ones grow vertically.
        let height = max(contentHeight, width * 9 / 16)
        guard height <= maximumHeight else { throw ClipboardStorageError.largeImage }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: Int(width * scale), height: Int(height * scale),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw ClipboardStorageError.invalidImage }
        context.scaleBy(x: scale, y: scale)
        context.interpolationQuality = .high
        try drawBackground(background, in: bounds, context: context)
        let hasText = elements.contains { if case .text = $0.content { true } else { false } }
        let frost = hasText ? try blurredBackground(context) : nil

        for element in elements {
            try Task.checkCancellation()
            var rect = element.rect
            rect.origin.y = height - rect.maxY - (height - contentHeight) / 2
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: -4 * scale), blur: 10 * scale,
                              color: CGColor(gray: 0, alpha: 0.2))
            switch element.content {
            case .image(let image):
                context.draw(image, in: rect)
            case .text(let frame):
                let path = RoundedRectangle(cornerRadius: PasketShape.panelRadius, style: .continuous)
                    .path(in: rect).cgPath
                context.addPath(path)
                context.setFillColor(gray: 0, alpha: 1)
                context.fillPath()
                context.setShadow(offset: .zero, blur: 0, color: nil)
                context.addPath(path)
                context.clip()
                if let frost { context.draw(frost, in: bounds) }
                context.setFillColor(gray: dark ? 0 : 1, alpha: dark ? 0.32 : 0.58)
                context.fill(rect)
                context.addPath(path)
                context.setStrokeColor(gray: 1, alpha: dark ? 0.32 : 0.8)
                context.setLineWidth(1.5)
                context.strokePath()
                let textBounds = CTFrameGetPath(frame).boundingBox
                context.translateBy(x: rect.midX - textBounds.midX, y: rect.midY - textBounds.midY)
                context.textMatrix = .identity
                CTFrameDraw(frame, context)
            }
            context.restoreGState()
        }
        try Task.checkCancellation()
        guard let image = context.makeImage() else { throw ClipboardStorageError.invalidImage }
        let png = try ClipboardPersistence.encodePNG(image)
        guard png.count <= ClipboardLimits.imageBytes else { throw ClipboardStorageError.largeImage }
        return Self(image: image, png: png, background: background)
    }

    private static func layout(_ items: [ClipboardShareItem], dark: Bool) throws -> ([Element], CGFloat) {
        var elements: [Element] = []
        var top = margin
        var index = 0
        while index < items.count {
            try Task.checkCancellation()
            guard top < maximumHeight else { throw ClipboardStorageError.largeImage }
            let item = items[index]
            index += 1
            switch item {
            case .text(let text):
                let frame = try textFrame(text, dark: dark, fitSingleLine: items.count == 1)
                let textSize = CTFrameGetPath(frame).boundingBox.size
                let cardWidth = max(Pin.minimumWidth, textSize.width + 2 * Pin.horizontalInset)
                let height = textSize.height + 2 * Pin.verticalInset
                let rect = CGRect(x: (width - cardWidth) / 2, y: top, width: cardWidth, height: height)
                elements.append(Element(content: .text(frame), rect: rect))
                top += height + gap
            case .image(let first):
                // Pair adjacent images without moving any past a text card. Fit the
                // entire row to a common height, preserving every source pixel's aspect.
                var row = [first]
                if index < items.count, case .image(let second) = items[index] {
                    row.append(second)
                    index += 1
                }
                let ratios = row.map { CGFloat($0.width) / CGFloat($0.height) }
                let sum = ratios.reduce(0, +)
                let spacing = row.count == 1 ? 0 : gap
                let height = min((Pin.width - spacing) / sum, Pin.width * 1.5)
                var x = (width - height * sum - spacing) / 2
                for (image, ratio) in zip(row, ratios) {
                    let rect = CGRect(x: x, y: top, width: height * ratio, height: height)
                    elements.append(Element(content: .image(image), rect: rect))
                    x = rect.maxX + gap
                }
                top += height + gap
            }
        }
        return (elements, ceil(top - gap + margin))
    }

    private static func textFrame(_ text: String, dark: Bool, fitSingleLine: Bool) throws -> CTFrame {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = Pin.lineSpacing
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: Pin.fontSize),
            .paragraphStyle: paragraph,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: dark ? 1 : 0.08, alpha: 1)
        ]
        let lineWidth = Pin.width - 2 * Pin.horizontalInset
        let string = NSAttributedString(string: text, attributes: attributes)
        let setter = CTFramesetterCreateWithAttributedString(string)
        let range = CFRange(location: 0, length: string.length)
        var fitted = CFRange()
        let size = CTFramesetterSuggestFrameSizeWithConstraints(
            setter, range, nil, CGSize(width: lineWidth, height: maximumHeight), &fitted)
        guard fitted.length == string.length else { throw ClipboardStorageError.largeImage }
        let rect = CGRect(x: 0, y: 0, width: lineWidth, height: ceil(size.height) + 1)
        let frame = CTFramesetterCreateFrame(setter, range, CGPath(rect: rect, transform: nil), nil)
        guard CTFrameGetVisibleStringRange(frame).length == string.length else { throw ClipboardStorageError.largeImage }
        if fitSingleLine, CFArrayGetCount(CTFrameGetLines(frame)) == 1 {
            var snug = rect
            snug.size.width = min(lineWidth, ceil(size.width) + 1)
            let centered = CTFramesetterCreateFrame(setter, range, CGPath(rect: snug, transform: nil), nil)
            if CTFrameGetVisibleStringRange(centered).length == string.length { return centered }
        }
        return frame
    }

    private static func drawBackground(_ background: ClipboardImageBackground, in bounds: CGRect,
                                       context: CGContext) throws {
        guard let gradient = CGGradient(colorsSpace: context.colorSpace, colors: background.colors as CFArray,
                                        locations: nil) else { throw ClipboardStorageError.invalidImage }
        context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: bounds.maxY),
                                   end: CGPoint(x: bounds.maxX, y: 0), options: [])

        // Curved bands of light give the glass something to diffuse, even on a short note.
        let light = [0, 0.32, 0.06, 0].map { CGColor(gray: 1, alpha: $0) }
        guard let glow = CGGradient(colorsSpace: context.colorSpace, colors: light as CFArray,
                                    locations: [0, 0.72, 0.78, 1]) else { throw ClipboardStorageError.invalidImage }
        let radius = min(bounds.width, bounds.height)
        for center in [CGPoint(x: bounds.width * 0.18, y: bounds.maxY + radius * 0.28),
                       CGPoint(x: bounds.width * 0.82, y: -radius * 0.3)] {
            context.drawRadialGradient(glow, startCenter: center, startRadius: 0,
                                       endCenter: center, endRadius: radius, options: [])
        }
    }

    // A window material can't be captured into a portable PNG. Blur the generated
    // backdrop once at point resolution, then clip that same bitmap to each card.
    private static let filters = CIContext(options: [.cacheIntermediates: false])

    private static func blurredBackground(_ context: CGContext) throws -> CGImage {
        guard let bitmap = context.makeImage() else { throw ClipboardStorageError.invalidImage }
        let input = CIImage(cgImage: bitmap).transformed(by: CGAffineTransform(scaleX: 1 / scale, y: 1 / scale))
        let blurred = input.clampedToExtent().applyingGaussianBlur(sigma: 12)
        guard let result = filters.createCGImage(blurred, from: input.extent) else {
            throw ClipboardStorageError.invalidImage
        }
        return result
    }
}
