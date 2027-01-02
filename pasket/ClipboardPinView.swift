import Carbon.HIToolbox
import QuickLook
import SwiftUI

extension ClipboardPin {
    static let minimumWindowSize = NSSize(width: ClipboardTextPinLayout.minimumWidth, height: 112)

    var imageLayout: ClipboardImagePinLayout? {
        guard case .image(let image, _) = self else { return nil }
        return ClipboardImagePinLayout(imageSize: image.size)
    }

    var title: String {
        switch self {
        case .text, .password: "Pinned Text"
        case .image: "Pinned Image"
        case .files(let files): files.count == 1 ? "Pinned File" : "\(files.count) Pinned Files"
        }
    }

    var windowSize: NSSize {
        let header: CGFloat = 44
        let width = ClipboardTextPinLayout.width
        let verticalPadding = 2 * ClipboardTextPinLayout.verticalInset
        let minimum = Self.minimumWindowSize
        switch self {
        case .text(let text), .password(let text):
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = ClipboardTextPinLayout.lineSpacing
            let bounds = (text as NSString).boundingRect(
                with: NSSize(width: width - 2 * ClipboardTextPinLayout.horizontalInset, height: 240),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: NSFont.systemFont(ofSize: ClipboardTextPinLayout.fontSize), .paragraphStyle: paragraph])
            return NSSize(width: width, height: max(minimum.height, min(240, ceil(bounds.height)) + header + verticalPadding))
        case .image(let image, _):
            return ClipboardImagePinLayout(imageSize: image.size).initialSize
        case .files(let files):
            let rows = CGFloat(min(files.count, 6))
            return NSSize(width: width, height: max(minimum.height, header + verticalPadding + rows * 32 - 4))
        }
    }
}

struct ClipboardPinView: View {
    let content: ClipboardPin
    let captureFilters: ClipboardCaptureFilters
    @State var opacity: Double
    let onOpacityChange: (Double) -> Void
    let onClose: () -> Void
    @State private var isHovered = false
    @State private var showingOpacity = false
    @FocusState private var closeFocused: Bool
    @FocusState private var opacityFocused: Bool

    private var showsControls: Bool {
        isHovered || closeFocused || opacityFocused || showingOpacity
    }

    var body: some View {
        Group {
            switch content {
            case .image(let image, let animated):
                ClipboardImagePreview(image: image, animatedImage: animated, unavailableMessage: nil,
                                      allowsTextSelection: false, resetsTextSelection: false,
                                      onSelectionChange: { _ in })
                    .overlay { PasketWindowDragRegion() }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(content.title)
                    .accessibilityHint("Drag to move. Scroll or pinch to zoom.")
                    .overlay(alignment: .topTrailing) {
                        Group {
                            if content.imageLayout?.stacksControls == true {
                                VStack(spacing: 6) { imageCloseButton; imageOpacityButton }
                            } else {
                                HStack(spacing: 6) { imageOpacityButton; imageCloseButton }
                            }
                        }
                        .padding(6)
                        .opacity(showsControls ? 1 : 0)
                        .allowsHitTesting(showsControls)
                    }
                    .onHover { isHovered = $0 }
            case .text(let text), .password(let text):
                panel {
                    ScrollView {
                        ClipboardTextPreview(text: text, mask: passwordMask)
                            .padding(.horizontal, ClipboardTextPinLayout.horizontalInset)
                    }
                    .padding(.vertical, ClipboardTextPinLayout.verticalInset)
                }
            case .files(let files):
                panel { PinnedFilesView(files: files) }
            }
        }
        .background {
            ShortcutEventMonitor { event in
                guard event.keyCode == UInt16(kVK_Escape),
                      event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else { return false }
                if !event.isARepeat {
                    if showingOpacity { showingOpacity = false } else { onClose() }
                }
                return true
            }
        }
    }

    private var passwordMask: String? {
        guard captureFilters.maskPasswords, case .password(let text) = content else { return nil }
        return ClipboardPassword.mask(text)
    }

    private var imageCloseButton: some View {
        closeButton.focused($closeFocused)
            .background(.regularMaterial, in: PasketShape.control)
    }

