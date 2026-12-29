import Foundation
import Testing
@testable import PasketCore

struct TimelinePreviewTests {
    @Test func savedPinFollowsFocusAcrossPresentationsUntilToggledOff() throws {
        let name = "TimelinePreviewTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let preferences = AppearancePreferences(defaults: defaults)
        preferences.keepTimelinePreviewOpen.toggle()
        let reopened = AppearancePreferences(defaults: defaults)
        var state = TimelinePreview()
        let a = UUID(), b = UUID()
        #expect(state.displayedID(focus: nil, pinned: reopened.keepTimelinePreviewOpen) == nil)
        #expect(state.displayedID(focus: a, pinned: reopened.keepTimelinePreviewOpen) == a)
        #expect(state.displayedID(focus: b, pinned: reopened.keepTimelinePreviewOpen) == b)
        reopened.keepTimelinePreviewOpen.toggle()
        #expect(!AppearancePreferences(defaults: defaults).keepTimelinePreviewOpen)
        #expect(state.displayedID(focus: b, pinned: reopened.keepTimelinePreviewOpen) == nil)
        state.move(to: .hover(a))
        #expect(state.pending?.delay == .seconds(1))
    }

    @Test func dwellCancelsAndVisiblePreviewSwitchesQuickly() throws {
        var state = TimelinePreview()
        let a = UUID(), b = UUID()
        state.move(to: .hover(a))
        let initial = try #require(state.pending)
        #expect(initial.delay == .seconds(1))
        state.leave(a)
        state.complete(initial)
        #expect(state.visible == nil)

        state.move(to: .focus(b))
        let next = try #require(state.pending)
        #expect(next.delay == .seconds(1))
        state.complete(next)
        #expect(state.displayedID(focus: b, pinned: false) == b)
        state.move(to: .hover(a))
        let swap = try #require(state.pending)
        #expect(swap.delay == .milliseconds(180))
        #expect(state.displayedID(focus: b, pinned: false) == b)
        state.complete(swap)
        #expect(state.displayedID(focus: b, pinned: false) == a)
        state.leave(a)
        let close = try #require(state.pending)
        state.hoverPreview(true)
        state.complete(close)
        #expect(state.displayedID(focus: b, pinned: false) == a)
        state.hoverPreview(false)
        state.complete(try #require(state.pending))
        #expect(state.visible == nil)
    }

    @Test func pinOverridesVisibleHoverAndCancelsPendingChanges() throws {
        var state = TimelinePreview()
        let a = UUID(), b = UUID()
        state.move(to: .hover(b))
        state.complete(try #require(state.pending))
        #expect(state.displayedID(focus: a, pinned: false) == b)
        #expect(state.displayedID(focus: a, pinned: true) == a)
        state.leave(b)
        let stale = try #require(state.pending)
        state.cancelAutomatic()
        state.complete(stale)
        #expect(state.pending == nil)
        #expect(state.displayedID(focus: b, pinned: true) == b)
        #expect(state.displayedID(focus: b, pinned: false) == nil)
    }

    @Test func focusUpdatesCannotLeaveOldContentAfterGroupChanges() throws {
        var state = TimelinePreview()
        let a = UUID(), b = UUID()
        state.move(to: .focus(a))
        let request = try #require(state.pending)
        state.focusChanged(to: b)
        state.complete(request)
        #expect(state.visible == nil)
        state.complete(try #require(state.pending))
        #expect(state.visible == .focus(b))
        state.focusChanged(to: nil)
        #expect(state.displayedID(focus: nil, pinned: false) == nil)
    }

    @Test func keyboardTakesOverFromHoverAndCancellationStopsDwell() throws {
        var state = TimelinePreview()
        let a = UUID(), b = UUID()
        state.move(to: .hover(a))
        state.move(to: .focus(b))
        state.leave(a)
        let request = try #require(state.pending)
        #expect(request.target == .focus(b))
        state.cancelAutomatic()
        state.complete(request)
        #expect(state.visible == nil)
    }
}
