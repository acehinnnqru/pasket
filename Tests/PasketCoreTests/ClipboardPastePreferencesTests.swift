import Foundation
import Testing
@testable import PasketCore

@MainActor
struct ClipboardPastePreferencesTests {
    @Test func textSeparatorPersistsAndFallsBackToNewLine() throws {
        let suite = "PasketPasteTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let preferences = ClipboardPastePreferences(defaults: defaults)
        #expect(preferences.separator == .newline)
        for separator in ClipboardTextSeparator.allCases.reversed() {
            preferences.separator = separator
            #expect(ClipboardPastePreferences(defaults: defaults).separator == separator)
        }
        defaults.set("removed-option", forKey: "clipboardTextSeparator")
        #expect(ClipboardPastePreferences(defaults: defaults).separator == .newline)
    }
}
