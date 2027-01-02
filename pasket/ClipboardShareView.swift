import SwiftUI
import UniformTypeIdentifiers

struct ClipboardShareView: View {
    let store: ClipboardStore
    let reverse: Bool
    let directory: URL?
    let onClose: () -> Void

    @State private var items: [ClipboardShareItem]?
    @State private var background = ClipboardImageBackground.aurora
    @State private var output: ClipboardShareImage?
    @State private var saving = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                PasketWindowIcon.symbol("square.and.arrow.up")
                Text("Share as Image").font(.system(size: 16, weight: .medium))
                Spacer()
                backgrounds
                PasketCloseButton(title: "Close Share Preview", help: "Close preview (Esc)", action: onClose)
                    .keyboardShortcut("w", modifiers: .command)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            Divider().opacity(0.5)
            preview
                .padding(.horizontal, 18)
                .padding(.vertical, 16)
            Divider().opacity(0.5)
            actions
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
        }
        .frame(width: 520, height: 472)
        .modifier(PasketSurface())
        .onWindowEscape(enabled: !saving, perform: onClose)
        .task(id: background) { await prepareImage() }
        .onChange(of: store.captureFilters.maskPasswords) { onClose() }
        .fileExporter(isPresented: $saving, item: output, contentTypes: [.png],
                      defaultFilename: "Pasket") { result in
            switch result {
            case .success(let url):
                store.toasts.show(url.lastPathComponent, source: .imageSave, title: "Image Saved", style: .success)
            case .failure(let error):
                store.toasts.show(error.localizedDescription, source: .imageSave, title: "Could Not Save Image", style: .error)
            }
            onClose()
        }
        .fileDialogDefaultDirectory(directory)
    }

    private var backgrounds: some View {
        HStack(spacing: 2) {
            ForEach(ClipboardImageBackground.allCases.filter { $0 != .transparent }, id: \.self) { option in
                let selected = option == background
                Button {
                    background = option
                } label: {
                    ClipboardBackgroundSwatch(value: option)
                        .overlay {
                            if selected {
                                Image(systemName: "checkmark").font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.white).shadow(radius: 1)
                            }
                        }
                }
                .buttonStyle(PasketButtonStyle(isActive: selected))
                .help(option.rawValue)
                .accessibilityLabel("\(option.rawValue) background")
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("shareBackground-\(option.rawValue)")
            }
        }
        .disabled(items == nil)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Background")
    }

    private var preview: some View {
        GeometryReader { geometry in
            if let output {
                // Fit normal compositions in full. Scroll taller ones at a readable width.
                let fittedWidth = geometry.size.height * CGFloat(output.image.width) / CGFloat(output.image.height)
                let width = fittedWidth >= TimelineFrames.minimumPreviewWidth
                    ? min(fittedWidth, geometry.size.width) : geometry.size.width
                ScrollView {
                    Image(decorative: output.image, scale: 1)
                        .resizable().interpolation(.high).scaledToFit()
                        .frame(width: width)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: geometry.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Preview with \(output.background.rawValue) background")
                .accessibilityIdentifier("shareImagePreview")
            } else {
                ProgressView("Preparing image…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var actions: some View {
        HStack(spacing: 6) {
            if let output {
                Text("\(output.image.width) × \(output.image.height) px")
                    .font(.system(size: 12)).monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Copy Image") {
                guard let output else { return }
                if store.copyShareImage(output.png) {
                    store.toasts.show("The image is on the clipboard.", source: .copy, title: "Image Copied", style: .success)
                }
                onClose()
            }
            .keyboardShortcut("c")
            .disabled(store.isCopying || store.pasteQueue.isPasting)
            .accessibilityIdentifier("copyShareImage")
            Button("Save…") { saving = true }
                .keyboardShortcut("s")
                .accessibilityIdentifier("saveShareImage")
            if let output {
                ShareLink(item: output, preview: SharePreview("Pasket", image: Image(decorative: output.image, scale: 1))) {
                    Label("Share…", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(PasketButtonStyle(isProminent: true))
                .accessibilityIdentifier("shareImage")
            }
        }
        .buttonStyle(PasketButtonStyle())
        // Keep the previous preview in place while rendering, but never export it for a new choice.
        .disabled(output?.background != background)
    }

    private func prepareImage() async {
        if items == nil {
            let loaded = await store.shareSelection(reverse: reverse)
            guard !Task.isCancelled else { return }
            guard let loaded else { onClose(); return }
            items = loaded
        }
        guard let items else { return }
        do {
            let result = try await ClipboardShareImage.render(items, background: background)
            if !Task.isCancelled { output = result }
        } catch {
            guard !Task.isCancelled else { return }
            let message = (error as? ClipboardStorageError) == .largeImage
                ? "The result would be too large. Select fewer items or shorter text and try again."
                : error.localizedDescription
            store.toasts.show(message, source: .notice, title: "Could Not Share Selection", style: .error)
            onClose()
        }
    }
}
