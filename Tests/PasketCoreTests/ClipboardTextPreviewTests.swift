import AppKit
import SwiftUI
import Testing
@testable import PasketCore

@Suite(.serialized) @MainActor
struct ClipboardTextPreviewTests {
    @Test(arguments: ["https://example.invalid/path", "alex+notes@example.invalid"])
    func clickingTheAddressOpensItOnceAndDraggingStillSelectsText(address: String) async throws {
        _ = NSApplication.shared
        let panel = PreviewPanel(contentRect: NSRect(x: -10000, y: -10000, width: 240, height: 80),
                                 styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.alphaValue = 0
        panel.animationBehavior = .none
        panel.isReleasedWhenClosed = false
        defer { panel.close() }

        let item = ClipboardItem.text(address, source: .unknown, at: .now)
        let destination = try #require(item.previewURL)
        var opened: [URL] = []
        var handoffs = 0
        var errors = 0
        let host = NSHostingView(rootView: ScrollView {
            ClipboardTextPreview(text: item.content, mask: nil, destination: destination,
                                 onOpened: { handoffs += 1 }, onError: { _ in errors += 1 })
        }.environment(\.openURL, OpenURLAction { url in
            opened.append(url)
            return item.kind == .link ? .handled : .discarded
        }))
        host.sizingOptions = []
        panel.contentView = host
        panel.orderFrontRegardless()
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(50))

        func send(_ type: NSEvent.EventType, x: CGFloat) throws {
            let event = try #require(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: panel.frame.height - 9),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
            try #require(event.window === panel)
            NSApp.sendEvent(event)
        }

        try send(.leftMouseDown, x: 225)
        try send(.leftMouseUp, x: 225)
        #expect(opened.isEmpty)
        try send(.leftMouseDown, x: 22)
        try send(.leftMouseUp, x: 22)
        #expect(opened == [destination])
        try send(.leftMouseDown, x: 22)
        for x in stride(from: 24, through: 130, by: 2) { try send(.leftMouseDragged, x: CGFloat(x)) }
        try send(.leftMouseUp, x: 130)
        #expect(opened == [destination])
        #expect(handoffs == (item.kind == .link ? 1 : 0))
        #expect(errors == (item.kind == .email ? 1 : 0))
        let selection = try #require(selectedText(in: host))
        #expect(address.contains(selection))
        #expect(selection.count < address.count)

        // Drag through the trailing symbol. Only the original address is selectable.
        try send(.leftMouseDown, x: 10)
        for x in stride(from: 12, through: 220, by: 4) { try send(.leftMouseDragged, x: CGFloat(x)) }
        try send(.leftMouseUp, x: 220)
        #expect(selectedText(in: host) == address)
        #expect(opened == [destination])
        #expect(!panel.isKeyWindow)
    }

    private func selectedText(in view: NSView) -> String? {
        if let text = view.accessibilitySelectedText(), !text.isEmpty { return text }
        return view.subviews.lazy.compactMap { selectedText(in: $0) }.first
    }

    private final class PreviewPanel: NSPanel {
        override var canBecomeKey: Bool { false }
    }
}
