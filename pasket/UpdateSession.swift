#if PASKET_DIRECT || SWIFT_PACKAGE
import Foundation
import Observation

/// A single update window follows the current Sparkle request. Keep the reply
/// with its step so a cancellation cannot outlive the operation it cancels.
@MainActor @Observable
final class UpdateSession: NSObject {
    enum Presentation { case focus, background, hide }
    enum Choice { case install, dismiss, skip }

    struct Offer {
        enum Stage: Equatable { case download, downloaded, installing, information(URL?) }

        let version: String
        let stage: Stage
        var date: Date?
        var size: UInt64 = 0
        var notes: String?
        var critical = false
        var major = false

        var canInstall: Bool {
            if case .information = stage { return false }
            return true
        }

        // The feed embeds GitHub's Markdown in the update description.
        // Preserve line breaks and shorten only links to this repository.
        var formattedNotes: AttributedString? {
            guard let notes = notes?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !notes.isEmpty, notes != "Pasket \(version)" else { return nil }
            let body = notes
                .replacingOccurrences(of: #"^## What['’]s Changed(?:\s*\n|$)"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"(?m)^#{1,6} +(.+)$"#, with: "**$1**", options: .regularExpression)
                .replacingOccurrences(of: #"(?m)^[*-] +"#, with: "•  ", options: .regularExpression)
                .replacingOccurrences(of: #"(?m) (https://github\.com/acehinnnqru/pasket/pull/(\d+))$"#,
                                      with: "\u{00A0}[#$2]($1)", options: .regularExpression)
                .replacingOccurrences(of: #"(?m)^\*\*Full Changelog\*\*: (https://github\.com/acehinnnqru/pasket/compare/\S+)$"#,
                                      with: "[Full Changelog]($1)", options: .regularExpression)
            guard !body.isEmpty else { return nil }
            var text = (try? AttributedString(markdown: body, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
                ?? AttributedString(body)
            for run in text.runs {
                if run.imageURL != nil { text[run.range].imageURL = nil }
                if let url = run.link, url.scheme?.lowercased() != "https" { text[run.range].link = nil }
            }
            return text
        }
    }

    enum Step {
        case permission(reply: (Bool) -> Void)
        case checking(cancel: () -> Void)
        case available(Offer, reply: (Choice) -> Void)
        case preparing
        case downloading(cancel: () -> Void)
        case extracting
        case ready(reply: (Choice) -> Void)
        case installing(retryQuit: (() -> Void)?)
        case message(title: String, detail: String, acknowledge: () -> Void)
    }

    @ObservationIgnored var onPresentation: ((Presentation) -> Void)?
    private(set) var step: Step?
    private(set) var version: String?
    private(set) var received: UInt64 = 0
    private(set) var expected: UInt64 = 0
    private(set) var fraction: Double?

    func present(_ next: Step, focused: Bool = false) {
        step = next
        fraction = nil
        switch next {
        case .available(let offer, _):
            version = offer.version
        case .downloading:
            received = 0
            expected = 0
            return
        case .preparing, .extracting, .installing:
            // Progress alone should never reopen a window the user hid.
            return
        case .permission, .checking, .message:
            version = nil
        case .ready:
            break
        }
        onPresentation?(focused ? .focus : .background)
    }

    func updateNotes(_ notes: String?) {
        guard case .available(var offer, let reply) = step else { return }
        offer.notes = notes ?? offer.notes ?? "Release notes couldn’t be loaded."
        step = .available(offer, reply: reply)
    }

    func updateDownload(expected length: UInt64? = nil, received chunk: UInt64 = 0) {
        guard case .downloading = step else { return }
        if let length { expected = length }
        received += min(chunk, UInt64.max - received)
        fraction = expected > 0 && received <= expected ? Double(received) / Double(expected) : nil
    }

    func updateExtraction(_ progress: Double) {
        guard case .extracting = step, progress.isFinite else { return }
        fraction = min(1, max(0, progress))
    }

    func allowChecks() {
        guard case .permission(let reply) = step else { return }
        reset()
        reply(true)
    }

    func choose(_ choice: Choice) {
        let respond: (Choice) -> Void
        let relaunch: Bool
        switch step {
        case .available(let offer, let reply):
            guard choice != .install || offer.canInstall, choice != .skip || !offer.critical else { return }
            respond = reply
            relaunch = offer.stage == .installing
        case .ready(let reply):
            respond = reply
            relaunch = true
        default:
            return
        }
        // Sparkle can enter the next step synchronously from the reply.
        if choice == .install {
            present(relaunch ? .installing(retryQuit: nil) : .preparing)
        } else {
            reset()
        }
        respond(choice)
    }

    func close() {
        switch step {
        case .permission(let reply):
            reset()
            reply(false)
        case .checking(let finish), .downloading(let finish), .message(_, _, let finish):
            reset()
            finish()
        case .available, .ready:
            choose(.dismiss)
        case .preparing, .extracting, .installing:
            onPresentation?(.hide)
        case nil:
            break
        }
    }

    func reset() {
        guard step != nil else { return }
        step = nil
        version = nil
        fraction = nil
        onPresentation?(.hide)
    }
}
#endif
