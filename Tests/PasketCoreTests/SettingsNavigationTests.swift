import Testing
@testable import PasketCore

@MainActor
struct SettingsNavigationTests {
    @Test func eachSettingHasOneHome() {
        var navigation = SettingsNavigation()
        #expect(navigation.category == .general)
        #expect(navigation.query == nil)
        let items = SettingsCategory.allCases.flatMap { category in
            navigation.select(category)
            return navigation.results().items
        }
        #expect(items == SettingsItem.allCases)
    }

    @Test(arguments: ["image", "IMAGE", "图片", "图像"])
    func scopedResultsKeepGlobalCountsAndRestoreTheOriginalPage(_ query: String) {
        var navigation = SettingsNavigation()
        navigation.select(.privacy)
        navigation.search(query)
        let results = navigation.results()
        #expect(results.items == [.folder, .images, .ocr, .index])
        #expect(results.selected == nil)
        #expect(results.counts == [.general: 1, .history: 3])
        #expect(results.showsLimits)
        navigation.select(.general)
        let scoped = navigation.results()
        #expect(scoped.items == [.folder])
        #expect(scoped.total == 4)
        #expect(!scoped.showsLimits)
        navigation.select(nil)
        #expect(navigation.results().items == results.items)
        navigation.select(.history)
        navigation.search(nil)
        #expect(navigation.results().selected == .privacy)
        #expect(navigation.query == nil)
    }

    @Test func changingTermsResetsTheScopeAndClearingLeavesTheFieldExpanded() {
        var navigation = SettingsNavigation()
        navigation.select(.appearance)
        navigation.search("history")
        navigation.select(.history)
        navigation.search("  密码   Mask ")
        #expect(navigation.scope == nil)
        #expect(navigation.results().items == [.mask])
        navigation.search("no-such-setting")
        #expect(navigation.results().total == 0)
        #expect(navigation.results().sections.isEmpty)
        navigation.search("   ")
        #expect(!navigation.isSearching)
        #expect(navigation.results().selected == .appearance)
        navigation.search("")
        #expect(navigation.query == "")
    }

    @Test func acceptsAliasesAndMatchesAcrossSectionAndRowNames() {
        var navigation = SettingsNavigation()
        navigation.search("OCR")
        #expect(navigation.results().items == [.ocr, .index])
        navigation.search("shortcuts KEYMAPS")
        #expect(navigation.results().items == [.vim])
        navigation.search("history 图片 存储")
        #expect(navigation.results().items == [.images])
        navigation.search("密码")
        #expect(navigation.results().items == [.mask, .skip])
        navigation.search("登录")
        #expect(navigation.results().items == [.login])
    }

    @Test(arguments: ["Text Separator", "Paste Together", "blank line", "分隔符", "合并粘贴", "换行"])
    func pasteSeparatorIsSearchableInGeneral(_ query: String) {
        var navigation = SettingsNavigation()
        navigation.search(query)
        let results = navigation.results()
        #expect(results.items == [.textSeparator])
        #expect(results.counts == [.general: 1])
        #expect(results.sections.first?.id == .panel)
    }

    @Test func historySourceOptionsAreSearchableInAppearance() {
        var navigation = SettingsNavigation()
        navigation.search("history source icon")
        #expect(navigation.results().items == [.sourceApp, .sourceDevice])
        #expect(navigation.results().counts == [.appearance: 2])
        navigation.search("应用 图标")
        #expect(navigation.results().items == [.sourceApp])
        navigation.search("设备 云朵")
        #expect(navigation.results().items == [.sourceDevice])
    }

    @Test(arguments: ["iCloud", "sync", "设备名", "同步", "Handoff", "device name", "Studio", "Apple Account"])
    func syncControlsAreSearchableInGeneral(_ query: String) {
        var navigation = SettingsNavigation()
        navigation.select(.privacy)
        navigation.search(query)
        let results = navigation.results(deviceName: "Studio")
        #expect(results.items == [.sync])
        #expect(results.counts == [.general: 1])
        navigation.search(nil)
        #expect(navigation.results().selected == .privacy)
    }

    @Test func configuredAppAndFolderNamesParticipateInLiveResults() {
        let app = ClipboardCaptureFilters.Application(name: "Atlas", bundleIdentifier: "org.example.atlas")
        var navigation = SettingsNavigation()
        navigation.search("org.example")
        #expect(navigation.results(excludedApps: [app]).items == [.excludedApps])
        navigation.search("atlas")
        navigation.select(.privacy)
        #expect(navigation.results(excludedApps: [app], folderName: "Atlas").items == [.excludedApps])
        let removed = navigation.results(excludedApps: [], folderName: "Atlas")
        #expect(removed.items == [.folder])
        #expect(removed.selected == nil)
    }
}
