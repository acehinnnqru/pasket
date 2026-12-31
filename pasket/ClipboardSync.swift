import Foundation
import Observation
import SystemConfiguration

// The queue ID stays local. An unavailable account must never send pending
// clipboard data to a different Apple Account that uses the same container URL.
nonisolated struct ClipboardSyncAccount: Codable, Sendable {
    typealias Token = any NSCoding & NSCopying & NSObjectProtocol

    let id: UUID
    private let identity: Data

    init?(_ token: Token) {
        guard let data = try? NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: false) else {
            return nil
        }
        id = UUID()
        identity = data
    }

    func matches(_ token: Token) -> Bool {
        // FileManager promises NSCoding, but not every token supports secure decoding.
        if token is NSSecureCoding,
           let previous = try? NSKeyedUnarchiver.unarchivedObject(ofClasses: [type(of: token as AnyObject)], from: identity) {
            return token.isEqual(previous)
        }
        return identity == (try? NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: false))
    }
}

nonisolated enum ClipboardSyncError: LocalizedError {
    case noAccount, containerUnavailable, invalidRecord

    var errorDescription: String? {
        switch self {
        case .noAccount: "Sign in to your Apple Account and turn on iCloud Drive for Pasket in System Settings."
        case .containerUnavailable: "Pasket can’t access iCloud Drive. Check your iCloud settings and try again."
        case .invalidRecord: "Pasket couldn’t read a synced copy. Other copies can still sync."
        }
    }
}

@MainActor @Observable
final class ClipboardSyncPreferences {
    @ObservationIgnored private let defaults: UserDefaults
    private let computerName: () -> String?
    @ObservationIgnored var onChange: (() -> Void)?
    private static let accountsKey = "clipboardSyncAccounts"
    private static let enabledKey = "clipboardICloudSyncEnabled"
    private static let idKey = "clipboardSyncDeviceID"
    private static let nameKey = "clipboardSyncDeviceName"
    private static let namesKey = "clipboardSyncKnownDevices"
    private static let deviceOrderKey = "clipboardSyncDeviceOrder"

    @ObservationIgnored private var accounts: [ClipboardSyncAccount]
    @ObservationIgnored private var currentAccount: (token: ClipboardSyncAccount.Token, account: ClipboardSyncAccount)?
    private(set) var isEnabled: Bool
    let deviceID: UUID
    private(set) var customDeviceName: String
    private(set) var systemDeviceName = "Mac"
    private var knownDevices: [String: String]
    private var deviceOrder: [String]

    init(defaults: UserDefaults = .standard,
         computerName: @escaping () -> String? = { SCDynamicStoreCopyComputerName(nil, nil) as String? }) {
        self.defaults = defaults
        self.computerName = computerName
        accounts = defaults.data(forKey: Self.accountsKey).flatMap {
            try? PropertyListDecoder().decode([ClipboardSyncAccount].self, from: $0)
        } ?? []
        isEnabled = defaults.bool(forKey: Self.enabledKey)
        if let saved = defaults.string(forKey: Self.idKey), let id = UUID(uuidString: saved) {
            deviceID = id
        } else {
            deviceID = UUID()
            defaults.set(deviceID.uuidString, forKey: Self.idKey)
        }
        customDeviceName = defaults.string(forKey: Self.nameKey) ?? ""
        let names = defaults.dictionary(forKey: Self.namesKey) as? [String: String] ?? [:]
        knownDevices = names
        deviceOrder = defaults.stringArray(forKey: Self.deviceOrderKey) ?? names.keys.sorted()
        if isEnabled { refreshSystemName() }
    }

    private func refreshSystemName() {
        guard let value = computerName(), value != systemDeviceName else { return }
        let name = ClipboardSyncDevice.normalizedName(value)
        guard !name.isEmpty, name != systemDeviceName else { return }
        systemDeviceName = name
    }

    var displayName: String { customDeviceName.isEmpty ? systemDeviceName : customDeviceName }

    func currentDevice() -> ClipboardSyncDevice {
        refreshSystemName()
        return ClipboardSyncDevice(id: deviceID, name: displayName)
    }

