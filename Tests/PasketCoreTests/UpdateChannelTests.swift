import Foundation
import Testing
@testable import PasketCore

struct UpdateChannelTests {
    @Test(arguments: ["1.2.3", "1.2.3-alpha.1", "1.2.3-beta.1", "1.2.3-rc.1"])
    func firstInstallAndChannelChanges(release: String) throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        var channel = UpdateChannel(defaults: defaults, release: release)
        let preview = ["1.2.3-beta.1", "1.2.3-rc.1"].contains(release)
        #expect(channel.allowedChannels == (preview ? ["beta"] : []))
        #expect(UpdateChannel(defaults: defaults, release: "1.2.3").includesBeta == preview)
        channel.setIncludesBeta(true)
        #expect(UpdateChannel(defaults: defaults, release: "1.3.0").allowedChannels == ["beta"])
        channel.setIncludesBeta(false)
        #expect(UpdateChannel(defaults: defaults, release: "1.4.0-beta.2").allowedChannels.isEmpty)
    }
}
