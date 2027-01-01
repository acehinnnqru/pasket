import AppKit
import SwiftUI
import Testing
@testable import PasketCore

struct HistoryRowWindowTests {
    private let items = (0..<30).map {
        ClipboardHistoryReference(id: UUID(), copiedAt: Date(timeIntervalSinceReferenceDate: -86_400 * Double($0)))
    }

    @Test func fourRowStepsKeepTheSameNumberAcrossDates() {
        var window = HistoryRowWindow()
        #expect(window.rows(in: items) == items[0..<9])
        let down = window.page(down: true, selection: items[6].id, in: items)
        #expect(window.rows(in: items) == items[4..<13])
        #expect(down == items[10].id)
        let up = window.page(down: false, selection: down, in: items)
        #expect(up == items[6].id)
        #expect(window.rows(in: items) == items[0..<9])
    }

    @Test func navigationClampsAndAlwaysFillsTheLastWindow() {
        var window = HistoryRowWindow()
        window.reveal(8, count: items.count)
        #expect(window.first == 0)
        window.reveal(9, count: items.count)
        #expect(window.rows(in: items) == items[1..<10])
        window.reveal(0, count: items.count)
        #expect(window.first == 0)
        window.scroll(by: 1000, count: items.count)
        #expect(window.rows(in: items) == items[21..<30])
        #expect(window.page(down: true, selection: items[27].id, in: items) == items.last?.id)
        #expect(window.rows(in: items) == items[21..<30])
        window.scroll(by: -1000, count: items.count)
        #expect(window.page(down: false, selection: items[1].id, in: items) == items.first?.id)
        #expect(window.first == 0)
    }

    @Test func timestampJumpShowsContextWithoutLeavingEmptySlotsAtTheEdges() {
        var window = HistoryRowWindow()
        window.center(15, count: items.count)
        #expect(window.rows(in: items) == items[11...19])
        window.center(29, count: items.count)
        #expect(window.rows(in: items) == items[21...29])
        window.center(1, count: items.count)
        #expect(window.first == 0)
    }

    @Test func wheelRenumbersImmediatelyAndPagingResumesOnScreen() {
        var window = HistoryRowWindow()
        window.scroll(by: 1, count: items.count)
        #expect(window.rows(in: items).first == items[1])
        #expect(window.rows(in: items).last == items[9])
        window.scroll(by: 10, count: items.count)
        #expect(window.page(down: true, selection: items.first?.id, in: items) == items[15].id)
        #expect(window.rows(in: items).first == items[15])
        let short = Array(items.prefix(3))
        #expect(window.rows(in: short) == short[...])
        #expect(window.page(down: true, selection: items.first?.id, in: short) == short.last?.id)
        #expect(window.first == 0)
        #expect(window.rows(in: []).isEmpty)
        #expect(window.page(down: false, selection: nil, in: []) == nil)
    }

    @Test func smallerPanelsKeepFocusAndUseTheSameFourRowStep() {
        var window = HistoryRowWindow()
        window.resize(to: 6, selection: items[8].id, in: items)
        #expect(window.rows(in: items) == items[3..<9])
        let next = window.page(down: true, selection: items[8].id, in: items)
        #expect(next == items[12].id)
        #expect(window.rows(in: items) == items[7..<13])
        window.reset()
        #expect(window.rows(in: items) == items[0..<6])
        window.resize(to: 12, selection: items[12].id, in: items)
        #expect(window.rows(in: items) == items[0..<9])
    }

    @Test func wheelAcceleratesButResetsAfterAPauseOrDirectionChange() {
        var wheel = HistoryWheelMotion()
        let burst = (0..<9).map { wheel.steps(delta: -3, precise: false, time: Double($0) * 0.05) }
        #expect(burst == [1, 1, 2, 2, 3, 3, 4, 4, 4])
        #expect(wheel.steps(delta: -3, precise: false, time: 1) == 1)
        #expect(wheel.steps(delta: -1, precise: false, time: 1.05) == 1)
        #expect(wheel.steps(delta: -1, precise: false, time: 1.10) == 2)
        #expect(wheel.steps(delta: 1, precise: false, time: 1.11) == -1)
    }

