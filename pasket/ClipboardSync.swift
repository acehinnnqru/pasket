import Foundation
import Observation
import SystemConfiguration

// A folder choice is local to this installation. Pending copies must never follow
// a user from one folder to another.
nonisolated struct ClipboardSyncFolder: Codable, Sendable {
    // A renewed security-scoped bookmark can have different bytes. Only
    // reconnect pending transfers when the underlying directory still matches.
    struct Identity: Codable, Sendable, Equatable {
        let volume: String
        let file: UInt64
        let created: Date

        init?(_ url: URL) {
            guard let values = try? url.resourceValues(forKeys: [.volumeUUIDStringKey, .fileIdentifierKey, .creationDateKey]),
                  let volume = values.volumeUUIDString, let file = values.fileIdentifier,
                  let created = values.creationDate else { return nil }
            self.volume = volume
            self.file = file
            self.created = created
        }
    }

    var id: UUID
    let name: String
    let bookmark: Data
    var identity: Identity?

    static func selected(_ url: URL) throws -> Self {
        try validate(url)
        let bookmark = try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil,
                                            relativeTo: nil)
        return Self(id: UUID(), name: url.lastPathComponent, bookmark: bookmark, identity: Identity(url))
    }

    static func validate(_ url: URL) throws {
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isUbiquitousItemKey,
                                                     .ubiquitousItemIsSharedKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true,
              values.isUbiquitousItem == true, values.ubiquitousItemIsShared != true else {
            throw ClipboardSyncError.privateFolderRequired
        }
    }

    func open() throws -> URL {
        var stale = false
        let url = try URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutMounting, .withoutUI],
                          relativeTo: nil, bookmarkDataIsStale: &stale)
        guard !stale, url.startAccessingSecurityScopedResource() else { throw ClipboardSyncError.folderUnavailable }
        do {
            try Self.validate(url)
            return url
        } catch {
            url.stopAccessingSecurityScopedResource()
            throw error
        }
    }
}

nonisolated enum ClipboardSyncError: LocalizedError {
    case privateFolderRequired, folderUnavailable, invalidRecord

    var errorDescription: String? {
        switch self {
        case .privateFolderRequired: "Choose a private folder in iCloud Drive. Shared folders can expose your history."
        case .folderUnavailable: "Choose the iCloud Drive folder again to restore access."
        case .invalidRecord: "Pasket couldn’t read a synced copy. Other copies can still sync."
        }
    }
}

@MainActor @Observable
final class ClipboardSyncPreferences {
    @ObservationIgnored private let defaults: UserDefaults
    private let computerName: () -> String?
    @ObservationIgnored var onChange: (() -> Void)?
    private static let folderKey = "clipboardSyncFolder"
    private static let enabledKey = "clipboardSyncEnabled"
    private static let idKey = "clipboardSyncDeviceID"
    private static let nameKey = "clipboardSyncDeviceName"
    private static let namesKey = "clipboardSyncKnownDevices"

    private(set) var folder: ClipboardSyncFolder?
    private(set) var isEnabled: Bool
    let deviceID: UUID
    private(set) var customDeviceName: String
    private(set) var systemDeviceName = "Mac"
    private var knownDevices: [String: String]

    init(defaults: UserDefaults = .standard,
         computerName: @escaping () -> String? = { SCDynamicStoreCopyComputerName(nil, nil) as String? }) {
        self.defaults = defaults
        self.computerName = computerName
        let folder = defaults.data(forKey: Self.folderKey).flatMap {
            try? PropertyListDecoder().decode(ClipboardSyncFolder.self, from: $0)
        }
        self.folder = folder
        isEnabled = folder != nil && defaults.bool(forKey: Self.enabledKey)
        if let saved = defaults.string(forKey: Self.idKey), let id = UUID(uuidString: saved) {
            deviceID = id
        } else {
            deviceID = UUID()
            defaults.set(deviceID.uuidString, forKey: Self.idKey)
        }
        customDeviceName = defaults.string(forKey: Self.nameKey) ?? ""
        knownDevices = defaults.dictionary(forKey: Self.namesKey) as? [String: String] ?? [:]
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
        knownDevices.merge(changes) { _, new in new }
        defaults.set(knownDevices, forKey: Self.namesKey)
    }

    func deviceName(for item: ClipboardItem) -> String? {
        guard let id = item.deviceID, id != deviceID else { return nil }
        return knownDevices[id.uuidString]
    }

    func sourceDescription(for item: ClipboardItem) -> String {
        guard let name = deviceName(for: item) else { return item.source.name }
        return "\(item.source.name) · \(name)"
    }

    func enable(in selection: ClipboardSyncFolder) throws {
        var folder = selection
        if let previous = self.folder, let identity = previous.identity, selection.identity == identity {
            folder.id = previous.id
        }
        defaults.set(try PropertyListEncoder().encode(folder), forKey: Self.folderKey)
        self.folder = folder
        setEnabled(true)
    }

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled && folder != nil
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
    // Older records don't contain this field.
    var isConcealed: Bool?

    static let maximumBytes = ClipboardLimits.imageBytes + 64 * 1_024

    static func canSend(_ item: ClipboardItem, skipPasswords: Bool) -> Bool {
        guard item.kind != .file, item.files.isEmpty else { return false }
        if item.kind == .image { return item.isConcealed != true }
        return item.textByteCount <= ClipboardLimits.imageBytes && (!skipPasswords || item.passwordMask == nil)
    }
}

