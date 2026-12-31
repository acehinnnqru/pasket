import Foundation
import Testing
@testable import PasketCore

@MainActor
struct UpdateSessionTests {
    @Test func releaseNotesKeepTextAndUseShortHTTPSLinks() throws {
        var offer = UpdateSession.Offer(version: "1.5.2", stage: .download)
        offer.notes = "Pasket 1.5.2"
        #expect(offer.formattedNotes == nil)
        let pull = "https://github.com/acehinnnqru/pasket/pull/23"
        let changes = "https://github.com/acehinnnqru/pasket/compare/v1.5.1...v1.5.2"
        offer.notes = """
        ## What's Changed
        * Search & <better> previews in \(pull)

        **Full Changelog**: \(changes)
        [Local](file:///tmp/link) ![Image](https://example.com/image)
        """
        let notes = try #require(offer.formattedNotes)
        #expect(String(notes.characters) == "•  Search & <better> previews in\u{00A0}#23\n\nFull Changelog\nLocal Image")
        #expect(notes.runs.compactMap { $0.link?.absoluteString } == [pull, changes])
        #expect(notes.runs.allSatisfy { $0.imageURL == nil })
    }

    @Test func manualCheckCanBeCancelledOnlyOnce() {
        let session = UpdateSession()
        var events: [UpdateSession.Presentation] = []
        var cancellations = 0
        session.onPresentation = { events.append($0) }
        session.present(.checking { cancellations += 1 }, focused: true)
        session.close()
        session.close()
        #expect(cancellations == 1)
        #expect(events == [.focus, .hide])
    }

    @Test func scheduledOfferDoesNotStealFocusAndClearsReminderAfterReply() {
        let session = UpdateSession()
        var events: [UpdateSession.Presentation] = []
        var choices: [UpdateSession.Choice] = []
        session.onPresentation = { events.append($0) }
        let offer = UpdateSession.Offer(version: "1.2.3-beta.2", stage: .downloaded)
        session.present(.available(offer) { choices.append($0) })
        #expect(events == [.background])
        #expect(session.version == offer.version)
        session.close()
        session.choose(.install)
        #expect(choices == [.dismiss])
        #expect(session.version == nil)
        session.present(.available(offer) { choices.append($0) })
        session.choose(.skip)
        #expect(choices == [.dismiss, .skip])
        #expect(session.version == nil)
    }

    @Test func restrictedChoicesAndLateNotes() {
        let session = UpdateSession()
        var choices: [UpdateSession.Choice] = []
        let notice = UpdateSession.Offer(version: "1.2.4", stage: .information(nil), critical: true)
        session.present(.available(notice) { choices.append($0) })
        session.choose(.install)
        session.choose(.skip)
        #expect(choices.isEmpty)
        session.updateNotes("Important")
        session.updateNotes(nil)
        guard case .available(let offer, _) = session.step else { Issue.record("Missing offer"); return }
        #expect(offer.notes == "Important")
        session.close()
        session.updateNotes("Too late")
        #expect(session.step == nil)
        #expect(choices == [.dismiss])
    }

    @Test func installingCanAdvanceSynchronouslyAndDownloadCanBeCancelled() {
        let session = UpdateSession()
        var cancellations = 0
        var choices: [UpdateSession.Choice] = []
        session.present(.available(.init(version: "1.3.0", stage: .download)) { choice in
            choices.append(choice)
            session.present(.downloading { cancellations += 1 })
        })
        session.choose(.install)
        session.choose(.install)
        session.updateDownload(received: 50)
        #expect(session.fraction == nil)
        session.updateDownload(expected: 100)
        #expect(session.fraction == 0.5)
        session.updateDownload(expected: 0)
        #expect(session.fraction == nil)
        session.updateDownload(expected: 100, received: 60)
        #expect(session.received == 110)
        #expect(session.fraction == nil)
        session.close()
        session.close()
        #expect(choices == [.install])
        #expect(cancellations == 1)
    }

    @Test func extractionReplacesCancellationAndPromptsAgainAfterHiding() {
        let session = UpdateSession()
        var events: [UpdateSession.Presentation] = []
        var choices: [UpdateSession.Choice] = []
        session.onPresentation = { events.append($0) }
        session.present(.downloading { Issue.record("Expired cancellation") })
        session.present(.extracting)
        session.updateExtraction(1.1)
        session.updateDownload(expected: 10, received: 1)
        #expect(session.fraction == 1)
        session.close()
        session.updateExtraction(0.75)
        #expect(session.fraction == 0.75)
        session.present(.ready { choices.append($0) })
        #expect(events == [.hide, .background])
        session.close()
        #expect(choices == [.dismiss])
        session.present(.ready { choices.append($0) })
        session.choose(.install)
        #expect(choices == [.dismiss, .install])
        guard case .installing = session.step else { Issue.record("Missing relaunch state"); return }
        session.reset()
        #expect(session.step == nil)
    }

    @Test func completionAndAbortedSessionsReleasePendingReplies() {
        let session = UpdateSession()
        var permissions: [Bool] = []
        var acknowledgements = 0
        session.present(.permission { permissions.append($0) })
        session.close()
        session.present(.permission { permissions.append($0) })
        session.allowChecks()
        #expect(permissions == [false, true])
        session.present(.checking { Issue.record("Check was superseded") })
        session.present(.message(title: "Done", detail: "Version 1", acknowledge: { acknowledgements += 1 }))
        session.close()
        session.close()
        #expect(acknowledgements == 1)
        session.present(.ready { _ in Issue.record("Sparkle ended the session") })
        session.reset()
        session.close()
    }

    @Test func resumeAndCancelPreparedInstallation() {
        let session = UpdateSession()
        var choices: [UpdateSession.Choice] = []
        let staged = UpdateSession.Offer(version: "1.5.2", stage: .installing)
        session.present(.available(staged) { choices.append($0) })
        session.choose(.install)
        guard case .installing = session.step else { Issue.record("Expected an immediate relaunch"); return }
        session.reset()
        session.present(.ready { choices.append($0) })
        session.choose(.skip)
        #expect(choices == [.install, .skip])
        #expect(session.step == nil)
    }
}
