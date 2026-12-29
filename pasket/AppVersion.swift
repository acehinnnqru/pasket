import Foundation
import Observation

@MainActor @Observable
final class AppVersion {
    static let current = AppVersion(info: Bundle.main.infoDictionary ?? [:])

    let release: String
    let displayedBuild: String
    private(set) var publishedAt: Date?

    private static let datesKey = "githubReleaseDates"
    private let defaults: UserDefaults
    private let releaseKey: String?

    init(info: [String: Any], defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let build = info["CFBundleVersion"] as? String ?? ""
        if let label = info["PasketRelease"] as? String {
            // GitHub tags include the prerelease suffix and uniquely identify a release.
            release = label
            displayedBuild = ""
            let key = "\(label):\(build)"
            releaseKey = key
            publishedAt = defaults.dictionary(forKey: Self.datesKey)?[key] as? Date
        } else {
            // TestFlight uses the same numeric version across prereleases.
            release = info["CFBundleShortVersionString"] as? String ?? "Unknown"
            displayedBuild = build
            releaseKey = nil
        }
    }

    var displayString: String {
        if let publishedAt {
            return "\(release) · \(publishedAt.formatted(date: .abbreviated, time: .omitted))"
        }
        return displayedBuild.isEmpty ? release : "\(release) (\(displayedBuild))"
    }

    // Keep the installed release and the update candidates so their dates survive an upgrade.
    func recordPublicationDates(_ entries: [(release: String, build: String, date: Date)]) {
        guard let releaseKey, !entries.isEmpty else { return }
        var dates: [String: Date] = [:]
        dates[releaseKey] = publishedAt
        for entry in entries {
            dates["\(entry.release):\(entry.build)"] = entry.date
        }
        defaults.set(dates, forKey: Self.datesKey)
        publishedAt = dates[releaseKey]
    }
}
