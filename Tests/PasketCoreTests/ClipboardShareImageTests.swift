import AppKit
import CoreTransferable
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import PasketCore

@Suite(.serialized) @MainActor
struct ClipboardShareImageTests {
    private func solid(_ color: NSColor, width: Int, height: Int) throws -> ClipboardShareItem {
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(color.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return .image(try #require(context.makeImage()))
    }

    // Sample the exported bitmap so tests don't depend on the renderer's internal layout or exact edge pixels.
    private func bounds(in bitmap: NSBitmapImageRep, matching predicate: (NSColor) -> Bool) throws -> CGRect {
        var bounds = CGRect.null
        for y in stride(from: 0, to: bitmap.pixelsHigh, by: 6) {
            for x in stride(from: 0, to: bitmap.pixelsWide, by: 6) {
                if let color = bitmap.colorAt(x: x, y: y), predicate(color) {
                    bounds = bounds.union(CGRect(x: x, y: y, width: 6, height: 6))
                }
            }
        }
        try #require(!bounds.isNull)
        return bounds
    }

    @Test func centersAShortNoteAndAdaptsItsInkToTheBackground() async throws {
        let items: [ClipboardShareItem] = [.text("下午三点见")]
        let light = try await ClipboardShareImage.render(items, background: .sunset)
        let dark = try await ClipboardShareImage.render(items, background: .graphite)
        let lightBitmap = try #require(NSBitmapImageRep(data: light.png))
        let darkBitmap = try #require(NSBitmapImageRep(data: dark.png))
        #expect(lightBitmap.colorAt(x: 0, y: 0) != darkBitmap.colorAt(x: 0, y: 0))
        let darkInk = try bounds(in: lightBitmap) { max($0.redComponent, $0.greenComponent, $0.blueComponent) < 0.25 }
        let lightInk = try bounds(in: darkBitmap) { min($0.redComponent, $0.greenComponent, $0.blueComponent) > 0.9 }
        for ink in [darkInk, lightInk] {
            #expect(abs(ink.midX / CGFloat(light.image.width) - 0.5) < 0.05)
            #expect(abs(ink.midY / CGFloat(light.image.height) - 0.5) < 0.05)
        }
    }

    @Test func exportsOnePNGWithWrappedTextAndTheFinalCardVisible() async throws {
        let line = "窗外的风景 🌿 Morning light "
        let note = String(repeating: line, count: 30)
        let wrapped = try await ClipboardShareImage.render([.text(note)], background: .aurora)
        let result = try await ClipboardShareImage.render([.text(note), .text("最后一行")], background: .aurora)
        let source = try #require(CGImageSourceCreateWithData(result.png as CFData, nil))
        #expect(CGImageSourceGetType(source) as String? == UTType.png.identifier)
        #expect(CGImageSourceGetCount(source) == 1)
        let bitmap = try #require(NSBitmapImageRep(data: result.png))
        #expect(bitmap.pixelsWide == result.image.width && bitmap.pixelsHigh == result.image.height)
        #expect(result.image.height > wrapped.image.height)
        let ink = try bounds(in: bitmap) { max($0.redComponent, $0.greenComponent, $0.blueComponent) < 0.25 }
        #expect(ink.height > CGFloat(bitmap.pixelsHigh) * 0.6)
        #expect(ink.maxY > CGFloat(wrapped.image.height))
    }

    @Test func transfersAndSavesOnlyTheRenderedPNG() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let result = try await ClipboardShareImage.render([.text("A short note")], background: .aurora)
        #expect(result.exportedContentTypes() == [.png])
        #expect(try await result.exported(as: .png) == result.png)
        let url = try await result.export(to: directory, contentType: .png)
        #expect(url.pathExtension == "png")
        #expect(try Data(contentsOf: url) == result.png)
    }

    @Test func keepsPairedImageOrderAndAspectRatiosAroundText() async throws {
        let landscape = try solid(.red, width: 32, height: 16)
        let portrait = try solid(.green, width: 16, height: 32)
        let banner = try solid(.blue, width: 48, height: 16)
        let result = try await ClipboardShareImage.render([landscape, portrait, .text("Caption"), banner],
                                                          background: .mint)
        let bitmap = try #require(NSBitmapImageRep(data: result.png))
        let red = try bounds(in: bitmap) { $0.redComponent > 0.9 && max($0.greenComponent, $0.blueComponent) < 0.15 }
        let green = try bounds(in: bitmap) { $0.greenComponent > 0.9 && max($0.redComponent, $0.blueComponent) < 0.15 }
        let blue = try bounds(in: bitmap) { $0.blueComponent > 0.9 && max($0.redComponent, $0.greenComponent) < 0.15 }
        let ink = try bounds(in: bitmap) { max($0.redComponent, $0.greenComponent, $0.blueComponent) < 0.25 }
        #expect(red.maxX < green.minX)
        #expect((red.minY...red.maxY).contains(green.midY))
        #expect(max(red.maxY, green.maxY) < ink.minY && ink.maxY < blue.minY)
        #expect(abs(red.width / red.height - 2) < 0.1)
        #expect(abs(green.width / green.height - 0.5) < 0.05)
        #expect(abs(blue.width / blue.height - 3) < 0.1)
    }

    @Test func rejectsOversizedTextInsteadOfTruncatingTheSelection() async throws {
        let lines = String(repeating: "A line\n", count: 3_000)
        await #expect(throws: ClipboardStorageError.largeImage) {
            try await ClipboardShareImage.render([.text(lines)], background: .graphite)
        }
    }
}