    func setCustomDeviceName(_ value: String) {
        let name = ClipboardSyncDevice.normalizedName(value)
        guard name != customDeviceName else { return }
        customDeviceName = name
        defaults.set(name, forKey: Self.nameKey)
        onChange?()
    }

    // Keep the last known names available while offline. SwiftUI observes this
    // lookup even for rows and inspectors that already have their history item.
    func updateDevices(_ names: [String: String]) {
        let changes = names.filter { knownDevices[$0.key] != $0.value }
        guard !changes.isEmpty else { return }
        // Assign colors in discovery order. Sort only simultaneous arrivals so
        // renames and later devices never change an existing Mac's color.
        let newIDs = changes.keys.filter { knownDevices[$0] == nil }.sorted()
        if !newIDs.isEmpty {
            deviceOrder += newIDs
            defaults.set(deviceOrder, forKey: Self.deviceOrderKey)
        }
        knownDevices.merge(changes) { _, new in new }
        defaults.set(knownDevices, forKey: Self.namesKey)
    }

    func sourceLabel(for item: ClipboardItem) -> HistorySourceLabel {
        guard let id = item.deviceID, let name = deviceName(for: item) else {
            return HistorySourceLabel(app: item.source)
        }
        let index = deviceOrder.firstIndex(of: id.uuidString) ?? 0
        return HistorySourceLabel(app: item.source, device: .init(name: name, colorIndex: index))
    }

    func deviceName(for item: ClipboardItem) -> String? {
        guard let id = item.deviceID, id != deviceID else { return nil }
        return knownDevices[id.uuidString]
    }

    func sourceDescription(for item: ClipboardItem) -> String {
        sourceLabel(for: item).fullName
    }

    func account(for token: ClipboardSyncAccount.Token?) -> ClipboardSyncAccount? {
        guard isEnabled, let token else { return nil }
        if let currentAccount, currentAccount.token.isEqual(token) { return currentAccount.account }
        let account: ClipboardSyncAccount
        if let saved = accounts.first(where: { $0.matches(token) }) {
            account = saved
        } else {
            guard let new = ClipboardSyncAccount(token),
                  let data = try? PropertyListEncoder().encode(accounts + [new]) else { return nil }
            accounts.append(new)
            defaults.set(data, forKey: Self.accountsKey)
            account = new
        }
        currentAccount = (token, account)
        return account
    }

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        if isEnabled { refreshSystemName() }
        defaults.set(isEnabled, forKey: Self.enabledKey)
        onChange?()
    }
}

