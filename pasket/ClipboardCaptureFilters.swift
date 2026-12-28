import Foundation
import Observation

@MainActor @Observable
final class ClipboardCaptureFilters {
    struct Application: Identifiable, Equatable {
        let name: String
        let bundleIdentifier: String
        var id: String { bundleIdentifier.lowercased() }

        init(name: String, bundleIdentifier: String) {
            self.name = name
            self.bundleIdentifier = bundleIdentifier
        }

        init?(url: URL) {
            guard let identifier = Bundle(url: url)?.bundleIdentifier, !identifier.isEmpty else { return nil }
            let displayName = FileManager.default.displayName(atPath: url.path)
            let name = displayName.hasSuffix(".app") ? String(displayName.dropLast(4)) : displayName
            self.init(name: name, bundleIdentifier: identifier)
        }
    }

    private static let appsKey = "clipboardExcludedApplications"
    private static let passwordsKey = "clipboardSkipLikelyPasswords"
    private static let maskKey = "clipboardMaskPasswords"
    private static let hintKey = "clipboardPasswordHintPending"
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored var onChange: (() -> Void)?
    private(set) var excludedApps: [Application]
    // A display change must never checkpoint the pasteboard or cancel a queued copy.
    var maskPasswords: Bool {
        didSet { defaults.set(maskPasswords, forKey: Self.maskKey) }
    }
    var skipPasswords: Bool {
        didSet {
            guard skipPasswords != oldValue else { return }
            defaults.set(skipPasswords, forKey: Self.passwordsKey)
            onChange?()
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        maskPasswords = defaults.object(forKey: Self.maskKey) as? Bool ?? true
        skipPasswords = defaults.bool(forKey: Self.passwordsKey)
        let names = defaults.dictionary(forKey: Self.appsKey) as? [String: String] ?? [:]
        excludedApps = names.map { Application(name: $0.value, bundleIdentifier: $0.key) }
            .sorted(by: Self.byName)
    }

    func excludesApp(_ bundleIdentifier: String?) -> Bool {
        guard let id = bundleIdentifier?.lowercased() else { return false }
        return excludedApps.contains { $0.id == id }
    }

    func excludesText(_ text: String) -> Bool {
        skipPasswords && ClipboardPassword.matches(text)
    }

    func displayTitle(for item: ClipboardItem) -> String {
        maskPasswords ? item.passwordMask ?? item.title : item.title
    }

    // No preference until the first match, true until history is visible, then false.
    // Only the pending flag survives a relaunch, never a copy of the password.
    func recordPasswordDetection() {
        if defaults.object(forKey: Self.hintKey) == nil {
            defaults.set(true, forKey: Self.hintKey)
        }
    }

    func takePasswordHint() -> Bool {
        guard defaults.bool(forKey: Self.hintKey) else { return false }
        defaults.set(false, forKey: Self.hintKey)
        return true
    }

    func add(_ apps: [Application]) {
        var updated = excludedApps
        for app in apps where !app.id.isEmpty && !updated.contains(where: { $0.id == app.id }) {
            updated.append(app)
        }
        guard updated.count != excludedApps.count else { return }
        excludedApps = updated.sorted(by: Self.byName)
        saveApps()
    }

    func remove(_ app: Application) {
        excludedApps.removeAll { $0.id == app.id }
        saveApps()
    }

    private static func byName(_ lhs: Application, _ rhs: Application) -> Bool {
        let order = lhs.name.localizedStandardCompare(rhs.name)
        return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
    }

    private func saveApps() {
        defaults.set(Dictionary(uniqueKeysWithValues: excludedApps.map { ($0.bundleIdentifier, $0.name) }),
                     forKey: Self.appsKey)
        onChange?()
    }
}

nonisolated enum ClipboardPassword {
    static func matches(_ text: String) -> Bool {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (8...128).contains(value.count), !value.contains(where: \.isWhitespace),
              value.contains(where: \.isUppercase), value.contains(where: \.isLowercase),
              value.contains(where: \.isNumber), value.contains(where: { $0.isPunctuation || $0.isSymbol })
        else { return false }
        return ClipboardItem.classify(value) == .text
    }

    static func mask(_ text: String) -> String {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.count > 6, !value.contains(where: \.isNewline) else { return "***" }
        let visible = value.count >= 9 ? 3 : 2
        return "\(value.prefix(visible))***\(value.suffix(visible))"
    }
}
