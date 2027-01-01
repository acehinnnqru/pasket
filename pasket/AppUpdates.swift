#if PASKET_DIRECT || SWIFT_PACKAGE
import Foundation

/// Only the first direct install picks a default. Stable updates keep the user's choice.
struct UpdateChannel {
    private static let key = "includeTestUpdates"
    private let defaults: UserDefaults
    private(set) var includesTestUpdates: Bool

    init(defaults: UserDefaults = .standard, release: String) {
        self.defaults = defaults
        if let saved = defaults.object(forKey: Self.key) as? Bool {
            includesTestUpdates = saved
        } else {
            // Carry forward both opt-ins and opt-outs from the former beta channel.
            includesTestUpdates = defaults.object(forKey: "includeBetaUpdates") as? Bool
                ?? (release.contains("-test.") || release.contains("-beta.") || release.contains("-rc."))
            defaults.set(includesTestUpdates, forKey: Self.key)
        }
    }

    // Sparkle always includes the untagged stable channel.
    var allowedChannels: Set<String> { includesTestUpdates ? ["test"] : [] }

    mutating func setIncludesTestUpdates(_ enabled: Bool) {
        includesTestUpdates = enabled
        defaults.set(enabled, forKey: Self.key)
    }
}
#endif

#if PASKET_DIRECT
import Combine
import Sparkle

@MainActor
final class AppUpdates: NSObject, ObservableObject, SPUUpdaterDelegate {
    static let shared = AppUpdates()
    let session = UpdateSession()
    private lazy var updater = SPUUpdater(
        hostBundle: .main, applicationBundle: .main, userDriver: session, delegate: self
    )
    @Published private(set) var channel: UpdateChannel
    @Published private(set) var checksAutomatically = false
    @Published private(set) var installsAutomatically = false
    @Published private(set) var canCheck = false
    @Published private(set) var sessionInProgress = false
    var availableVersion: String? { session.version }

    private override init() {
        channel = UpdateChannel(release: AppVersion.current.release)
        super.init()
    }

    func start(onPresentation: @escaping (UpdateSession.Presentation) -> Void) {
        session.onPresentation = onPresentation
        do {
            try updater.start()
        } catch {
            session.present(.message(title: "Couldn’t start the updater", detail: error.localizedDescription,
                                     acknowledge: {}))
            return
        }
        updater.publisher(for: \.automaticallyChecksForUpdates).assign(to: &$checksAutomatically)
        updater.publisher(for: \.automaticallyDownloadsUpdates).assign(to: &$installsAutomatically)
        updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
        updater.publisher(for: \.sessionInProgress).assign(to: &$sessionInProgress)
    }

    func setChecksAutomatically(_ enabled: Bool) {
        if !enabled { updater.automaticallyDownloadsUpdates = false }
        updater.automaticallyChecksForUpdates = enabled
    }

    func setInstallsAutomatically(_ enabled: Bool) {
        guard updater.allowsAutomaticUpdates else { return }
        updater.automaticallyDownloadsUpdates = enabled
    }

    func setIncludesTestUpdates(_ enabled: Bool) {
        guard !sessionInProgress, channel.includesTestUpdates != enabled else { return }
        channel.setIncludesTestUpdates(enabled)
        updater.resetUpdateCycle()
    }

    func allowedChannels(for updater: SPUUpdater) -> Set<String> {
        channel.allowedChannels
    }

    func updater(_ updater: SPUUpdater, didFinishLoading appcast: SUAppcast) {
        guard appcast.signingValidationStatus == .succeeded else { return }
        AppVersion.current.recordPublicationDates(appcast.items.compactMap { item in
            guard let date = item.date else { return nil }
            return (item.displayVersionString, item.versionString, date)
        })
    }

    func checkForUpdates() {
        guard updater.canCheckForUpdates else { return }
        updater.checkForUpdates()
    }
}

extension UpdateSession: SPUUserDriver {
    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        present(.permission { allowed in
            reply(SUUpdatePermissionResponse(automaticUpdateChecks: allowed, sendSystemProfile: false))
        })
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        present(.checking(cancel: cancellation), focused: true)
    }

    func showUpdateFound(with item: SUAppcastItem, state: SPUUserUpdateState,
                         reply: @escaping (SPUUserUpdateChoice) -> Void) {
        let stage: Offer.Stage
        if item.isInformationOnlyUpdate {
            let link = item.infoURL
            stage = .information(link?.scheme?.lowercased() == "https" ? link : nil)
        } else {
            switch state.stage {
            case .downloaded: stage = .downloaded
            case .installing: stage = .installing
            default: stage = .download
            }
        }
        let offer = Offer(version: item.displayVersionString, stage: stage, date: item.date,
                          size: item.contentLength, notes: item.itemDescription,
                          critical: item.isCriticalUpdate, major: item.isMajorUpgrade)
        // A manual check already brought its progress window forward. The user
        // may have switched back to another app while waiting for the feed.
        present(.available(offer) { reply($0.sparkleChoice) }, focused: state.userInitiated && step == nil)
    }

    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {
        // The signed feed embeds Markdown. Accept only text for linked notes too.
        let isText = ["text/plain", "text/markdown"].contains(downloadData.mimeType?.lowercased() ?? "")
        updateNotes(isText ? String(data: downloadData.data, encoding: .utf8) : nil)
    }

    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) {
        updateNotes(nil)
    }

    func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {
        let error = error as NSError
        let reason = error.userInfo[SPUNoUpdateFoundReasonKey] as? NSNumber
        if reason?.int32Value == SPUNoUpdateFoundReason.onLatestVersion.rawValue {
            present(.message(title: "Pasket is up to date", detail: "Version \(AppVersion.current.release)",
                             acknowledge: acknowledgement))
        } else {
            let detail = error.localizedRecoverySuggestion ?? error.localizedDescription
            present(.message(title: "No update available", detail: detail, acknowledge: acknowledgement))
        }
    }

    func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
        let error = error as NSError
        let detail = [error.localizedDescription, error.localizedRecoverySuggestion].compactMap { $0 }.joined(separator: " ")
        present(.message(title: "Update failed", detail: detail, acknowledge: acknowledgement))
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        present(.downloading(cancel: cancellation))
    }

    func showDownloadDidReceiveExpectedContentLength(_ length: UInt64) {
        updateDownload(expected: length)
    }

    func showDownloadDidReceiveData(ofLength length: UInt64) {
        updateDownload(received: length)
    }

    func showDownloadDidStartExtractingUpdate() {
        present(.extracting)
    }

    func showExtractionReceivedProgress(_ progress: Double) {
        updateExtraction(progress)
    }

    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        present(.ready { reply($0.sparkleChoice) })
    }

    func showInstallingUpdate(withApplicationTerminated terminated: Bool,
                              retryTerminatingApplication: @escaping () -> Void) {
        present(.installing(retryQuit: terminated ? nil : retryTerminatingApplication))
    }

    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        // Pasket updates itself. The old bundle can no longer be used to present UI.
        reset()
        acknowledgement()
    }

    func dismissUpdateInstallation() {
        reset()
    }

    func showUpdateInFocus() {
        if step != nil { onPresentation?(.focus) }
    }
}

private extension UpdateSession.Choice {
    var sparkleChoice: SPUUserUpdateChoice {
        switch self {
        case .install: .install
        case .dismiss: .dismiss
        case .skip: .skip
        }
    }
}
#endif
