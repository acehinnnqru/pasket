import Foundation
import Testing
@testable import PasketCore

@Suite @MainActor
struct AppearancePreferencesTests {
    @Test func historySourceStylesDefaultToNamesAndPersistIndependently() throws {
        let suite = "PasketAppearanceTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let preferences = AppearancePreferences(defaults: defaults)
        #expect(preferences.sourceAppStyle == .name)
        #expect(preferences.sourceDeviceStyle == .name)
        preferences.sourceAppStyle = .icon
        let reopened = AppearancePreferences(defaults: defaults)
        #expect(reopened.sourceAppStyle == .icon)
        #expect(reopened.sourceDeviceStyle == .name)
        reopened.sourceDeviceStyle = .icon
        defaults.set("unknown", forKey: "historySourceAppStyle")
        let restored = AppearancePreferences(defaults: defaults)
        #expect(restored.sourceAppStyle == .name)
        #expect(restored.sourceDeviceStyle == .icon)
    }

    @Test func historySourceTextKeepsOnlyTheNamesRequestedForDisplay() {
        let app = ClipboardSource(name: "Notes · Beta")
        let remote = HistorySourceLabel(app: app, device: .init(name: "Work · Mac", colorIndex: 0))
        #expect(remote.fullName == "Notes · Beta · Work · Mac")
        #expect(remote.visibleText(appStyle: .name, deviceStyle: .name) == remote.fullName)
        #expect(remote.visibleText(appStyle: .icon, deviceStyle: .name) == "Work · Mac")
        #expect(remote.visibleText(appStyle: .name, deviceStyle: .icon) == app.name)
        #expect(remote.visibleText(appStyle: .icon, deviceStyle: .icon) == nil)

        let local = HistorySourceLabel(app: app)
        #expect(local.fullName == app.name)
        for style in HistorySourceStyle.allCases {
            #expect(local.visibleText(appStyle: .name, deviceStyle: style) == app.name)
            #expect(local.visibleText(appStyle: .icon, deviceStyle: style) == nil)
        }
    }

    @Test func motionFollowsSystemUnlessAlwaysReduced() {
        #expect(!MotionOption.system.reducesMotion(system: false))
        #expect(MotionOption.system.reducesMotion(system: true))
        #expect(MotionOption.reduced.reducesMotion(system: false))
        #expect(MotionOption.reduced.reducesMotion(system: true))
    }

    @Test func motionPersistsIndependentlyOfSurfaceStyle() throws {
        let suite = "PasketAppearanceTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(AppearancePreferences(defaults: defaults).motion == .system)
        defaults.set("unknown", forKey: "motion")
        let preferences = AppearancePreferences(defaults: defaults)
        #expect(preferences.motion == .system)
        preferences.selectMotion(.reduced)
        preferences.select(.classic)
        let reopened = AppearancePreferences(defaults: defaults)
        #expect(reopened.motion == .reduced)
        reopened.selectMotion(.system)
        #expect(AppearancePreferences(defaults: defaults).motion == .system)
        #expect(AppearancePreferences(defaults: defaults).appearance == .classic)
    }

    @Test func newAndUnrecognizedPreferencesUseLiquidGlass() throws {
        let suite = "PasketAppearanceTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(AppearancePreferences(defaults: defaults).appearance == .liquidGlass)
        defaults.set("removed-appearance", forKey: "appearance")
        #expect(AppearancePreferences(defaults: defaults).appearance == .liquidGlass)
    }

    @Test func selectionsSurviveRelaunchIndependentlyOfAccentAndDockIcon() throws {
        let suite = "PasketAppearanceTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let preferences = AppearancePreferences(defaults: defaults)
        let accentColor = AccentColorPreferences(defaults: defaults)
        let dockIcon = DockIconPreferences(defaults: defaults)
        accentColor.select(.purple)
        dockIcon.select(.mint)

        for appearance in AppearanceOption.allCases.reversed() {
            preferences.select(appearance)
            #expect(preferences.appearance == appearance)
            #expect(AppearancePreferences(defaults: defaults).appearance == appearance)
            #expect(AccentColorPreferences(defaults: defaults).color == .purple)
            #expect(DockIconPreferences(defaults: defaults).color == .mint)
        }

        accentColor.select(.system)
        dockIcon.select(.blue)
        #expect(AppearancePreferences(defaults: defaults).appearance == .liquidGlass)
    }
}
