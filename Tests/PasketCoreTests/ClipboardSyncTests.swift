import AppKit
import Testing
import Synchronization
@testable import PasketCore

@Suite @MainActor
struct ClipboardSyncTests {
    @Test func cloudColorsFollowKnownDeviceIDsAcrossRenamesAndRelaunches() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let ids = [UUID(), UUID(), UUID()].sorted { $0.uuidString < $1.uuidString }
        // Upgrade from a cache that only stored names, including two identical names.
        fixture.defaults.set([ids[1].uuidString: "Mac", ids[2].uuidString: "Mac"],
                             forKey: "clipboardSyncKnownDevices")
        let preferences = ClipboardSyncPreferences(defaults: fixture.defaults)
        let copies = ids.map { id in
            var item = ClipboardItem.text("copy", source: .unknown, at: .now)
            item.deviceID = id
            return item
        }
        var local = copies[0]
        local.deviceID = preferences.deviceID
        #expect(preferences.sourceLabel(for: local).device == nil)
        #expect(preferences.sourceLabel(for: copies[0]).device == nil)
        let first = try #require(preferences.sourceLabel(for: copies[1]).device)
        let second = try #require(preferences.sourceLabel(for: copies[2]).device)
        #expect(first.colorIndex != second.colorIndex)

        preferences.updateDevices([ids[0].uuidString: "New", ids[1].uuidString: "Office"])
        let reopened = ClipboardSyncPreferences(defaults: fixture.defaults)
        let devices = copies.compactMap { reopened.sourceLabel(for: $0).device }
        try #require(devices.count == 3)
        #expect(Set(devices.map(\.colorIndex)).count == 3)
        #expect(devices[1].name == "Office")
        #expect(devices[1].colorIndex == first.colorIndex)
        #expect(devices[2].colorIndex == second.colorIndex)
    }

    @Test func syncRequiresOptInAndRemembersTheDeviceAcrossRelaunches() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let preferences = fixture.store.syncPreferences
        #expect(!preferences.isEnabled)
        preferences.setEnabled(true)
        #expect(preferences.isEnabled)
        #expect(preferences.currentDevice().name == "Office Mac")
        preferences.setCustomDeviceName("  Studio  ")
        let reopened = ClipboardSyncPreferences(defaults: fixture.defaults) { "New Mac" }
        #expect(reopened.isEnabled)
        #expect(reopened.deviceID == preferences.deviceID)
        #expect(reopened.deviceID != fixture.otherStore.syncPreferences.deviceID)
        #expect(reopened.currentDevice().name == "Studio")
        reopened.setCustomDeviceName("Home\nMac")
        #expect(reopened.currentDevice().name == "Home Mac")
        reopened.setCustomDeviceName(String(repeating: "家", count: 500))
        #expect(reopened.currentDevice().name == String(repeating: "家", count: ClipboardSyncDevice.maximumNameBytes / 3))
        reopened.setCustomDeviceName("   ")
        #expect(reopened.currentDevice().name == "New Mac")
        reopened.setEnabled(false)
        #expect(!ClipboardSyncPreferences(defaults: fixture.defaults).isEnabled)
    }

    @Test func oneSwitchCreatesPrivateAppDataAndNeverUsesDocuments() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let store = fixture.store
        await store.start()
        let root = fixture.directory.appending(path: "cloud")
        let data = root.appending(path: "Clipboard")
        await fixture.copy("local")
        #expect(!FileManager.default.fileExists(atPath: data.path))
        store.syncPreferences.setEnabled(true)
        await fixture.copy("sync")
        #expect(store.syncError == nil)
        #expect(try fixture.files().count == 1)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["Clipboard"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: data.path).count == 2)
    }

    @Test func signedOutCopiesStayLocalAndSyncRecoversWhenAnAccountAppears() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        fixture.identity.value.withLock { $0 = nil }
        let store = fixture.store
        store.syncPreferences.setEnabled(true)
        await store.start()
        await fixture.copy("signed out")
        #expect(store.syncError == ClipboardSyncError.noAccount.localizedDescription)
        #expect(store.storageError == nil)
        #expect(store.items.map(\.content) == ["signed out"])
        fixture.identity.value.withLock { $0 = "account" }
        NotificationCenter.default.post(name: .NSUbiquityIdentityDidChange, object: nil)
        await store.syncNow()
        #expect(store.syncError == nil)
        #expect(try fixture.files().isEmpty)
        await fixture.copy("signed in")
        #expect(try fixture.files().count == 1)
    }

    @Test func switchingAccountsNeverRedirectsQueuedCopiesOrRemovals() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let preferences = fixture.store.syncPreferences
        preferences.setEnabled(true)
        let first = try #require(preferences.account(for: fixture.drive.identityToken()))
        let target = ClipboardSyncTarget(accountID: first.id, skipPasswords: false)
        let database = ClipboardPersistence(directory: fixture.directory.appending(path: "queue"))
        let uploaded = ClipboardItem.text("delete me", source: .unknown, at: .now)
        try await database.apply([.upsert(uploaded, sync: target)])
        let result = await fixture.drive.exchange(in: first, persistence: database, device: fixture.device,
                                                  skipPasswords: false, excludedApps: [])
        #expect(result.error == nil)
        let original = try #require(try fixture.files().first)
        let queued = ClipboardItem.text("send me", source: .unknown, at: .now)
        try await database.apply([.delete(uploaded.id), .upsert(queued, sync: target)])

        fixture.identity.value.withLock { $0 = "different" }
        let other = try #require(preferences.account(for: fixture.drive.identityToken()))
        #expect(first.id != other.id)
        let plan = try await database.syncPlan(in: other.id)
        #expect(plan.uploads.isEmpty && plan.removals.isEmpty)
        let stale = await fixture.drive.exchange(in: first, persistence: database, device: fixture.device,
                                                 skipPasswords: false, excludedApps: [])
        #expect(stale.error != nil)
        #expect(try fixture.files() == [original])

        fixture.identity.value.withLock { $0 = "account" }
        let restored = ClipboardSyncPreferences(defaults: fixture.defaults) { "Office Mac" }
        let same = try #require(restored.account(for: fixture.drive.identityToken()))
        #expect(same.id == first.id)
        let resumed = await fixture.drive.exchange(in: same, persistence: database, device: fixture.device,
                                                   skipPasswords: false, excludedApps: [])
        #expect(resumed.error == nil)
        #expect(!FileManager.default.fileExists(atPath: original.path))
        let newFile = try #require(try fixture.files().first)
        let record = try PropertyListDecoder().decode(ClipboardSyncRecord.self, from: Data(contentsOf: newFile))
        #expect(record.text == "send me")
    }

    @Test func changingAccountsDuringSyncLeavesTheUploadPending() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let root = fixture.directory.appending(path: "cloud")
        let data = root.appending(path: "Clipboard")
        let database = ClipboardPersistence(directory: fixture.directory.appending(path: "queue"))
        let target = ClipboardSyncTarget(accountID: fixture.account.id, skipPasswords: false)
        try await database.apply([.upsert(.text("pending", source: .unknown, at: .now), sync: target)])
        // The account changes after creating the directory, before publishing any data.
        let drive = ClipboardSyncDrive(identityToken: {
            (FileManager.default.fileExists(atPath: data.path) ? "different" : "account") as NSString
        }, containerURL: { root })
        let result = await drive.exchange(in: fixture.account, persistence: database, device: fixture.device,
                                          skipPasswords: false, excludedApps: [])
        #expect(result.error == ClipboardSyncError.noAccount.localizedDescription)
        #expect(try FileManager.default.contentsOfDirectory(atPath: data.path).isEmpty)
        #expect(try await database.syncPlan(in: fixture.account.id).uploads.count == 1)
    }

    @Test func syncRejectsRedirectingTheDataDirectoryOutsideTheContainer() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let destination = fixture.directory.appending(path: "outside")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(at: fixture.directory.appending(path: "cloud/Clipboard"),
                                                  withDestinationURL: destination)
        fixture.store.syncPreferences.setEnabled(true)
        await fixture.store.start()
        await fixture.copy("private")
        #expect(fixture.store.syncError != nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: destination.path).isEmpty)
    }

    @Test func twoMacsExchangeOnlyNewCopiesAndLeavePasteboardQueueAndStatisticsAlone() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let sender = fixture.store
        let receiver = fixture.otherStore
        await sender.start()
        await receiver.start()
        await fixture.copy("private before opt-in")
        sender.captureFilters.skipPasswords = true
        sender.syncPreferences.setEnabled(true)
        receiver.syncPreferences.setEnabled(true)
        await fixture.copy("Abc!2345")
        await fixture.copy("confidential", marker: .concealed)
        await fixture.copy("handoff", marker: .init("com.apple.is-remote-clipboard"))
        #expect(sender.items.count == 1)
        await fixture.copy("https://example.org")
        #expect(try fixture.files().count == 1)

        let count = fixture.otherBoard.changeCount
        #expect(receiver.pasteQueue.start([.text("Queued", source: .unknown, at: .now)]))
        await receiver.syncNow()
        await receiver.flush()
        #expect(receiver.syncError == nil)
        #expect(receiver.items.map(\.kind) == [.link])
        let received = try #require(receiver.items.first)
        #expect(received.deviceID == sender.syncPreferences.deviceID)
        #expect(receiver.syncPreferences.deviceName(for: received) == "Office Mac")
        let original = try #require(sender.items.first)
        #expect(original.deviceID == received.deviceID)
        #expect(sender.syncPreferences.deviceName(for: original) == nil)
        #expect(receiver.copyStatistics.totalCount == 0)
        #expect(!receiver.hasRecentCopies())
        #expect(receiver.pasteQueue.isActive)
        #expect(fixture.otherBoard.changeCount == count)

        receiver.syncPreferences.setEnabled(false)
        await fixture.copy("second copy")
        await receiver.syncNow()
        await receiver.flush()
        #expect(receiver.items.count == 1)
        receiver.syncPreferences.setEnabled(true)
        await receiver.syncNow()
        await receiver.flush()
        #expect(receiver.items.map(\.content) == ["second copy", "https://example.org"])
        receiver.clearHistory()
        await receiver.flush()
        await receiver.syncNow()
        await receiver.flush()
        #expect(receiver.items.isEmpty)
        #expect(try fixture.files().count == 2)

        sender.syncPreferences.setEnabled(false)
        await fixture.copy("private while disabled")
        sender.syncPreferences.setEnabled(true)
        await sender.syncNow()
        #expect(try fixture.files().count == 2)
        sender.clearHistory()
        await sender.flush()
        await sender.syncNow()
        #expect(try fixture.files().isEmpty)
    }

    @Test(arguments: [true, false])
    func passwordSyncUsesEachMacsFiltersAndPreservesConcealedText(skipOnReceiver: Bool) async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let sender = fixture.store
        let receiver = fixture.otherStore
        receiver.captureFilters.skipPasswords = skipOnReceiver
        await sender.start()
        await receiver.start()
        sender.syncPreferences.setEnabled(true)
        receiver.syncPreferences.setEnabled(true)
        #expect(!sender.captureFilters.skipPasswords)
        #expect(sender.captureFilters.maskPasswords)
        await fixture.copy("Abc!2345xyz")
        await fixture.copy("000123", marker: .concealed)
        #expect(try fixture.files().count == 2)
        await receiver.syncNow()
        await receiver.flush()
        if skipOnReceiver {
            #expect(receiver.items.isEmpty)
            receiver.captureFilters.skipPasswords = false
            await receiver.syncNow()
            await receiver.flush()
            #expect(receiver.items.isEmpty)
            #expect(!receiver.captureFilters.takePasswordHint())
            return
        }

        #expect(receiver.items.map(\.content) == ["000123", "Abc!2345xyz"])
        #expect(receiver.items.map { receiver.captureFilters.displayTitle(for: $0) } == ["***", "Abc***xyz"])
        #expect(receiver.captureFilters.takePasswordHint())
        let secret = try #require(receiver.items.first)
        #expect(secret.isConcealed == true)
        receiver.captureFilters.maskPasswords = false
        #expect(receiver.captureFilters.displayTitle(for: secret) == "000123")
        receiver.captureFilters.maskPasswords = true
        #expect(await receiver.copyItem(secret.id))
        #expect(fixture.otherBoard.string(forType: .string) == "000123")
        #expect(fixture.otherBoard.types?.contains(.concealed) == true)
        await receiver.flush()
        await receiver.syncNow()
        #expect(try fixture.files().count == 2)
    }

    @Test func enablingSkipPasswordsBeforeRetryDropsPendingSecretsWithoutChangingLocalHistory() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let store = fixture.store
        await store.start()
        let cloud = fixture.directory.appending(path: "cloud")
        try FileManager.default.removeItem(at: cloud)
        store.syncPreferences.setEnabled(true)
        await fixture.copy("Abc!2345xyz")
        await fixture.copy("000123", marker: .concealed)
        await fixture.copy("ordinary")
        store.captureFilters.skipPasswords = true
        try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: false)
        await store.syncNow()
        #expect(try fixture.files().count == 1)
        store.captureFilters.skipPasswords = false
        await store.syncNow()
        #expect(try fixture.files().count == 1)
        #expect(store.items.count == 3)
    }

    @Test func renamingUpdatesExistingAndQueuedCopiesWithoutRepublishing() async throws {
        var name = "Office Mac"
        let fixture = try Fixture { name }
        defer { fixture.cleanup() }
        let sender = fixture.store
        let receiver = fixture.otherStore
        await sender.start()
        await receiver.start()
        let cloud = fixture.directory.appending(path: "cloud")
        try FileManager.default.removeItem(at: cloud)
        sender.syncPreferences.setEnabled(true)
        await fixture.copy("queued before rename")
        #expect(sender.syncError != nil)

        name = "Home Mac"
        try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: false)
        await sender.syncNow()
        let url = try #require(try fixture.files().first)
        let original = try Data(contentsOf: url)
        let record = try PropertyListDecoder().decode(ClipboardSyncRecord.self, from: original)
        #expect(record.deviceID == sender.syncPreferences.deviceID)
        // iCloud may deliver the copy before the device's name file.
        let profile = cloud.appending(path: "Clipboard").appending(path: record.deviceID.uuidString + ".pasketdevice")
        let delayed = fixture.directory.appending(path: "delayed")
        try FileManager.default.moveItem(at: profile, to: delayed)
        receiver.syncPreferences.setEnabled(true)
        await receiver.syncNow()
        await receiver.flush()
        let item = try #require(receiver.items.first)
        let preferences = receiver.syncPreferences
        #expect(preferences.sourceDescription(for: item) == item.source.name)
        try FileManager.default.moveItem(at: delayed, to: profile)
        await receiver.syncNow()
        #expect(preferences.deviceName(for: item) == "Home Mac")

        name = "Renamed Mac"
        await sender.syncNow()
        await receiver.syncNow()
        #expect(preferences.deviceName(for: item) == "Renamed Mac")
        sender.syncPreferences.setCustomDeviceName("Work")
        name = "Kitchen Mac"
        await sender.syncNow()
        await receiver.syncNow()
        #expect(preferences.sourceDescription(for: item) == item.source.name + " · Work")
        let offline = ClipboardSyncPreferences(defaults: fixture.otherDefaults)
        #expect(offline.deviceName(for: item) == "Work")
        sender.syncPreferences.setCustomDeviceName("")
        await sender.syncNow()
        await receiver.syncNow()
        #expect(preferences.deviceName(for: item) == "Kitchen Mac")
        #expect(receiver.items.map(\.id) == [item.id])
        #expect(try fixture.files() == [url])
        #expect(try Data(contentsOf: url) == original)
        #expect(receiver.copyStatistics.totalCount == 0)
    }

    @Test func deviceIDAndOriginalTimeSurviveRelaunchWithoutReuploading() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let source = ClipboardSource(name: "Editor", bundleIdentifier: "test.editor")
        let text = String(repeating: "line ", count: 200)
        let item = ClipboardItem.text(text, source: source, at: .now)
        let target = ClipboardSyncTarget(accountID: fixture.account.id, skipPasswords: false)
        let sender = ClipboardPersistence(directory: fixture.directory.appending(path: "a"))
        try await sender.apply([.upsert(item, sync: target), .touch(item.id, Date.now.addingTimeInterval(50))])
        let reopened = ClipboardPersistence(directory: fixture.directory.appending(path: "a"))
        let otherAccount = try await reopened.syncPlan(in: UUID())
        #expect(otherAccount.uploads.isEmpty)
        let plan = try await reopened.syncPlan(in: fixture.account.id)
        #expect(plan.uploads.count == 1)
        let upload = await fixture.exchange(reopened)
        #expect(upload.error == nil)
        #expect(!upload.changed)

        let receiver = ClipboardPersistence(directory: fixture.directory.appending(path: "b"))
        let received = await fixture.exchange(receiver)
        #expect(received.changed)
        let summary = try #require(try await receiver.page().items.first)
        #expect(summary.deviceID == fixture.device.id)
        #expect(HistorySourceKey(summary.source) == HistorySourceKey(source))
        let full = try #require(try await receiver.item(summary.id))
        #expect(full.content == text)
        #expect(full.copiedAt == item.copiedAt)
        #expect(full.deviceID == summary.deviceID)
        let retry = await fixture.exchange(receiver)
        #expect(!retry.changed)
        #expect(try fixture.files().count == 1)

        try await receiver.apply([.delete(summary.id)])
        let afterDelete = ClipboardPersistence(directory: fixture.directory.appending(path: "b"))
        let replay = await fixture.exchange(afterDelete)
        #expect(!replay.changed)
        #expect(try await afterDelete.page().totalCount == 0)
    }

    @Test(arguments: [false, true])
    func handoffBeforeOrAfterSyncDoesNotReplaceTheSourceOrEchoTheCopy(handoffFirst: Bool) async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let receiver = fixture.store
        let source = ClipboardSource(name: "Editor", bundleIdentifier: "test.editor")
        let item = ClipboardItem.text("one copy", source: source, at: .now)
        let target = ClipboardSyncTarget(accountID: fixture.account.id, skipPasswords: false)
        await receiver.start()
        receiver.syncPreferences.setEnabled(true)
        if handoffFirst {
            await fixture.copy(item.content, marker: .init("com.apple.is-remote-clipboard"))
            #expect(receiver.items.isEmpty)
        }
        let sender = ClipboardPersistence(directory: fixture.directory.appending(path: "b"))
        try await sender.apply([.upsert(item, sync: target)])
        let uploaded = await fixture.exchange(sender)
        #expect(uploaded.error == nil)
        await receiver.syncNow()
        await receiver.flush()
        if !handoffFirst {
            await fixture.copy(item.content, marker: .init("com.apple.is-remote-clipboard"))
        }
        #expect(receiver.items.map(\.content) == [item.content])
        let received = try #require(receiver.items.first)
        #expect(receiver.syncPreferences.sourceDescription(for: received) == "Editor · Office Mac")
        #expect(receiver.items.first?.copiedAt == item.copiedAt)
        #expect(receiver.copyStatistics.totalCount == 0)
        #expect(try fixture.files().count == 1)
    }

    @Test func pausedOrOfflineSyncKeepsLocalHistoryAndRetriesOnlyWhileEnabled() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let store = fixture.store
        await store.start()
        let cloud = fixture.directory.appending(path: "cloud")
        try FileManager.default.removeItem(at: cloud)
        store.syncPreferences.setEnabled(true)
        await fixture.copy("retry after reconnect")
        #expect(store.syncError != nil)
        #expect(store.storageError == nil)
        #expect(store.items.map(\.content) == ["retry after reconnect"])
        store.setPaused(true)
        await store.flush()
        try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: false)
        await fixture.copy("paused")
        #expect(try FileManager.default.contentsOfDirectory(atPath: cloud.path).isEmpty)
        store.setPaused(false)
        await store.flush()
        await store.syncNow()
        #expect(try fixture.files().count == 1)
        #expect(store.syncError == nil)
        store.syncPreferences.setEnabled(false)
        store.clearHistory()
        await store.flush()
        await store.syncNow()
        #expect(try fixture.files().count == 1)
    }

    @Test func versionTwoUpgradeKeepsExistingHistoryOutOfTheUploadQueue() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let item = ClipboardItem.text("local", source: .unknown, at: .now)
        try await ClipboardPersistence(directory: fixture.directory).save(.init(items: [item]))
        let db = try ClipboardDatabase(url: fixture.directory.appending(path: "history.sqlite"))
        try db.execute("DROP TABLE sync_events")
        try db.execute("PRAGMA user_version = 2")
        let upgraded = ClipboardPersistence(directory: fixture.directory)
        #expect(try await upgraded.load().items.map(\.id) == [item.id])
        #expect(try db.integer("PRAGMA user_version") == 3)
        #expect(try await upgraded.syncPlan(in: fixture.account.id).uploads.isEmpty)
    }

    @Test func importsRespectFiltersAndRetentionAndNeverReplaceANewerCopy() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let persistence = ClipboardPersistence(directory: fixture.directory)
        let source = ClipboardSource(name: "Editor", bundleIdentifier: "test.EDITOR")
        let recent = ClipboardItem.text("same", source: .unknown, at: .now)
        var limits = ClipboardRetention.default
        limits.maximumItems = 1
        limits.maximumTextCharacters = 12
        try await persistence.save(.init(items: [recent], retention: limits))
        func receive(_ text: String, _ offset: TimeInterval = 10, excluded: Set<String> = []) async throws -> Bool {
            let record = ClipboardSyncRecord(copiedAt: recent.copiedAt.addingTimeInterval(offset), source: source,
                                             deviceID: fixture.device.id, text: text, image: nil)
            return try await persistence.receive(record, id: UUID(), skipPasswords: true, excludedApps: excluded) != nil
        }
        #expect(try await !receive("same", -1))
        #expect(try await !receive("excluded", excluded: ["test.editor"]))
        #expect(try await !receive("Abc!2345"))
        #expect(try await !receive("a long message"))
        #expect(try await persistence.load().items.first?.deviceID == nil)
        #expect(try await receive("same"))
        let updated = try await persistence.load().items
        #expect(updated.map(\.id) == [recent.id])
        #expect(updated.first?.deviceID == fixture.device.id)
        #expect(try await receive("other", 20))
        #expect(try await persistence.load().items.map(\.content) == ["other"])
    }

    @Test func skippingPasswordsAlsoProtectsUnmarkedRepeatsWhileImagesSync() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let a = ClipboardPersistence(directory: fixture.directory.appending(path: "a"))
        let b = ClipboardPersistence(directory: fixture.directory.appending(path: "b"))
        let target = ClipboardSyncTarget(accountID: fixture.account.id, skipPasswords: true)
        let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let png = try #require(bitmap.representation(using: .png, properties: [:]))
        let picture = try await a.importImage(png, source: .unknown, at: .now)
        let file = ClipboardFile(path: "/private/file", name: "file", bookmark: Data([1, 2, 3]))
        let ref = ClipboardItem(kind: .file, title: "file", content: file.path, source: .unknown,
                                copiedAt: .now, fingerprint: "file:abc", files: [file])
        var concealed = ClipboardItem.text("hidden", source: .unknown, at: .now)
        concealed.isConcealed = true
        let duplicate = ClipboardItem.text("hidden", source: .unknown, at: .now)
        try await a.apply([.upsert(picture, sync: target), .upsert(ref, sync: target),
                           .upsert(concealed), .upsert(duplicate, sync: target)])
        let upload = await fixture.exchange(a)
        #expect(upload.error == nil)
        #expect(try fixture.files().count == 1)
        let download = await fixture.exchange(b)
        #expect(download.error == nil)
        let copies = try await b.load().items
        #expect(copies.map(\.kind) == [.image])
        #expect(copies.first?.fingerprint == picture.fingerprint)
        let image = try #require(copies.first?.image)
        #expect(await b.hasImage(image))
    }
}

