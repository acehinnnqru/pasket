import SwiftUI

struct ClipboardTextPreview: View {
    let text: String
    let mask: String?
    var destination: URL?
    var onOpened: () -> Void = {}
    var onError: (String) -> Void = { _ in }
    @Environment(\.openURL) private var openURL
    @Environment(\.pasketReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Group {
            if let mask {
                // Never copy the display-only asterisks via native text selection.
                Text(verbatim: mask).textSelection(.disabled)
            } else if let destination {
                address(destination)
            } else {
                Text(verbatim: text).textSelection(.enabled)
            }
        }
        .font(.system(size: ClipboardTextPinLayout.fontSize))
        .lineSpacing(ClipboardTextPinLayout.lineSpacing)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func address(_ url: URL) -> some View {
        let isEmail = url.scheme == "mailto"
        let iconWidth = PasketShape.buttonIconWidth
        let gap: CGFloat = 6
        return Text(verbatim: text)
            .textSelection(.enabled)
            .padding(.trailing, gap + iconWidth)
            // Follow the last wrapped line without adding a symbol to the selectable text.
            .overlayPreferenceValue(Text.LayoutKey.self) { layouts in
                GeometryReader { proxy in
                    if let anchor = layouts.first,
                       let line = anchor.layout.last(where: { $0.typographicBounds.width > 0 }) {
                        let origin = proxy[anchor.origin]
                        let bounds = line.typographicBounds.rect
                        Image(systemName: isEmail ? "envelope" : "arrow.up.right")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(isHovered ? Color.accentColor : Color.secondary)
                            .pasketButtonIcon()
                            .opacity(isEmail && !isHovered ? 0 : 1)
                            .position(x: origin.x + bounds.maxX + gap + iconWidth / 2,
                                      y: origin.y + bounds.midY)
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(Color.accentColor.opacity(isHovered ? 0.12 : 0), in: PasketShape.control)
            .contentShape(PasketShape.control)
            .onHover { isHovered = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
            // A native link consumes drags that start inside it.
            .simultaneousGesture(TapGesture().onEnded { open(url) })
            .pointerStyle(.link)
            .help(isEmail ? "Compose Email" : "Open Link")
            .accessibilityAddTraits(.isLink)
            .accessibilityAction { open(url) }
            .accessibilityIdentifier("previewLink")
    }

    private func open(_ url: URL) {
        openURL(url) { accepted in
            if accepted {
                onOpened()
            } else {
                onError(url.scheme == "mailto" ? "Could not open the default email app." : "Could not open this link.")
            }
        }
    }
}