    private var imageOpacityButton: some View {
        opacityButton.focused($opacityFocused)
            .background(.regularMaterial, in: PasketShape.control)
    }

    private var opacityButton: some View {
        Button { showingOpacity.toggle() } label: {
            Image(systemName: "circle.lefthalf.filled").pasketButtonIcon()
        }
        .buttonStyle(PasketButtonStyle(isActive: showingOpacity))
        .help("Adjust pin opacity")
        .accessibilityLabel("Pin opacity")
        .accessibilityValue(opacity.formatted(.percent))
        .accessibilityIdentifier("pinOpacity")
        .popover(isPresented: $showingOpacity) {
            VStack(spacing: 10) {
                HStack {
                    Text("Opacity").font(.system(size: 13, weight: .medium))
                    Spacer()
                    Text(opacity, format: .percent).monospacedDigit()
                }
                Slider(value: Binding(
                    get: { opacity },
                    set: { value in
                        opacity = (value * 100).rounded() / 100
                        onOpacityChange(opacity)
                    }
                ), in: 0.2...1) {
                    Text("Pin opacity")
                }
                .labelsHidden()
                .accessibilityValue(opacity.formatted(.percent))
            }
            .padding(12)
            .frame(width: ClipboardPin.minimumWindowSize.width)
        }
    }

    private var closeButton: some View {
        PasketCloseButton(title: "Close pin", help: "Close pin (Esc)", action: onClose)
            .keyboardShortcut("w", modifiers: .command)
            .accessibilityIdentifier("closePin")
    }

    private func panel(@ViewBuilder body: () -> some View) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "pin.fill")
                        .foregroundStyle(Color.accentColor)
                    Text(content.title)
                        .font(.system(size: 16, weight: .medium))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.leading, 18)
                .padding(.vertical, 12)
                .overlay { PasketWindowDragRegion() }
                .help("Drag to move the pinned window")
                .accessibilityIdentifier("pinWindowDragArea")
                opacityButton
                closeButton
            }
            .padding(.trailing, 14)
            Divider().opacity(0.5)
            body()
        }
        .modifier(PasketSurface())
    }
}

private struct PinnedFilesView: View {
    let files: [ClipboardFile]
    @State private var preview: PreviewFile?
    @State private var fileUnavailable = false

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 4) {
                ForEach(Array(files.enumerated()), id: \.offset) { _, file in
                    HStack(spacing: 10) {
                        Label(file.name, systemImage: "doc")
                            .font(.system(size: 14))
                            .lineLimit(1).truncationMode(.middle)
                            .help(file.path)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button {
                            withFile(file) { preview = PreviewFile($0) }
                        } label: {
                            Image(systemName: "magnifyingglass").pasketButtonIcon()
                        }
                        .help("Quick Look")
                        .accessibilityLabel("Preview \(file.name)")
                        Button {
                            withFile(file) { NSWorkspace.shared.activateFileViewerSelecting([$0]) }
                        } label: {
                            Image(systemName: "folder").pasketButtonIcon()
                        }
                        .help("Reveal in Finder")
                        .accessibilityLabel("Show \(file.name) in Finder")
                    }
                    .buttonStyle(PasketButtonStyle())
                }
            }
            .padding(.horizontal, 18)
        }
        .padding(.vertical, 16)
        .quickLookPreview(Binding(get: { preview?.url }, set: { url in
            if url != preview?.url { preview = url.map { PreviewFile($0) } }
        }))
        .onDisappear { preview = nil }
        .alert("File Unavailable", isPresented: $fileUnavailable) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Pasket can no longer access this file. Copy it again in Finder to update its location.")
        }
    }

    private func withFile(_ file: ClipboardFile, perform: (URL) -> Void) {
        do {
            try ClipboardFileAccess.withResolvedFiles([file]) { urls, _ in
                perform(urls[0])
            }
        } catch {
            fileUnavailable = true
        }
    }

    // Quick Look reads the file after withResolvedFiles has released its access.
    private final class PreviewFile {
        let url: URL
        private let scoped: Bool

        init(_ url: URL) {
            self.url = url
            scoped = url.startAccessingSecurityScopedResource()
        }

        deinit {
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
    }
}
