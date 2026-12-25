import Carbon.HIToolbox
import QuickLook
import SwiftUI

extension ClipboardPin {
    static let minimumWindowSize = NSSize(width: 220, height: 112)

    var imageLayout: ClipboardImagePinLayout? {
        guard case .image(let image, _) = self else { return nil }
        return ClipboardImagePinLayout(imageSize: image.size)
    }

    var title: String {
        switch self {
        case .text: "Pinned Text"
        case .image: "Pinned Image"
        case .files(let files): files.count == 1 ? "Pinned File" : "\(files.count) Pinned Files"
        }
    }

    var windowSize: NSSize {
        let header: CGFloat = 44
        let width: CGFloat = 360
        let verticalPadding: CGFloat = 2 * 16
        let minimum = Self.minimumWindowSize
        switch self {
        case .text(let text):
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 3
            let bounds = (text as NSString).boundingRect(
                with: NSSize(width: width - 2 * 18, height: 240), options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: NSFont.systemFont(ofSize: 14), .paragraphStyle: paragraph])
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
    let onClose: () -> Void
    @State private var isHovered = false
    @FocusState private var closeFocused: Bool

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
                        closeButton
                            .focused($closeFocused)
                            .background(.regularMaterial, in: PasketShape.control)
                            .padding(6)
                            .opacity(isHovered || closeFocused ? 1 : 0)
                            .allowsHitTesting(isHovered || closeFocused)
                    }
                    .onHover { isHovered = $0 }
            case .text(let text):
                panel {
                    ScrollView {
                        ClipboardTextPreview(text: text).padding(.horizontal, 18)
                    }
                    .padding(.vertical, 16)
                }
            case .files(let files):
                panel { PinnedFilesView(files: files) }
            }
        }
        .background {
            ShortcutEventMonitor { event in
                guard event.keyCode == UInt16(kVK_Escape),
                      event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else { return false }
                if !event.isARepeat { onClose() }
                return true
            }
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
                            Image(systemName: "magnifyingglass").frame(width: 14, height: 16)
                        }
                        .help("Quick Look")
                        .accessibilityLabel("Preview \(file.name)")
                        Button {
                            withFile(file) { NSWorkspace.shared.activateFileViewerSelecting([$0]) }
                        } label: {
                            Image(systemName: "folder").frame(width: 14, height: 16)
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
