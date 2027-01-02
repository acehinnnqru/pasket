#if PASKET_DIRECT
import SwiftUI

@Observable final class UpdateWindowLayout {
    var visibleFrame: CGRect?

    // Leave a little room between the window and the menu bar or Dock.
    var bounds: CGRect? { visibleFrame?.insetBy(dx: 0, dy: 16) }
}

struct UpdateWindowView: View {
    @ObservedObject var updates: AppUpdates
    let dockIcon: DockIconPreferences
    let layout: UpdateWindowLayout
    @Environment(\.pasketReduceMotion) private var reduceMotion
    private var session: UpdateSession { updates.session }
    private var appName: String { session.version.map { "Pasket \($0)" } ?? "Pasket" }

    var body: some View {
        VStack(spacing: 0) {
            PasketWindowHeader(icon: .symbol("arrow.triangle.2.circlepath"), title: "Pasket Update",
                               dragIdentifier: "updateWindowDragArea", closeLabel: "Close Pasket Update",
                               onClose: session.close)
            Divider().opacity(0.5)
            if let step = session.step {
                VStack(alignment: .leading, spacing: 16) {
                    summary(step)
                    if case .available(let offer, _) = step {
                        if let notes = offer.formattedNotes { releaseNotes(notes) }
                        if offer.canInstall && updates.checksAutomatically {
                            AutomaticInstallationRow(updates: updates)
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 16)
                Divider().opacity(0.5)
                HStack(spacing: 10) {
                    actions(step)
                }
                .buttonStyle(PasketButtonStyle())
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
            }
        }
        .frame(width: 420)
        .frame(maxHeight: layout.bounds?.height)
        .fixedSize(horizontal: false, vertical: true)
        .modifier(PasketSurface())
        .onWindowEscape(perform: session.close)
    }

    private func summary(_ step: UpdateSession.Step) -> some View {
        HStack(spacing: 12) {
            PasketWindowIcon.app(dockIcon.color)
            VStack(alignment: .leading, spacing: 6) {
                switch step {
                case .permission:
                    SettingsLabel(title: "Automatically check for updates?",
                                  detail: "Pasket can check for new versions daily. You can change this in Settings.")
                case .checking:
                    progress("Checking for updates…", detail: "Installed version \(AppVersion.current.release)")
                case .available(let offer, _):
                    SettingsLabel(title: offer.title, detail: offer.detail).textSelection(.enabled)
                case .preparing:
                    progress("Preparing \(appName)…")
                case .downloading:
                    progress("Downloading \(appName)…", detail: downloadSize)
                case .extracting:
                    progress("Extracting \(appName)…")
                case .ready:
                    SettingsLabel(title: "\(appName) is ready to install",
                                  detail: "Relaunch now or install the update when you quit Pasket.")
                case .installing:
                    progress("Installing \(appName)…", detail: "Pasket will quit and reopen.")
                case .message(let title, let detail, _):
                    SettingsLabel(title: title, detail: detail).textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("updateStatus")
        }
        .padding(12)
        .modifier(SettingsCard())
    }

    private var downloadSize: String {
        let received = formattedSize(session.received)
        guard session.fraction != nil else { return received }
        return "\(received) of \(formattedSize(session.expected))"
    }

    @ViewBuilder
    private func progress(_ title: String, detail: String? = nil) -> some View {
        SettingsLabel(title: title, detail: detail)
            .monospacedDigit()
        if session.fraction != nil || !reduceMotion {
            ProgressView(value: session.fraction)
                .progressViewStyle(.linear)
                .controlSize(.small)
        }
    }

    private func releaseNotes(_ notes: AttributedString) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            SettingsSectionHeader(title: "What’s New")
            let text = Text(notes)
                .font(.system(size: 13))
                .lineSpacing(4)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("updateReleaseNotes")
            ViewThatFits(in: .vertical) {
                text
                ScrollView { text }
            }
            .frame(maxHeight: 420)
            .padding(12)
            .modifier(SettingsCard())
        }
        .layoutPriority(-1)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func actions(_ step: UpdateSession.Step) -> some View {
        switch step {
        case .permission:
            Spacer()
            Button("Don’t Check", action: session.close)
            primary("Check Automatically", id: "allowUpdateChecks", action: session.allowChecks)
        case .checking, .downloading:
            Spacer()
            Button("Cancel", action: session.close).accessibilityIdentifier("cancelUpdate")
        case .available(let offer, _):
            if !offer.critical {
                Button(offer.major ? "Skip This Upgrade" : "Skip This Version") { session.choose(.skip) }
                    .accessibilityIdentifier("skipUpdate")
            }
            Spacer(minLength: 0)
            Button(offer.stage == .installing ? "Install on Quit" : "Remind Me Later", action: session.close)
                .accessibilityIdentifier("deferUpdate")
            if case .information(let url) = offer.stage {
                if let url {
                    Link("Learn More", destination: url)
                        .buttonStyle(PasketButtonStyle(isProminent: true))
                        .accessibilityIdentifier("updateInformation")
                }
            } else {
                primary(offer.stage == .installing ? "Install & Relaunch" : "Update Now", id: "installUpdate") {
                    session.choose(.install)
                }
            }
        case .ready:
            Button("Cancel Update") { session.choose(.skip) }.accessibilityIdentifier("cancelInstallation")
            Spacer(minLength: 0)
            Button("Install on Quit", action: session.close).accessibilityIdentifier("installOnQuit")
            primary("Install & Relaunch", id: "relaunchUpdate") { session.choose(.install) }
        case .preparing, .extracting, .installing:
            Spacer()
            Button("Hide", action: session.close).accessibilityIdentifier("hideUpdate")
            if case .installing(let retry?) = step {
                Button("Retry Quit", action: retry).accessibilityIdentifier("retryUpdateQuit")
            }
        case .message:
            Spacer()
            primary("Done", id: "acknowledgeUpdate", action: session.close)
        }
    }

    private func primary(_ title: String, id: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(PasketButtonStyle(isProminent: true))
            .keyboardShortcut(.defaultAction)
            .accessibilityIdentifier(id)
    }
}

private extension UpdateSession.Offer {
    var title: String {
        if critical { return "Critical update to Pasket \(version)" }
        if major { return "Major upgrade to Pasket \(version)" }
        switch stage {
        case .download, .information: return "Pasket \(version) is available"
        case .downloaded: return "Pasket \(version) is ready"
        case .installing: return "Pasket \(version) is ready to install"
        }
    }

    var detail: String {
        var metadata: [String] = []
        if let date { metadata.append("Released \(date.formatted(date: .abbreviated, time: .omitted))") }
        if size > 0 { metadata.append(formattedSize(size)) }
        let installed = "Installed version \(AppVersion.current.release)"
        return metadata.isEmpty ? installed : installed + "\n" + metadata.joined(separator: " · ")
    }
}

private func formattedSize(_ bytes: UInt64) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .file)
}
#endif
