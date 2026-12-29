import Observation
import SwiftUI

enum AppearanceOption: String, CaseIterable, Identifiable {
    case liquidGlass, classic

    var id: String { rawValue }

    var title: String {
        switch self {
        case .liquidGlass: "Liquid Glass"
        case .classic: "Classic"
        }
    }

    var explanation: String {
        switch self {
        case .liquidGlass: "Liquid Glass follows your system appearance and transparency preferences."
        case .classic: "Classic keeps Pasket's frosted surfaces."
        }
    }
}

enum MotionOption: String, CaseIterable {
    case system, reduced

    var title: String {
        switch self {
        case .system: "Follow System"
        case .reduced: "Reduced"
        }
    }

    func explanation(systemReduceMotion: Bool) -> String {
        switch self {
        case .system: systemReduceMotion
            ? "Reduce Motion is on in macOS. Transitions and GIFs are paused."
            : "Reduce Motion is off in macOS. Transitions and GIFs play normally."
        case .reduced: "Skip transitions, keep the collection light steady, and pause animated GIFs."
        }
    }

    func reducesMotion(system: Bool) -> Bool {
        self == .reduced || system
    }
}

@MainActor @Observable
final class AppearancePreferences {
    private(set) var appearance: AppearanceOption
    private(set) var motion: MotionOption
    var defaultHistoryMode: HistoryPanelMode {
        didSet { defaults.set(defaultHistoryMode.rawValue, forKey: Self.modeKey) }
    }
    var fullHistoryView: FullHistoryView {
        didSet { defaults.set(fullHistoryView.rawValue, forKey: Self.fullViewKey) }
    }
    var compactNearCaret: Bool {
        didSet { defaults.set(compactNearCaret, forKey: Self.caretKey) }
    }
    @ObservationIgnored private let defaults: UserDefaults

    private static let storageKey = "appearance"
    private static let modeKey = "defaultHistoryMode"
    private static let fullViewKey = "fullHistoryView"
    private static let caretKey = "compactNearCaret"
    private static let motionKey = "motion"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // Respect explicit choices made with the original three-way layout picker.
        let legacy = defaults.string(forKey: "historyPanelLayout").flatMap(HistoryPanelLayout.init(rawValue:))
        defaultHistoryMode = defaults.string(forKey: Self.modeKey).flatMap(HistoryPanelMode.init(rawValue:))
            ?? (legacy == .compact ? .compact : .full)
        fullHistoryView = defaults.string(forKey: Self.fullViewKey).flatMap(FullHistoryView.init(rawValue:))
            ?? (legacy == .standard ? .list : .timeline)
        compactNearCaret = defaults.object(forKey: Self.caretKey) as? Bool ?? true
        appearance = defaults.string(forKey: Self.storageKey).flatMap(AppearanceOption.init(rawValue:)) ?? .liquidGlass
        motion = defaults.string(forKey: Self.motionKey).flatMap(MotionOption.init(rawValue:)) ?? .system
    }

    func historyLayout(for mode: HistoryPanelMode? = nil) -> HistoryPanelLayout {
        (mode ?? defaultHistoryMode) == .compact ? .compact : fullHistoryView.layout
    }

    func select(_ appearance: AppearanceOption) {
        guard self.appearance != appearance else { return }
        defaults.set(appearance.rawValue, forKey: Self.storageKey)
        self.appearance = appearance
    }

    func selectMotion(_ motion: MotionOption) {
        guard self.motion != motion else { return }
        defaults.set(motion.rawValue, forKey: Self.motionKey)
        self.motion = motion
    }
}

extension EnvironmentValues {
    @Entry var pasketAppearance: AppearanceOption = .liquidGlass
    @Entry var pasketMotion: MotionOption = .system

    var pasketReduceMotion: Bool {
        pasketMotion.reducesMotion(system: accessibilityReduceMotion)
    }
}

struct PasketAppearance: ViewModifier {
    var preferences: AppearancePreferences

    func body(content: Content) -> some View {
        content
            .environment(\.pasketAppearance, preferences.appearance)
            .environment(\.pasketMotion, preferences.motion)
    }
}