    @Test func trackpadAccumulatesPartialStepsOnlyWithinOneDirectionAndGesture() {
        var wheel = HistoryWheelMotion()
        #expect(wheel.steps(delta: -15, precise: true, time: 0) == 0)
        #expect(wheel.steps(delta: -20, precise: true, time: 0.01) == 1)
        #expect(wheel.steps(delta: -61, precise: true, time: 0.02) == 2)
        #expect(wheel.steps(delta: 30, precise: true, time: 0.03) == 0)
        #expect(wheel.steps(delta: -30, precise: true, time: 0.04) == 0)
        #expect(wheel.steps(delta: -5, precise: true, time: 0.05, began: true) == 0)
        #expect(wheel.steps(delta: -300, precise: true, time: 0.06) == 4)
    }
}

@MainActor
struct HistoryRowListTests {
    @Test func wheelScrollsOnlyRowsAndReloadsTheVisiblePages() async throws {
        _ = NSApplication.shared
        let model = RowListFixture()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: TimelineFrames.minimumWidth, height: 355),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let host = NSHostingView(rootView: RowListFixtureView(model: model))
        window.contentView = host
        await settle(host)
        let monitor = try #require(capture(in: host))
        #expect(model.expansions == 0)
        #expect(model.requests == [0..<50])
        let event = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .line,
                                         wheelCount: 1, wheel1: -1, wheel2: 0, wheel3: 0))
        monitor.handleScroll(try #require(NSEvent(cgEvent: event)))
        await settle(host)
        #expect(model.rows.first == 1)
        let saved = model.viewport.offset
        #expect(saved == 1)
        #expect(model.selected == model.items.first?.id)
        #expect(model.requests.count == 1)

        model.selected = model.items[70].id
        await settle(host)
        #expect(model.rows.first == 62)
        #expect(model.requests.last == 50..<100)
        monitor.onScroll?(100)
        await settle(host)
        #expect(model.rows.first == 91)
        #expect(model.expansions == 0)
        monitor.onScroll?(1)
        await settle(host)
        #expect(model.expansions == 1)

        // Back restores where the user scrolled even when focus was left above the window.
        model.selected = model.items.first?.id
        model.restoreOffset = saved
        await settle(host)
        #expect(model.rows.first == 1)
        model.selected = model.items[70].id
        await settle(host)
        #expect(model.rows.first == 62)

        model.acceptsScroll = false
        await settle(host)
        #expect(capture(in: host) == nil)
    }

    private func capture(in view: NSView) -> HistoryWheelMonitor.CaptureView? {
        if let capture = view as? HistoryWheelMonitor.CaptureView { return capture }
        return view.subviews.lazy.compactMap { capture(in: $0) }.first
    }

    private func settle(_ view: NSView) async {
        for _ in 0..<8 {
            view.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(10))
        }
    }
}

@MainActor @Observable private final class RowListFixture {
    let items = (0..<100).map { _ in ClipboardHistoryReference(id: UUID(), copiedAt: .now) }
    let revision = UUID()
    var selected: UUID?
    let viewport = HistoryViewportPosition()
    var restoreOffset: Double?
    var rows = HistoryRowWindow()
    var acceptsScroll = true
    var requests: [Range<Int>] = []
    var expansions = 0

    init() { selected = items.first?.id }
}

private struct RowListFixtureView: View {
    @Bindable var model: RowListFixture

    var body: some View {
        HistoryRowList(items: model.items, selectedID: model.selected, revision: model.revision,
                       viewportPosition: model.viewport, restoreOffset: model.restoreOffset,
                       window: $model.rows, acceptsScroll: model.acceptsScroll,
                       load: { model.requests.append($0) }, canExpand: true,
                       expand: { model.expansions += 1 }, footer: { Text("More") }) { item, number in
            Text("\(number) \(item.id)")
        }
    }
}
