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
    var historyLayout: HistoryPanelLayout {
        didSet { defaults.set(historyLayout.rawValue, forKey: Self.layoutKey) }
    }
    var keepTimelinePreviewOpen: Bool {
        didSet { defaults.set(keepTimelinePreviewOpen, forKey: Self.timelinePreviewKey) }
    }

    var timelineWidth: CGFloat {
        get { storedWidth("timelineWidth", fallback: TimelineFrames.defaultWidth) }
        set { defaults.set(Double(newValue), forKey: "timelineWidth") }
    }

    var timelinePreviewWidth: CGFloat {
        get { storedWidth("timelinePreviewWidth", fallback: TimelineFrames.defaultPreviewWidth) }
        set { defaults.set(Double(newValue), forKey: "timelinePreviewWidth") }
    }

    private func storedWidth(_ key: String, fallback: CGFloat) -> CGFloat {
        let width = defaults.double(forKey: key)
        return width.isFinite && width > 0 ? CGFloat(width) : fallback
    }

    @ObservationIgnored private let defaults: UserDefaults

    private static let storageKey = "appearance"
    // Keep the saved List or Timeline choice from versions with separate panel modes.
    private static let layoutKey = "fullHistoryView"
    private static let timelinePreviewKey = "keepTimelinePreviewOpen"
    private static let motionKey = "motion"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let legacy = defaults.string(forKey: "historyPanelLayout")
        historyLayout = defaults.string(forKey: Self.layoutKey).flatMap(HistoryPanelLayout.init(rawValue:))
            ?? (legacy == "standard" ? .list : .timeline)
        keepTimelinePreviewOpen = defaults.bool(forKey: Self.timelinePreviewKey)
        appearance = defaults.string(forKey: Self.storageKey).flatMap(AppearanceOption.init(rawValue:)) ?? .liquidGlass
        motion = defaults.string(forKey: Self.motionKey).flatMap(MotionOption.init(rawValue:)) ?? .system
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
