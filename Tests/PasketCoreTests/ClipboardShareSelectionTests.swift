import AppKit
import Testing
@testable import PasketCore

@Suite(.serialized) @MainActor
struct ClipboardShareSelectionTests {
    private func contents(_ store: ClipboardStore, reverse: Bool = false) async throws -> [String] {
        let items = try #require(await store.shareSelection(reverse: reverse))
        return items.map { item in
            switch item {
            case .text(let text): text
            case .image(let image): "\(image.width) × \(image.height)"
            }
        }
    }

    @Test func sharesFullNotesLinksAndEmailsInTimelineOrderWithoutCopying() async throws {
        let fixture = try ClipboardTestFixture()
        await fixture.start()
        let note = String(repeating: "这是测试。\n", count: 110) + "Last line"
        let selected = ["first@example.com", "https://example.com", note]
        for item in [note, selected[1], "Skip me", selected[0]] { await fixture.copy(item) }
        await fixture.restart()
        let store = fixture.store
        let history = store.items
        let count = fixture.pasteboard.changeCount
        try #require(history.count == 4)
        #expect(history[3].content.count == 500)
        store.select(history[3].id)
        #expect(try await contents(store) == [note])
        store.select(history[0].id, command: true)
        store.select(history[2].id, command: true)
        #expect(try await contents(store) == selected)
        #expect(try await contents(store, reverse: true) == selected.reversed())
        #expect(store.items == history)
        #expect(store.selectedID == history[2].id)
        #expect(fixture.pasteboard.changeCount == count)
        await fixture.cleanUp()
    }

    @Test func masksConfidentialAndLikelyPasswordsAndRejectsStaleRequests() async throws {
        let fixture = try ClipboardTestFixture()
        await fixture.start()
        let store = fixture.store
        let concealed = "Abc" + String(repeating: "x", count: 520) + "xyz"
        fixture.write(concealed)
        try #require(fixture.pasteboard.setData(Data(), forType: .concealed))
        store.pollClipboard()
        await store.flush()
        await fixture.copy("Ab!123cd")
        let items = store.items
        try #require(items.count == 2)
        store.select(items[0].id)
        store.select(items[1].id, shift: true)
        #expect(try await contents(store) == ["Ab***cd", "Abc***xyz"])
        store.captureFilters.maskPasswords = false
        #expect(try await contents(store) == ["Ab!123cd", concealed])
        let privacyChanged = Task.immediate { await store.shareSelection() }
        store.captureFilters.maskPasswords = true
        #expect(await privacyChanged.value == nil)
        let selectionChanged = Task.immediate { await store.shareSelection() }
        store.select(items[0].id)
        #expect(await selectionChanged.value == nil)
        let dismissed = Task.immediate { await store.shareSelection() }
        store.invalidatePresentation()
        #expect(await dismissed.value == nil)
        await fixture.cleanUp()
    }

    @Test func sharesImagesAndFinderGroupsButNeverLeaksPathsOrDropsMissingFiles() async throws {
        let fixture = try ClipboardTestFixture()
        await fixture.start()
        let store = fixture.store
        let board = fixture.pasteboard
        board.clearContents()
        try #require(board.setData(ClipboardTests.animatedGIF(), forType: .gifImage))
        store.pollClipboard()
        await store.flush()
        let files = ["a.png", "b.png"].map { fixture.directory.appending(path: $0) }
        try ClipboardTests.smallPNG(width: 12).write(to: files[0])
        try ClipboardTests.smallPNG(width: 16).write(to: files[1])
        board.clearContents()
        try #require(board.writeObjects(files as [NSURL]))
        store.pollClipboard()
        await store.flush()
        await fixture.copy("Caption")
        let items = store.items
        try #require(items.count == 3)
        store.select(items[1].id)
        store.select(items[2].id, shift: true)
        let images = ["12 × 6", "16 × 6", "1 × 1"]
        #expect(try await contents(store) == images)
        store.select(items[0].id, command: true)
        #expect(try await contents(store) == ["Caption"] + images)
        try FileManager.default.removeItem(at: files[0])
        #expect(await store.shareSelection() == nil)
        #expect(store.toasts.current?.style == .error)
        #expect(board.string(forType: .string) == "Caption")

        let text = fixture.directory.appending(path: "plain.txt")
        try Data("Private".utf8).write(to: text)
        board.clearContents()
        try #require(board.writeObjects([files[1], text] as [NSURL]))
        store.pollClipboard()
        await store.flush()
        store.select(try #require(store.items.first?.id))
        #expect(!store.canShareSelection)
        #expect(await store.shareSelection() == nil)
        await fixture.cleanUp()
    }

    @Test func copyingShareImageSkipsHistoryAndProtectsAnInFlightPaste() async throws {
        let fixture = try ClipboardTestFixture()
        await fixture.start()
        await fixture.copy("Older")
        await fixture.copy("Newer")
        let store = fixture.store
        let history = store.items
        let png = try ClipboardTests.smallPNG()
        let queue = store.pasteQueue
        let count = fixture.pasteboard.changeCount
        try #require(queue.start(history))
        #expect(!store.copyShareImage(Data()))
        let pasted = await queue.advance(copy: { _, _ in
            #expect(!store.copyShareImage(png))
            #expect(fixture.pasteboard.changeCount == count)
            return count
        }, paste: { _ in true })
        #expect(pasted && queue.isActive)
        #expect(store.copyShareImage(png))
        #expect(!queue.isActive)
        #expect(fixture.pasteboard.data(forType: .png) == png)
        #expect(fixture.pasteboard.string(forType: .string) == nil)
        store.pollClipboard()
        await store.flush()
        #expect(store.items == history)
        #expect(store.copyStatistics.totalCount == 2)
        await fixture.cleanUp()
    }
}
