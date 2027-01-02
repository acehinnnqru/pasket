import Foundation
import Observation

@MainActor @Observable
final class ClipboardPastePreferences {
    var separator: ClipboardTextSeparator {
        didSet { defaults.set(separator.rawValue, forKey: Self.separatorKey) }
    }

    @ObservationIgnored private let defaults: UserDefaults
    private static let separatorKey = "clipboardTextSeparator"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        separator = defaults.string(forKey: Self.separatorKey).flatMap(ClipboardTextSeparator.init(rawValue:)) ?? .newline
    }
}
