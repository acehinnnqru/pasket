import Foundation
import Observation
import Testing
@testable import PasketCore

struct TimelinePreviewTests {
    @Test func openingAndReopeningStartAFreshDwellOnTheSameItem() throws {
        let state = TimelinePreview()
        let first = UUID()
        state.beginPresentation(focus: first, loading: false)
        let original = try #require(state.pending)
        #expect(original.target == .focus(first))
        #expect(original.delay == .milliseconds(350))
        state.focusChanged(to: first)
        #expect(state.pending == original)

        state.beginPresentation(focus: first, loading: false)
        state.complete(original)
        #expect(state.visible == nil)
        state.complete(try #require(state.pending))
        #expect(state.visible == .focus(first))

        state.beginPresentation(focus: first, loading: false)
        #expect(state.visible == nil)
        #expect(state.pending?.delay == .milliseconds(350))
    }

    @Test func openingWaitsForTheInitialResultsOnly() throws {
        let state = TimelinePreview()
        let previous = UUID(), first = UUID()
        for focus in [nil, previous] {
            state.beginPresentation(focus: focus, loading: true)
            #expect(state.pending == nil)
            state.resultsLoaded(focus: first)
            let request = try #require(state.pending)
            #expect(request.target == .focus(first))
            #expect(request.delay == .milliseconds(350))
            state.resultsLoaded(focus: previous)
            #expect(state.pending == request)
        }
    }

    @Test func emptyOrCancelledOpeningDoesNotPreviewLaterResults() {
        let state = TimelinePreview()
        state.beginPresentation(focus: nil, loading: true)
        state.resultsLoaded(focus: nil)
        state.resultsLoaded(focus: UUID())
        #expect(state.pending == nil)

        state.beginPresentation(focus: nil, loading: true)
        state.cancelAutomatic()
        state.resultsLoaded(focus: UUID())
        #expect(state.pending == nil)
    }

    @Test func movingAcrossRowsDoesNotInvalidateTheDisplayedPreviewDuringDwell() {
        let state = TimelinePreview()
        let first = UUID(), next = UUID()
        withObservationTracking {
            _ = state.displayedID(focus: first, pinned: false)
        } onChange: {
            Issue.record("Pending hover changes invalidated the displayed preview")
        }
        state.move(to: .hover(first))
        state.leave(first)
        state.move(to: .hover(next))
        #expect(state.pending?.target == .hover(next))
        #expect(state.visible == nil)
    }

    @Test func savedPinFollowsFocusAcrossPresentationsUntilToggledOff() throws {
        let name = "TimelinePreviewTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let preferences = AppearancePreferences(defaults: defaults)
        preferences.keepTimelinePreviewOpen.toggle()
        let reopened = AppearancePreferences(defaults: defaults)
        let state = TimelinePreview()
        let a = UUID(), b = UUID()
        #expect(state.displayedID(focus: nil, pinned: reopened.keepTimelinePreviewOpen) == nil)
        #expect(state.displayedID(focus: a, pinned: reopened.keepTimelinePreviewOpen) == a)
        #expect(state.displayedID(focus: b, pinned: reopened.keepTimelinePreviewOpen) == b)
        reopened.keepTimelinePreviewOpen.toggle()
        #expect(!AppearancePreferences(defaults: defaults).keepTimelinePreviewOpen)
        #expect(state.displayedID(focus: b, pinned: reopened.keepTimelinePreviewOpen) == nil)
        state.move(to: .hover(a))
        #expect(state.pending?.delay == .milliseconds(500))
    }

    @Test func dwellCancelsAndVisiblePreviewSwitchesQuickly() throws {
        let state = TimelinePreview()
        let a = UUID(), b = UUID()
        state.move(to: .hover(a))
        let initial = try #require(state.pending)
        #expect(initial.delay == .milliseconds(500))
        state.leave(a)
        state.complete(initial)
        #expect(state.visible == nil)

        state.move(to: .focus(b))
        let next = try #require(state.pending)
        #expect(next.delay == .milliseconds(350))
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
        #expect(close.delay == .milliseconds(180))
        state.hoverPreview(true)
        state.complete(close)
        #expect(state.displayedID(focus: b, pinned: false) == a)
        state.hoverPreview(false)
        state.complete(try #require(state.pending))
        #expect(state.visible == nil)
    }

    @Test func focusReplacesHoverWithAShorterDwellUntilPreviewIsVisible() throws {
        let state = TimelinePreview()
        let a = UUID(), b = UUID()
        state.move(to: .hover(a))
        let hover = try #require(state.pending)
        state.move(to: .focus(a))
        let focus = try #require(state.pending)
        #expect(focus.delay == .milliseconds(350))
        state.complete(hover)
        #expect(state.visible == nil)
        state.complete(focus)
        state.move(to: .focus(b))
        #expect(state.pending?.delay == .milliseconds(180))
    }

    @Test func reentryDuringDismissalKeepsThePreviewAndIgnoresLateCompletion() throws {
        let state = TimelinePreview()
        let a = UUID(), b = UUID()
        state.move(to: .hover(a))
        state.complete(try #require(state.pending))
        state.leave(a)
        let exit = try #require(state.pending)
        state.hoverPreview(false)
        state.leave(a)
        #expect(state.pending == exit)

        state.move(to: .hover(a))
        state.complete(exit)
        #expect(state.visible == .hover(a))
        #expect(state.pending == nil)

        state.leave(a)
        let nextExit = try #require(state.pending)
        state.move(to: .hover(b))
        state.complete(nextExit)
        #expect(state.visible == .hover(a))
        #expect(state.pending?.delay == .milliseconds(180))
        state.complete(try #require(state.pending))
        #expect(state.visible == .hover(b))
    }

    @Test func crossingToThePreviewDuringARowChangeCancelsDismissal() throws {
        let state = TimelinePreview()
        let a = UUID(), b = UUID()
        state.move(to: .focus(a))
        state.complete(try #require(state.pending))
        state.move(to: .hover(b))
        state.leave(b)
        let exit = try #require(state.pending)
        state.hoverPreview(true)
        state.complete(exit)
        #expect(state.visible == .focus(a))
        #expect(state.pending == nil)
    }

    @Test func pinOverridesVisibleHoverAndCancelsPendingChanges() throws {
        let state = TimelinePreview()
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
        let state = TimelinePreview()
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
        let state = TimelinePreview()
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
