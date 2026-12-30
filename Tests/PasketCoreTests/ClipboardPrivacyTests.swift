import AppKit
import Testing
@testable import PasketCore

@Suite @MainActor
struct ClipboardPrivacyTests {
    @Test func passwordMasksKeepOnlyTheEndsAndCountWholeCharacters() {
        #expect(ClipboardPassword.mask("  Abc!2345xyz\n") == "Abc***xyz")
        #expect(ClipboardPassword.mask("Abc!2345") == "Ab***45")
        #expect(ClipboardPassword.mask("123456") == "***")
        #expect(ClipboardPassword.mask("☕️A2!secret🤝🏾xyz") == "☕️A2***xyz")
        #expect(ClipboardPassword.mask("line 1\nline 2") == "***")
    }

    @Test func likelyPasswordFilterIsOptionalAndOnlyMatchesSingleTextTokens() throws {
        let suite = "ClipboardPrivacyTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let filters = ClipboardCaptureFilters(defaults: defaults)
        #expect(!filters.skipPasswords)
        #expect(!filters.excludesText("Abc!2345"))
        filters.skipPasswords = true
        #expect(filters.excludesText("Abc!2345"))
        #expect(filters.excludesText("  Zp2r9!Ls64qA\n"))
        #expect(filters.excludesText("Az1$" + String(repeating: "b", count: 124)))
        for value in ["Ab!2345", "Az1$" + String(repeating: "b", count: 125), "123456",
                      "abc!2345", "ABC!2345", "Abc12345", "Abcd!efg", "First note! 123",
                      "First\nNote!123", "https://example.com/Doc?id=42", "Name+1@example.com"] {
            #expect(!filters.excludesText(value))
        }
    }

    @Test func exclusionsUseBundleIdentityAndRememberAnEmptyList() throws {
        let suite = "ClipboardPrivacyTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let list = ClipboardCaptureFilters(defaults: defaults)
        #expect(list.excludedApps.isEmpty)
        #expect(list.maskPasswords)
        #expect(!list.skipPasswords)
        let passwords = ClipboardCaptureFilters.Application(name: "Passwords", bundleIdentifier: "com.apple.Passwords")
        list.add([passwords])
        list.remove(passwords)
        #expect(ClipboardCaptureFilters(defaults: defaults).excludedApps.isEmpty)

        let vault = ClipboardCaptureFilters.Application(name: "Vault", bundleIdentifier: "test.Vault")
        let other = ClipboardCaptureFilters.Application(name: "Vault", bundleIdentifier: "test.Other")
        list.add([vault, .init(name: "Renamed", bundleIdentifier: "test.vault"), other])
        let loaded = ClipboardCaptureFilters(defaults: defaults)
        #expect(loaded.excludedApps.count == 2)
        #expect(loaded.excludesApp("test.VAULT"))
        #expect(!loaded.excludesApp("test.VaultHelper"))
        #expect(!loaded.excludesApp(nil))
        loaded.remove(vault)
        #expect(loaded.excludedApps == [other])
    }

    @Test func fastAppSwitchCannotAttributeAPendingPrivateCopyToTheNextApp() throws {
        let suite = "ClipboardPrivacyTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let board = NSPasteboard.withUniqueName()
        defer {
            defaults.removePersistentDomain(forName: suite)
            board.releaseGlobally()
        }
        let vault = ClipboardSource(name: "Passwords", bundleIdentifier: "com.apple.Passwords")
        let editor = ClipboardSource(name: "Passwords", bundleIdentifier: "test.editor")
        var foreground = vault
        let filters = ClipboardCaptureFilters(defaults: defaults)
        filters.add([.init(name: "Passwords", bundleIdentifier: "com.apple.Passwords")])
        let monitor = ClipboardMonitor(pasteboard: board, filters: filters, frontmostSource: { foreground })
        var copies: [String] = []
        monitor.onCapture = { if case let .text(value, _, _, _) = $0 { copies.append(value) } }
        monitor.applicationActivated(vault)
        board.clearContents()
        board.setString("switch before poll", forType: .string)
        foreground = editor
        monitor.applicationActivated(editor)
        monitor.poll()
        board.clearContents()
        board.setString("allowed", forType: .string)
        monitor.poll()

        foreground = vault
        monitor.applicationActivated(vault)
        board.clearContents()
        board.setString("poll before activation notification", forType: .string)
        foreground = editor
        monitor.poll()
        monitor.applicationActivated(editor)
        monitor.poll()
        #expect(copies == ["allowed"])
    }

    @Test func privacyChecksPrecedeRequestsForClipboardPayloads() throws {
        let suite = "ClipboardPrivacyTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let board = NSPasteboard.withUniqueName()
        defer {
            defaults.removePersistentDomain(forName: suite)
            board.releaseGlobally()
        }
        let editor = ClipboardSource(name: "Editor", bundleIdentifier: "test.editor")
        let vault = ClipboardSource(name: "Passwords", bundleIdentifier: "com.apple.Passwords")
        var foreground = editor
        let filters = ClipboardCaptureFilters(defaults: defaults)
        filters.add([.init(name: "Passwords", bundleIdentifier: "com.apple.Passwords")])
        let monitor = ClipboardMonitor(pasteboard: board, filters: filters, frontmostSource: { foreground })
        let provider = PayloadProvider()
        func publish(_ type: NSPasteboard.PasteboardType, marker: String? = nil, source: String = "test.editor") {
            let item = NSPasteboardItem()
            item.setDataProvider(provider, forTypes: [type])
            if let marker { item.setString(source, forType: .init(marker)) }
            board.clearContents()
            #expect(board.writeObjects([item]))
            monitor.poll()
        }
        for type: NSPasteboard.PasteboardType in [.png, .fileURL, .gifImage] {
            publish(type, marker: "org.nspasteboard.ConcealedType")
        }
        filters.skipPasswords = true
        for type: NSPasteboard.PasteboardType in [.string, .png, .fileURL] {
            foreground = editor
            monitor.applicationActivated(editor)
            monitor.setPaused(true)
            publish(type)
            monitor.setPaused(false)
            monitor.poll()
            publish(type, marker: "org.nspasteboard.ConcealedType")
            publish(type, marker: "org.nspasteboard.source", source: "com.apple.Passwords")
            foreground = vault
            monitor.applicationActivated(vault)
            publish(type, marker: "org.nspasteboard.source")
        }
        #expect(provider.reads == 0)
        foreground = editor
        monitor.applicationActivated(editor)
        monitor.skipsUniversalClipboard = true
        for type: NSPasteboard.PasteboardType in [.string, .png, .fileURL] {
            publish(type, marker: "com.apple.is-remote-clipboard")
        }
        #expect(provider.reads == 0)
        publish(.string)
        #expect(provider.reads == 1)
        monitor.skipsUniversalClipboard = false
        publish(.string, marker: "com.apple.is-remote-clipboard")
        #expect(provider.reads == 2)
    }
}

private final class PayloadProvider: NSObject, NSPasteboardItemDataProvider {
    var reads = 0

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        reads += 1
        item.setString("example", forType: type)
    }
}