nonisolated struct ClipboardSyncTarget: Sendable {
    let folderID: UUID
    let skipPasswords: Bool
}

// Keep file coordination (including iCloud download waits) off the UI and database
// actors. Each event has its own immutable file so devices never edit a shared index.
actor ClipboardSyncDrive {
    private let openFolder: @Sendable (ClipboardSyncFolder) throws -> URL

    init(openFolder: @escaping @Sendable (ClipboardSyncFolder) throws -> URL = { try $0.open() }) {
        self.openFolder = openFolder
    }

    struct Result: Sendable {
        var changed = false
        var receivedPassword = false
        var deviceNames = [String: String]()
        var error: String?
    }

    func exchange(in folder: ClipboardSyncFolder, persistence: ClipboardPersistence,
                  device: ClipboardSyncDevice, skipPasswords: Bool, excludedApps: Set<String>) async -> Result {
        var result = Result()
        do {
            try Task.checkCancellation()
            let directory = try openFolder(folder)
            defer { directory.stopAccessingSecurityScopedResource() }
            let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [])
            var candidates = [UUID: URL]()
            var localProfile: URL?
            for url in files {
                guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) else { continue }
                if url.pathExtension == "pasketclip" { candidates[id] = url }
                guard url.pathExtension == "pasketdevice" else { continue }
                try Task.checkCancellation()
                if id == device.id { localProfile = url; continue }
                do {
                    if let data = try readData(url, maximumBytes: ClipboardSyncDevice.maximumNameBytes),
                       let name = String(data: data, encoding: .utf8), !name.isEmpty,
                       name == ClipboardSyncDevice.normalizedName(name) {
                        result.deviceNames[id.uuidString] = name
                    }
                } catch { result.error = error.localizedDescription }
            }
            do {
                try publish(device, existing: localProfile, in: directory)
            } catch { result.error = error.localizedDescription }
            let plan = try await persistence.syncPlan(in: folder.id, candidates: Array(candidates.keys))
            for id in plan.removals {
                try Task.checkCancellation()
                do {
                    try remove(file(id, in: directory))
                    try await persistence.didRemoveUpload(id)
                } catch { result.error = error.localizedDescription }
            }
            for id in plan.uploads {
                try Task.checkCancellation()
                do {
                    guard let record = try await persistence.outgoingRecord(id, deviceID: device.id,
                                                                            skipPasswords: skipPasswords),
                          !excludedApps.contains(record.source.bundleIdentifier?.lowercased() ?? "") else { continue }
                    try write(record, to: file(id, in: directory))
                    try await persistence.didUpload(id)
                } catch { result.error = error.localizedDescription }
            }

            for id in plan.downloads {
                try Task.checkCancellation()
                do {
                    guard let url = candidates[id], let record = try read(url) else { continue }
                    try Task.checkCancellation()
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

    private func file(_ id: UUID, in directory: URL) -> URL {
        directory.appending(path: id.uuidString + ".pasketclip")
    }

    // Each installation owns one small UTF-8 file. Renaming never rewrites
    // immutable clips or triggers a new copy event.
    private func publish(_ device: ClipboardSyncDevice, existing: URL?, in directory: URL) throws {
        let data = Data(device.name.utf8)
        guard !data.isEmpty, data.count <= ClipboardSyncDevice.maximumNameBytes else { throw ClipboardSyncError.invalidRecord }
        if let existing {
            guard let previous = try readData(existing, maximumBytes: ClipboardSyncDevice.maximumNameBytes),
                  previous != data else { return }
        }
        let url = existing ?? directory.appending(path: device.id.uuidString + ".pasketdevice")
        try coordinate(url, writing: .forReplacing) { destination in
            try data.write(to: destination, options: .atomic)
        }
    }

    private func write(_ record: ClipboardSyncRecord, to url: URL) throws {
        let data = try PropertyListEncoder().encode(record)
        guard data.count <= ClipboardSyncRecord.maximumBytes else { throw ClipboardSyncError.invalidRecord }
        try coordinate(url, writing: .forReplacing) { destination in
            try data.write(to: destination, options: .atomic)
        }
    }

    private func remove(_ url: URL) throws {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try coordinate(url, writing: .forDeleting) { destination in
            guard try destination.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                throw ClipboardSyncError.invalidRecord
            }
            try FileManager.default.removeItem(at: destination)
        }
    }

    private func read(_ url: URL) throws -> ClipboardSyncRecord? {
        guard let data = try readData(url, maximumBytes: ClipboardSyncRecord.maximumBytes) else { return nil }
        guard let record = try? PropertyListDecoder().decode(ClipboardSyncRecord.self, from: data) else {
            throw ClipboardSyncError.invalidRecord
        }
        return record
    }

    private func readData(_ url: URL, maximumBytes: Int) throws -> Data? {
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
                try Task.checkCancellation()
                return try body(location)
            }
        }
        if let writing {
            coordinator.coordinate(writingItemAt: url, options: writing, error: &error, byAccessor: access)
        } else {
            coordinator.coordinate(readingItemAt: url, error: &error, byAccessor: access)
        }
        if let error { throw error }
        guard let result else { throw ClipboardSyncError.folderUnavailable }
        return try result.get()
    }
}
