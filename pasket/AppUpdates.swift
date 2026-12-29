#if PASKET_DIRECT || SWIFT_PACKAGE
import Foundation

/// The first direct install selects a channel. Installing a stable update must
/// not silently unsubscribe someone who was following the beta channel.
struct UpdateChannel {
    private static let key = "includeBetaUpdates"
    private let defaults: UserDefaults
    private(set) var includesBeta: Bool

    init(defaults: UserDefaults = .standard, release: String) {
        self.defaults = defaults
        if let saved = defaults.object(forKey: Self.key) as? Bool {
            includesBeta = saved
        } else {
            includesBeta = release.contains("-beta.") || release.contains("-rc.")
            defaults.set(includesBeta, forKey: Self.key)
        }
    }

    // Sparkle always includes the untagged stable channel.
    var allowedChannels: Set<String> { includesBeta ? ["beta"] : [] }

    mutating func setIncludesBeta(_ enabled: Bool) {
        includesBeta = enabled
        defaults.set(enabled, forKey: Self.key)
    }
}
#endif

#if PASKET_DIRECT
import Combine
import Sparkle

@MainActor
final class AppUpdates: NSObject, ObservableObject, SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
    static let shared = AppUpdates()
    private lazy var controller = SPUStandardUpdaterController(
        startingUpdater: false, updaterDelegate: self, userDriverDelegate: self
    )
    private var updater: SPUUpdater { controller.updater }
    @Published private(set) var channel: UpdateChannel
    @Published private(set) var checksAutomatically = false
    @Published private(set) var installsAutomatically = false
    @Published private(set) var canCheck = false
    @Published private(set) var sessionInProgress = false
    @Published private(set) var availableVersion: String?

    private override init() {
        channel = UpdateChannel(release: AppVersion.current.release)
        super.init()
    }

    func start() {
        controller.startUpdater()
        // Sparkle also changes these preferences from its own dialogs.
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

    func setIncludesBeta(_ enabled: Bool) {
        guard !sessionInProgress, channel.includesBeta != enabled else { return }
        channel.setIncludesBeta(enabled)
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

    // A scheduled alert may open behind other windows for a menu bar app.
    // Keep a visible reminder in the menu until the update session ends.
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState
    ) {
        availableVersion = update.displayVersionString
    }

    func standardUserDriverWillFinishUpdateSession() {
        availableVersion = nil
    }
}
#endif
