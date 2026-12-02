import Foundation
import Observation

@MainActor @Observable
final class ClipboardImageSavePreferences {
    @ObservationIgnored private let defaults: UserDefaults
    private var directoryBookmark: Data?

    private static let storageKey = "clipboardImageSaveFolder"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        directoryBookmark = defaults.data(forKey: Self.storageKey)
    }

    var hasSavedDirectory: Bool { directoryBookmark != nil }

    var directoryURL: URL? {
        guard let directoryBookmark else { return nil }
        var isStale = false
        return try? URL(resolvingBookmarkData: directoryBookmark, options: [.withoutUI, .withoutMounting],
                        relativeTo: nil, bookmarkDataIsStale: &isStale)
    }

    func setDirectory(_ url: URL) throws {
        // The bookmark supplies a starting location for the save panel.
        let bookmark = try url.bookmarkData(options: [.minimalBookmark, .withoutImplicitSecurityScope],
                                            includingResourceValuesForKeys: nil, relativeTo: nil)
        defaults.set(bookmark, forKey: Self.storageKey)
        directoryBookmark = bookmark
    }

    func clearDirectory() {
        defaults.removeObject(forKey: Self.storageKey)
        directoryBookmark = nil
    }
}
