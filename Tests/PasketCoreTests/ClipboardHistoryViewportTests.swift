import AppKit
import Observation
import SwiftUI
import Testing
@testable import PasketCore

@Suite(.serialized) @MainActor
struct ClipboardHistoryViewportTests {
    @Test(arguments: [false, true])
    func documentPlacesRowsAndImageStripsAtTheirIndexedPositions(management: Bool) async throws {
        _ = NSApplication.shared
        let model = ViewportFixture()
        model.management = management
        let now = Date.now
        model.references = (0..<100).map {
            ClipboardHistoryReference(id: UUID(), copiedAt: now.addingTimeInterval(-Double($0 / 5 * 120)),
                                      hasImagePreview: (1...3).contains($0 % 5))
        }
        let hosting = NSHostingView(rootView: ViewportFixtureView(model: model))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = hosting
        await settle(hosting)
        let scroll = try #require(findScrollView(in: hosting))
        for offset in [0.0, 1_200.0] {
            scroll.contentView.scroll(to: CGPoint(x: 0, y: offset))
            scroll.reflectScrolledClipView(scroll.contentView)
            await settle(hosting)
            let layout = model.layout
            let rect = scroll.documentVisibleRect
            let visible = layout.visibleEntries(in: rect.minY..<rect.maxY, overscan: 0)
            for entry in layout.entries[visible] {
                if case .batch = entry.id, !management { continue }
                let frame = try #require(model.frames[entry.id])
                #expect(abs(frame.minY - (entry.y - rect.minY)) < 1)
                #expect(abs(frame.height - entry.height) < 1)
                #expect(abs(frame.minX - ClipboardHistoryLayout.inset) < 1)
                #expect(abs(frame.width + 2 * ClipboardHistoryLayout.inset - rect.width) < 1)
            }
        }
    }

