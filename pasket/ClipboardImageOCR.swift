import Foundation
import ImageIO
import Vision

nonisolated enum ClipboardImageOCR {
    private static let maximumDimension = 3_200
    private static let maximumTranscriptBytes = 16 * 1_024

    static func recognize(_ url: URL) async -> ClipboardOCRResult {
        guard !Task.isCancelled else { return .failed }
        guard FileManager.default.isReadableFile(atPath: url.path) else { return .unavailable }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: maximumDimension,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else {
            return FileManager.default.isReadableFile(atPath: url.path) ? .failed : .unavailable
        }

        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.automaticallyDetectsLanguage = true
        // Terminal output often contains identifiers and flags that language correction can alter.
        request.usesLanguageCorrection = false
        let chinese = Locale.preferredLanguages.first { $0.hasPrefix("zh") }
        let languages = chinese?.contains("Hant") == true ? ["zh-Hant", "zh-Hans", "en-US"] : ["zh-Hans", "zh-Hant", "en-US"]
        let supported = request.supportedRecognitionLanguages
        let preferred = languages.map(Locale.Language.init(identifier:)).filter { supported.contains($0) }
        if !preferred.isEmpty { request.recognitionLanguages = preferred }

        do {
            try Task.checkCancellation()
            let observations = try await request.perform(on: image)
            try Task.checkCancellation()
            var lines: [String] = []
            var remaining = maximumTranscriptBytes
            for observation in observations {
                guard let line = observation.topCandidates(1).first?.string.trimmingCharacters(in: .whitespacesAndNewlines),
                      !line.isEmpty else { continue }
                let bytes = line.utf8.count + (lines.isEmpty ? 0 : 1)
                guard bytes <= remaining else { break }
                lines.append(line)
                remaining -= bytes
            }
            return .text(lines.joined(separator: "\n"))
        } catch {
            return .failed
        }
    }
}
