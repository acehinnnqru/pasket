import Foundation
import Testing
@testable import PasketCore

struct ClipboardPreviewURLTests {
    @Test func webLinksUseTheFullAddressWithoutChangingTheCopiedText() {
        let address = "https://example.com/" + String(repeating: "x", count: 600) + "?q=a%20b&lang=en#detail"
        let copied = " \n\(address)\t"
        let item = ClipboardItem.text(copied, source: .unknown, at: .now)
        #expect(item.previewURL?.absoluteString == address)
        #expect(item.content == copied)
        #expect(ClipboardItem.text("HTTP://example.com", source: .unknown, at: .now).previewURL != nil)
    }

    @Test func emailUsesOnlyTheAddressAsRecipient() throws {
        for address in ["hello+tag@example.com", "name?subject=test&cc=x#%0A@example.com", "//example@example.org"] {
            let item = ClipboardItem.text("\n\(address) ", source: .unknown, at: .now)
            let url = try #require(item.previewURL)
            let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
            #expect(components.scheme == "mailto")
            #expect(components.path == address)
            #expect(components.host == nil)
            #expect(components.query == nil)
            #expect(components.fragment == nil)
        }
    }

    @Test func invalidOrMismatchedContentNeverBecomesActionable() {
        for content in ["file:///tmp/item", "custom://example.com", "https://", "See https://example.com",
                        "mailto:user@example.com", "bad..address@example.com", "user@example.com\nbcc:other@example.org"] {
            var item = ClipboardItem.text(content, source: .unknown, at: .now)
            for kind in [ClipboardKind.link, .email] {
                item.kind = kind
                #expect(item.previewURL == nil)
            }
        }
        var item = ClipboardItem.text("https://example.com", source: .unknown, at: .now)
        for kind in [ClipboardKind.text, .file, .image, .email] {
            item.kind = kind
            #expect(item.previewURL == nil)
        }
    }

    @Test func concealedAndMaskedItemsHaveNoDestination() {
        for content in ["https://example.com", "hello@example.com"] {
            var item = ClipboardItem.text(content, source: .unknown, at: .now)
            item.isConcealed = true
            #expect(item.previewURL == nil)
            item.isConcealed = nil
            item.summaryPasswordMask = "***"
            #expect(item.previewURL == nil)
        }
    }
}