    @Test func searchReusesTextRowSlotsAndRebindsTheirItems() async throws {
        _ = NSApplication.shared
        let model = ViewportFixture()
        let hosting = NSHostingView(rootView: ViewportFixtureView(model: model, search: true))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: TimelineFrames.minimumWidth, height: 480),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = hosting
        await settle(hosting)
        let first = model.references[0]
        let slot = try #require(model.slots[first.id])
        let replacement = ClipboardHistoryReference(id: UUID(), copiedAt: first.copiedAt)
        model.references[0] = replacement
        model.suffix = " (new result)"
        await settle(hosting)
        #expect(model.rendered[replacement.id]?.last == "Loading history… (new result)")
        #expect(model.slots[replacement.id] == slot)
        #expect(model.slots[model.references[1].id] != slot)
    }

    @Test func scrollingReusesRowsButPreservesUpdatesAndExactSelectionBounds() async throws {
        _ = NSApplication.shared
        let model = ViewportFixture()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: TimelineFrames.minimumWidth, height: 480),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let hosting = NSHostingView(rootView: ViewportFixtureView(model: model))
        window.contentView = hosting
        await settle(hosting)
        let scroll = try #require(findScrollView(in: hosting))
        let shared = model.references[6].id
        let initial = try #require(model.rendered[shared])

        // Move the rendered range but keep this row inside it.
        scroll.contentView.scroll(to: CGPoint(x: 0, y: 160))
        scroll.reflectScrolledClipView(scroll.contentView)
        await settle(hosting)
        #expect(model.rendered[shared]?.count == initial.count)

        // Change a dependency read inside the row, then one captured by the parent.
        model.loaded = true
        await settle(hosting)
        #expect(model.rendered[shared]?.last == "Loaded history entry")
        model.suffix = " (marked)"
        await settle(hosting)
        #expect(model.rendered[shared]?.last == "Loaded history entry (marked)")

        // The first row inside the old bounds is now above the visible area.
        scroll.contentView.scroll(to: CGPoint(x: 0, y: 240))
        scroll.reflectScrolledClipView(scroll.contentView)
        await settle(hosting)
        let target = try #require(model.layout.entry(for: model.references[4].id))
        #expect(target.y >= 160 && target.y < scroll.documentVisibleRect.minY)
        model.selectedID = model.references[4].id
        await settle(hosting)
        #expect(abs(scroll.documentVisibleRect.minY - target.y) < 1)
    }

    @Test func nativeScrollbarKeepsItsRangeWhenDistantPlaceholdersLoad() async throws {
        _ = NSApplication.shared
        let model = ViewportFixture()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: TimelineFrames.minimumWidth, height: 480),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let hosting = NSHostingView(rootView: ViewportFixtureView(model: model))
        window.contentView = hosting
        await settle(hosting)
        let scroll = try #require(findScrollView(in: hosting))
        let document = try #require(scroll.documentView)
        #expect(abs(document.bounds.height - model.layout.height) < 1)
        let height = document.bounds.height
        let proportion = try #require(scroll.verticalScroller?.knobProportion)
        #expect(proportion > 0)
        #expect(proportion < 0.02)

        let destination = try #require(model.layout.entry(for: model.references[950].id))
        scroll.contentView.scroll(to: CGPoint(x: 0, y: destination.y))
        scroll.reflectScrolledClipView(scroll.contentView)
        await settle(hosting)
        #expect(model.requests.contains { $0.contains(950) })
        #expect(model.requests.allSatisfy { $0.count <= 100 })
        let offset = scroll.documentVisibleRect.minY
        #expect(abs(offset - destination.y) < 1)

        model.loaded = true
        await settle(hosting)
        #expect(document.bounds.height == height)
        #expect(abs(scroll.documentVisibleRect.minY - offset) < 1)
        #expect(scroll.verticalScroller?.knobProportion == proportion)

        // Selection can reveal an offscreen row that has no instantiated view yet.
        model.selectedID = model.references[10].id
        await settle(hosting)
        let selected = try #require(model.layout.entry(for: model.references[10].id))
        #expect(scroll.documentVisibleRect.minY <= selected.y + 1)
        #expect(scroll.documentVisibleRect.maxY >= selected.maxY - 1)
    }

    @Test func timestampJumpCentersAnAlreadyFocusedResultInTheNewLayout() async throws {
        _ = NSApplication.shared
        let model = ViewportFixture()
        let history = model.references
        let result = history[825]
        model.references = [result]
        model.selectedID = result.id
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: TimelineFrames.minimumWidth, height: 480),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let hosting = NSHostingView(rootView: ViewportFixtureView(model: model))
        window.contentView = hosting
        await settle(hosting)
        let scroll = try #require(findScrollView(in: hosting))
        model.references = history
        model.jumpID = result.id
        await settle(hosting)
        let target = try #require(model.layout.entry(for: result.id))
        #expect(abs(scroll.documentVisibleRect.midY - (target.y + target.height / 2)) < 1)
        #expect(model.requests.contains { $0.contains(825) })
    }

    @Test(arguments: [false, true])
    func backRestoresTheExactSearchOffsetEvenWithOffscreenFocus(management: Bool) async throws {
        _ = NSApplication.shared
        let model = ViewportFixture()
        model.management = management
        let history = model.references
        let matches = Array(history.suffix(150))
        model.references = matches
        model.selectedID = matches[0].id
        model.viewport.offset = 900
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: TimelineFrames.minimumWidth, height: 480),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let hosting = NSHostingView(rootView: ViewportFixtureView(model: model, search: true))
        window.contentView = hosting
        await settle(hosting)
        let scroll = try #require(findScrollView(in: hosting))
        #expect(model.viewport.offset == 0)
        scroll.contentView.scroll(to: CGPoint(x: 0, y: 2_435))
        scroll.reflectScrolledClipView(scroll.contentView)
        await settle(hosting)
        let saved = model.viewport.offset
        #expect(abs(saved - 2_435) < 1)

        model.references = history
        model.selectedID = matches[65].id
        model.jumpID = model.selectedID
        await settle(hosting)
        #expect(model.viewport.offset > model.layout.height / 2)
        model.references = matches
        model.selectedID = matches[0].id
        model.jumpID = nil
        model.restoreOffset = saved
        await settle(hosting)
        #expect(abs(scroll.documentVisibleRect.minY - saved) < 1)
        model.selectedID = matches[1].id
        await settle(hosting)
        let entry = try #require(model.layout.entry(for: matches[1].id))
        #expect(abs(scroll.documentVisibleRect.minY - entry.y) < 1)
    }

    @Test func layoutAndProgrammaticScrollingDoNotEagerlyExpandSearch() async throws {
        _ = NSApplication.shared
        let model = ViewportFixture()
        model.canExpand = true
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: TimelineFrames.minimumWidth, height: 480),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let hosting = NSHostingView(rootView: ViewportFixtureView(model: model))
        window.contentView = hosting
        await settle(hosting)
        #expect(model.expansions == 0)
        let scroll = try #require(findScrollView(in: hosting))
        scroll.contentView.scroll(to: CGPoint(x: 0, y: model.layout.height))
        scroll.reflectScrolledClipView(scroll.contentView)
        await settle(hosting)
        #expect(model.expansions == 0)
    }

    private func findScrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        return view.subviews.lazy.compactMap { findScrollView(in: $0) }.first
    }

    private func settle(_ view: NSView) async {
        for _ in 0..<10 {
            view.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(10))
        }
    }
}

