import Carbon.HIToolbox
import SwiftUI

enum PasketWindowIcon: View {
    case symbol(String)
    case app(DockIconColor)

    var body: some View {
        switch self {
        case .symbol(let name):
            Image(systemName: name)
                .font(.system(size: 16))
                .foregroundStyle(.secondary)
                .frame(width: 20)
        case .app(let color):
            Image(color.assetName)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: 64, height: 64)
                .accessibilityHidden(true)
        }
    }
}

struct PasketWindowHeader<Accessory: View>: View {
    let icon: PasketWindowIcon
    let title: String
    let subtitle: String?
    let dragIdentifier: String
    let closeLabel: String
    let onClose: () -> Void
    let accessory: Accessory

    init(icon: PasketWindowIcon, title: String, subtitle: String? = nil, dragIdentifier: String,
         closeLabel: String, onClose: @escaping () -> Void, @ViewBuilder accessory: () -> Accessory = { EmptyView() }) {
        self.icon = icon
        self.title = title
        self.subtitle = subtitle
        self.dragIdentifier = dragIdentifier
        self.closeLabel = closeLabel
        self.onClose = onClose
        self.accessory = accessory()
    }

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 10) {
                icon
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.system(size: 16, weight: .medium))
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, 18)
            .padding(.vertical, 12)
            .frame(height: subtitle == nil ? 54 : nil)
            .overlay { PasketWindowDragRegion() }
            .help("Drag the header to move \(title)")
            .accessibilityIdentifier(dragIdentifier)
            HStack(spacing: 6) {
                accessory
                PasketCloseButton(title: closeLabel, help: "Close \(title) (Esc)", action: onClose)
                    .keyboardShortcut("w", modifiers: .command)
            }
        }
        .padding(.trailing, 14)
    }
}

extension View {
    func onWindowEscape(enabled: Bool = true, perform action: @escaping () -> Void) -> some View {
        background {
            ShortcutEventMonitor { event in
                guard enabled, event.keyCode == UInt16(kVK_Escape),
                      event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
                      (event.window?.firstResponder as? NSTextView)?.hasMarkedText() != true
                else { return false }
                if !event.isARepeat { action() }
                return true
            }
        }
    }
}

struct AboutView: View {
    let dockIcon: DockIconPreferences
    let onClose: () -> Void
    private let version = AppVersion.current

    private var versionDetail: String? {
        if let date = version.publishedAt {
            return "Released \(date.formatted(date: .abbreviated, time: .omitted))"
        }
        return version.displayedBuild.isEmpty ? nil : "Build \(version.displayedBuild)"
    }

    var body: some View {
        VStack(spacing: 0) {
            PasketWindowHeader(icon: .symbol("info.circle"), title: "About Pasket",
                               subtitle: "A little basket for everything you copy.",
                               dragIdentifier: "aboutWindowDragArea", closeLabel: "Close About Pasket", onClose: onClose)
            Divider().opacity(0.5)
            HStack(spacing: 12) {
                PasketWindowIcon.app(dockIcon.color)
                SettingsLabel(title: "Version \(version.release)", detail: versionDetail)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("aboutAppVersion")
                Link(destination: URL(string: "https://github.com/acehinnnqru/pasket")!) {
                    HStack(spacing: 4) {
                        Text("View on GitHub")
                        Image(systemName: "arrow.up.right")
                            .accessibilityHidden(true)
                    }
                }
                .buttonStyle(PasketButtonStyle(isProminent: true))
                .controlSize(.small)
                .fixedSize()
                .accessibilityIdentifier("aboutGitHub")
            }
            .padding(12)
            .modifier(SettingsCard())
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
        }
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
        .modifier(PasketSurface())
        .onWindowEscape(perform: onClose)
    }
}
