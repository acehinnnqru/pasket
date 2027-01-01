import Foundation
import Testing
@testable import PasketCore

struct AppVersionTests {
    @Test func standardBuildUsesBundleVersion() {
        let version = AppVersion(info: ["CFBundleShortVersionString": "1.2.3", "CFBundleVersion": "42"])
        #expect(version.displayString == "1.2.3 (42)")
    }

    @Test(arguments: ["1.2.3", "1.2.3-test.1", "1.2.3-alpha.1", "1.2.3-beta.2", "1.2.3-rc.3"])
    func directBuildPreservesReleaseLabel(release: String) {
        let version = AppVersion(info: [
            "PasketRelease": release, "CFBundleShortVersionString": "1.2.3", "CFBundleVersion": "42"
        ])
        #expect(version.release == release)
        #expect(version.displayString == release)
        #expect(version.displayedBuild.isEmpty)
    }

    @Test func publicationDatesFollowTheInstalledReleaseAcrossUpdates() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let info = ["PasketRelease": "1.2.3-beta.1", "CFBundleVersion": "42"]
        let installed = AppVersion(info: info, defaults: defaults)
        let beta = Date(timeIntervalSince1970: 1_700_000_000)
        let stable = beta.addingTimeInterval(86_400)
        installed.recordPublicationDates([("1.2.3", "43", stable)])
        #expect(installed.publishedAt == nil)
        installed.recordPublicationDates([("1.2.3-beta.1", "42", beta)])
        #expect(installed.displayString == "1.2.3-beta.1 · \(beta.formatted(date: .abbreviated, time: .omitted))")
        installed.recordPublicationDates([("1.2.3", "43", stable)])
        #expect(AppVersion(info: info, defaults: defaults).publishedAt == beta)
        let updated = AppVersion(info: ["PasketRelease": "1.2.3", "CFBundleVersion": "43"], defaults: defaults)
        #expect(updated.publishedAt == stable)
        let other = AppVersion(info: ["PasketRelease": "1.2.3", "CFBundleVersion": "42"], defaults: defaults)
        #expect(other.publishedAt == nil)
        let store = AppVersion(info: ["CFBundleShortVersionString": "1.2.3", "CFBundleVersion": "43"], defaults: defaults)
        #expect(store.displayString == "1.2.3 (43)")
    }

    @Test func missingBuildOmitsParentheses() {
        #expect(AppVersion(info: ["CFBundleShortVersionString": "1.2.3"]).displayString == "1.2.3")
    }
}