@MainActor @Observable private final class ViewportFixture {
    var references = (0..<1000).map { _ in ClipboardHistoryReference(id: UUID(), copiedAt: .now) }
    var management = false
    var layout: ClipboardHistoryLayout { ClipboardHistoryLayout(references, management: management) }
    @ObservationIgnored var frames: [ClipboardHistoryLayout.Entry.ID: CGRect] = [:]
    let revision = UUID()
    var selectedID: UUID?
    var jumpID: UUID?
    let viewport = HistoryViewportPosition()
    var restoreOffset: Double?
    var loaded = false
    var suffix = ""
    @ObservationIgnored var rendered: [UUID: [String]] = [:]
    @ObservationIgnored var slots: [UUID: UUID] = [:]
    var canExpand = false
    var expansions = 0
    var requests: [Range<Int>] = []

    func label(for entry: ClipboardHistoryLayout.Entry, suffix: String) -> String {
        let value = (loaded ? "Loaded history entry" : "Loading history…") + suffix
        if case .item(let id) = entry.id { rendered[id, default: []].append(value) }
        return value
    }
}

private struct ViewportFixtureView: View {
    let model: ViewportFixture
    var search = false

    var body: some View {
        let suffix = model.suffix
        ClipboardHistoryViewport(layout: model.layout, selectedID: model.selectedID, revision: model.revision,
                                 load: { model.requests.append($0) },
                                 isSearchingHistory: search, jumpID: model.jumpID,
                                 viewportPosition: model.viewport, restoreOffset: model.restoreOffset, reuseSearchRows: search,
                                 canLoadBroaderMatches: model.canExpand,
                                 loadBroaderMatches: { model.expansions += 1 },
                                 footer: { Text("Find broader matches") }) { entry in
            FixtureRow(entry: entry, model: model, suffix: suffix)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("viewport")) } action: {
                    model.frames[entry.id] = $0
                }
        }
        .coordinateSpace(name: "viewport")
    }
}

private struct FixtureRow: View {
    let entry: ClipboardHistoryLayout.Entry
    let model: ViewportFixture
    let suffix: String
    @State private var slot = UUID()

    var body: some View {
        Text(model.label(for: entry, suffix: suffix))
            .onChange(of: entry.id, initial: true) {
                if case .item(let id) = entry.id { model.slots[id] = slot }
            }
    }
}