nonisolated struct ClipboardSyncDevice: Sendable {
    let id: UUID
    let name: String

    static let maximumNameBytes = 1_024

    // Names are single-line labels. Keep whole characters at the file size limit.
    static func normalizedName(_ value: String) -> String {
        var result = ""
        for character in value {
            let part = character.isNewline ? " " : String(character)
            guard result.utf8.count + part.utf8.count <= maximumNameBytes else { break }
            result += part
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// The transfer format deliberately cannot carry local paths, bookmarks, database
// IDs, thumbnails, recognized text, or any settings.
nonisolated struct ClipboardSyncRecord: Codable, Sendable {
    let copiedAt: Date
    let source: ClipboardSource
    let deviceID: UUID
    let text: String?
    let image: Data?
    // A short code may only be identifiable by its original pasteboard marker.
    var isConcealed: Bool?

    static let maximumBytes = ClipboardLimits.imageBytes + 64 * 1_024

    static func canSend(_ item: ClipboardItem, skipPasswords: Bool) -> Bool {
        guard item.kind != .file, item.files.isEmpty else { return false }
        if item.kind == .image { return item.isConcealed != true }
        return item.textByteCount <= ClipboardLimits.imageBytes && (!skipPasswords || item.passwordMask == nil)
    }
}

nonisolated struct ClipboardSyncTarget: Sendable {
    let accountID: UUID
    let skipPasswords: Bool
}

// Keep file coordination (including iCloud download waits) off the UI and database
// actors. Each event has its own immutable file so devices never edit a shared index.
actor ClipboardSyncDrive {
    nonisolated let identityToken: @Sendable () -> ClipboardSyncAccount.Token?
    private let containerURL: @Sendable () -> URL?

    init(identityToken: @escaping @Sendable () -> ClipboardSyncAccount.Token? = {
        FileManager.default.ubiquityIdentityToken
    }, containerURL: @escaping @Sendable () -> URL? = {
        // Both distribution channels declare a single iCloud Documents container.
        FileManager.default.url(forUbiquityContainerIdentifier: nil)
    }) {
        self.identityToken = identityToken
        self.containerURL = containerURL
    }

    struct Result: Sendable {
        var changed = false
        var receivedPassword = false
        var deviceNames = [String: String]()
        var error: String?
    }

    func exchange(in account: ClipboardSyncAccount, persistence: ClipboardPersistence,
                  device: ClipboardSyncDevice, skipPasswords: Bool, excludedApps: Set<String>) async -> Result {
        var result = Result()
        do {
            try Task.checkCancellation()
            let directory = try ClipboardSyncDirectory(account: account, identityToken: identityToken,
                                                       containerURL: containerURL)
            var candidates = [UUID: URL]()
            var localProfile: URL?
            for url in try directory.files() {
                guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) else { continue }
                if url.pathExtension == "pasketclip" { candidates[id] = url }
                guard url.pathExtension == "pasketdevice" else { continue }
                try Task.checkCancellation()
                if id == device.id { localProfile = url; continue }
                do {
                    if let data = try directory.readData(url, maximumBytes: ClipboardSyncDevice.maximumNameBytes),
                       let name = String(data: data, encoding: .utf8), !name.isEmpty,
                       name == ClipboardSyncDevice.normalizedName(name) {
                        result.deviceNames[id.uuidString] = name
                    }
                } catch { result.error = error.localizedDescription }
            }
            do {
                try directory.publish(device, existing: localProfile)
            } catch { result.error = error.localizedDescription }
            try directory.checkAccess()
            let plan = try await persistence.syncPlan(in: account.id, candidates: Array(candidates.keys))
            for id in plan.removals {
                try directory.checkAccess()
                do {
                    try directory.remove(id)
                    try await persistence.didRemoveUpload(id)
                } catch { result.error = error.localizedDescription }
            }
            for id in plan.uploads {
                try directory.checkAccess()
                do {
                    guard let record = try await persistence.outgoingRecord(id, deviceID: device.id,
                                                                            skipPasswords: skipPasswords),
                          !excludedApps.contains(record.source.bundleIdentifier?.lowercased() ?? "") else { continue }
                    try directory.write(record, id: id)
                    try await persistence.didUpload(id)
                } catch { result.error = error.localizedDescription }
            }

            for id in plan.downloads {
                try directory.checkAccess()
                do {
                    guard let url = candidates[id], let record = try directory.read(url) else { continue }
                    try directory.checkAccess()
                    if let item = try await persistence.receive(record, id: id, skipPasswords: skipPasswords,
                                                                excludedApps: excludedApps) {
                        result.changed = true
                        if item.passwordMask != nil { result.receivedPassword = true }
                    }
                } catch { result.error = error.localizedDescription }
            }
        } catch { result.error = error.localizedDescription }
        return result
    }
}

// A path alone can refer to another account after sign-out. Recheck the
// identity after container lookup and after waiting for file coordination.
private nonisolated struct ClipboardSyncDirectory {
    private let url: URL
    private let token: ClipboardSyncAccount.Token
    private let identityToken: @Sendable () -> ClipboardSyncAccount.Token?

    init(account: ClipboardSyncAccount, identityToken: @escaping @Sendable () -> ClipboardSyncAccount.Token?,
         containerURL: () -> URL?) throws {
        guard let token = identityToken(), account.matches(token) else { throw ClipboardSyncError.noAccount }
        guard let root = containerURL() else { throw ClipboardSyncError.containerUnavailable }
        self.token = token
        self.identityToken = identityToken
        // Keep records outside Documents, away from user-facing iCloud Drive files.
        url = root.appending(path: "Clipboard", directoryHint: .isDirectory)
        try checkAccess()
        let manager = FileManager.default
        if !manager.fileExists(atPath: url.path) {
            try coordinate(url, writing: []) { destination in
                if !manager.fileExists(atPath: destination.path) {
                    try manager.createDirectory(at: destination, withIntermediateDirectories: false)
                }
            }
        }
    }

    func files() throws -> [URL] {
        try coordinate(url) { directory in
            let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .ubiquitousItemIsSharedKey]
            let values = try directory.resourceValues(forKeys: keys)
            guard values.isDirectory == true, values.isSymbolicLink != true, values.ubiquitousItemIsShared != true else {
                throw ClipboardSyncError.containerUnavailable
            }
            return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [])
        }
    }

    func checkAccess() throws {
        try Task.checkCancellation()
        guard token.isEqual(identityToken()) else { throw ClipboardSyncError.noAccount }
    }

    private func file(_ id: UUID) -> URL {
        url.appending(path: id.uuidString + ".pasketclip")
    }

    // Each installation owns one small UTF-8 file. Renaming never rewrites
    // immutable clips or triggers a new copy event.
    func publish(_ device: ClipboardSyncDevice, existing: URL?) throws {
        let data = Data(device.name.utf8)
        guard !data.isEmpty, data.count <= ClipboardSyncDevice.maximumNameBytes else { throw ClipboardSyncError.invalidRecord }
        if let existing {
            guard let previous = try readData(existing, maximumBytes: ClipboardSyncDevice.maximumNameBytes),
                  previous != data else { return }
        }
        let profile = existing ?? url.appending(path: device.id.uuidString + ".pasketdevice")
        try coordinate(profile, writing: .forReplacing) { destination in
            try data.write(to: destination, options: .atomic)
        }
    }

    func write(_ record: ClipboardSyncRecord, id: UUID) throws {
        let data = try PropertyListEncoder().encode(record)
        guard data.count <= ClipboardSyncRecord.maximumBytes else { throw ClipboardSyncError.invalidRecord }
        try coordinate(file(id), writing: .forReplacing) { destination in
            try data.write(to: destination, options: .atomic)
        }
    }

    func remove(_ id: UUID) throws {
        let url = file(id)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try coordinate(url, writing: .forDeleting) { destination in
            guard try destination.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                throw ClipboardSyncError.invalidRecord
            }
            try FileManager.default.removeItem(at: destination)
        }
    }

    func read(_ url: URL) throws -> ClipboardSyncRecord? {
        guard let data = try readData(url, maximumBytes: ClipboardSyncRecord.maximumBytes) else { return nil }
        guard let record = try? PropertyListDecoder().decode(ClipboardSyncRecord.self, from: data) else {
            throw ClipboardSyncError.invalidRecord
        }
        return record
    }

    func readData(_ url: URL, maximumBytes: Int) throws -> Data? {
        let values = try url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey, .isSymbolicLinkKey])
        guard values.isSymbolicLink != true else { throw ClipboardSyncError.invalidRecord }
        if values.ubiquitousItemDownloadingStatus == .notDownloaded {
            try FileManager.default.startDownloadingUbiquitousItem(at: url)
            return nil
        }
        // Avoid reverting a cached name while iCloud fetches a newer version.
        if values.ubiquitousItemDownloadingStatus == .downloaded { return nil }
        return try coordinate(url) { source in
            let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey]
            let values = try source.resourceValues(forKeys: keys)
            guard values.isRegularFile == true, values.isSymbolicLink != true,
                  let size = values.fileSize, size <= maximumBytes else {
                throw ClipboardSyncError.invalidRecord
            }
            return try Data(contentsOf: source)
        }
    }

    private func coordinate<T>(_ url: URL, writing: NSFileCoordinator.WritingOptions? = nil,
                               _ body: (URL) throws -> T) throws -> T {
        try Task.checkCancellation()
        var result: Swift.Result<T, Error>?
        var error: NSError?
        let coordinator = NSFileCoordinator()
        func access(_ location: URL) {
            result = Swift.Result {
                try checkAccess()
                return try body(location)
            }
        }
        if let writing {
            coordinator.coordinate(writingItemAt: url, options: writing, error: &error, byAccessor: access)
        } else {
            coordinator.coordinate(readingItemAt: url, error: &error, byAccessor: access)
        }
        if let error { throw error }
        guard let result else { throw ClipboardSyncError.containerUnavailable }
        return try result.get()
    }
}
