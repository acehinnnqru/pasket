import Foundation
import Testing
@testable import PasketCore

struct UpdateChannelTests {
    @Test(arguments: ["1.2.3", "1.2.3-test.1", "1.2.3-alpha.1", "1.2.3-beta.1", "1.2.3-rc.1"])
    func firstInstallAndChannelChanges(release: String) throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        var channel = UpdateChannel(defaults: defaults, release: release)
        let preview = ["1.2.3-test.1", "1.2.3-beta.1", "1.2.3-rc.1"].contains(release)
        #expect(channel.allowedChannels == (preview ? ["test"] : []))
        #expect(UpdateChannel(defaults: defaults, release: "1.2.3").includesTestUpdates == preview)
        channel.setIncludesTestUpdates(true)
        #expect(UpdateChannel(defaults: defaults, release: "1.3.0").allowedChannels == ["test"])
        channel.setIncludesTestUpdates(false)
        #expect(UpdateChannel(defaults: defaults, release: "1.4.0-test.2").allowedChannels.isEmpty)
    }

    @Test(arguments: [true, false])
    func savedBetaChoiceMigratesOnlyOnce(_ optedIn: Bool) throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(optedIn, forKey: "includeBetaUpdates")
        let release = optedIn ? "1.2.3" : "1.2.3-test.1"
        var channel = UpdateChannel(defaults: defaults, release: release)
        #expect(channel.includesTestUpdates == optedIn)
        channel.setIncludesTestUpdates(!optedIn)
        #expect(UpdateChannel(defaults: defaults, release: release).includesTestUpdates == !optedIn)
    }
}