@MainActor
private final class Fixture {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    nonisolated final class Identity: Sendable {
        let value = Mutex<String?>("account")
    }
    let identity = Identity()
    let account: ClipboardSyncAccount
    private let suite = "SyncTests.\(UUID())"
    let defaults: UserDefaults
    let otherDefaults: UserDefaults
    let device = ClipboardSyncDevice(id: UUID(), name: "Office Mac")
    let board = NSPasteboard.withUniqueName()
    let otherBoard = NSPasteboard.withUniqueName()
    let drive: ClipboardSyncDrive
    let store: ClipboardStore
    let otherStore: ClipboardStore

    init(computerName: @escaping () -> String? = { "Office Mac" }) throws {
        let cloud = directory.appending(path: "cloud")
        try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: true)
        account = try #require(ClipboardSyncAccount("account" as NSString))
        drive = ClipboardSyncDrive(identityToken: { [identity] in
            identity.value.withLock { $0 as NSString? }
        }, containerURL: {
            FileManager.default.fileExists(atPath: cloud.path) ? cloud : nil
        })
        defaults = try #require(UserDefaults(suiteName: suite))
        otherDefaults = try #require(UserDefaults(suiteName: suite + ".other"))
        store = ClipboardStore(directory: directory.appending(path: "a"), pasteboard: board, statisticsDefaults: defaults,
                               captureFilters: .init(defaults: defaults),
                               syncPreferences: .init(defaults: defaults, computerName: computerName), syncDrive: drive)
        otherStore = ClipboardStore(directory: directory.appending(path: "b"), pasteboard: otherBoard, statisticsDefaults: otherDefaults,
                                    captureFilters: .init(defaults: otherDefaults),
                                    syncPreferences: .init(defaults: otherDefaults) { "Receiver Mac" }, syncDrive: drive)
    }

    func files() throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: directory.appending(path: "cloud/Clipboard"), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "pasketclip" }
    }

    func copy(_ value: String, marker: NSPasteboard.PasteboardType? = nil) async {
        board.clearContents()
        board.setString(value, forType: .string)
        if let marker { board.setData(Data(), forType: marker) }
        store.pollClipboard()
        await store.flush()
        await store.syncNow()
    }

    func exchange(_ persistence: ClipboardPersistence) async -> ClipboardSyncDrive.Result {
        await drive.exchange(in: account, persistence: persistence, device: device, skipPasswords: false,
                             excludedApps: [])
    }

    func cleanup() {
        store.stop()
        otherStore.stop()
        board.releaseGlobally()
        otherBoard.releaseGlobally()
        defaults.removePersistentDomain(forName: suite)
        defaults.removePersistentDomain(forName: suite + ".other")
        try? FileManager.default.removeItem(at: directory)
    }
}
