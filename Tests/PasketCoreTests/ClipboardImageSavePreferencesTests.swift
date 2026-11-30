import Foundation
import Testing
@testable import PasketCore

@Suite @MainActor
struct ClipboardImageSavePreferencesTests {
    @Test func defaultFolderAndClearingPersistAcrossLaunches() throws {
        let suite = "PasketImageSaveTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: directory) }

        let preferences = ClipboardImageSavePreferences(defaults: defaults)
        #expect(preferences.directoryURL == nil)
        try preferences.setDirectory(directory)

        let reopened = ClipboardImageSavePreferences(defaults: defaults)
        #expect(reopened.directoryURL?.resolvingSymlinksInPath() == directory.resolvingSymlinksInPath())
        reopened.clearDirectory()
        #expect(reopened.directoryURL == nil)
        #expect(ClipboardImageSavePreferences(defaults: defaults).directoryURL == nil)
    }
}
