import AppKit
import Carbon.HIToolbox

enum HistoryVisualCommand {
    case left, right, down, up, lineStart, lineEnd, swapEnds, restart, selectAll, copy, cancel

    init?(event: NSEvent, using map: HistoryKeymap) {
        let flags = event.modifierFlags.intersection([.control, .command, .option, .shift])
        let key = event.charactersIgnoringModifiers
        if flags == .command {
            switch key?.lowercased() {
            case "a": self = .selectAll
            case "c": self = .copy
            default: return nil
            }
            return
        }
        if let label = HistoryKeymap.key(for: event) {
            guard !map.reserved.contains(label) else { return nil }
            switch label {
            case "h": self = .left
            case "l": self = .right
            case "j": self = .down
            case "k": self = .up
            case "0": self = .lineStart
            case "o": self = .swapEnds
            case "y": self = .copy
            case map[.visual]: self = .cancel
            default: return nil
            }
        } else if flags.isEmpty {
            switch Int(event.keyCode) {
            case kVK_Escape: self = .cancel
            case kVK_LeftArrow: self = .left
            case kVK_RightArrow: self = .right
            case kVK_DownArrow: self = .down
            case kVK_UpArrow: self = .up
            case kVK_Space: self = .restart
            default: return nil
            }
        } else if flags == .shift, key == "$" {
            self = .lineEnd
        } else {
            return nil
        }
    }
}

// Vim includes both endpoints. TextKit expresses the selection as a half-open
// UTF-16 range, so keep the active character separate from the fixed anchor.
final class HistoryVisualSelection: NSObject, NSTextViewDelegate {
    private final class TextView: NSTextView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.makeFirstResponder(self)
        }
    }

    let view: NSTextView = TextView(usingTextLayoutManager: false)
    private let text: NSString
    private var anchor = 0
    private var cursor = 0
    private var preferredX: CGFloat?
    private var updating = false

    init(text: String) {
        precondition(!text.isEmpty)
        self.text = text as NSString
        super.init()
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = false
        view.drawsBackground = false
        view.isVerticallyResizable = true
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.textContainer?.lineFragmentPadding = 0
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3
        view.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph
        ]))
        view.setAccessibilityLabel("Select text")
        view.setAccessibilityIdentifier("historyVisualText")
        view.delegate = self
        move(to: 0)
    }

    var selectedText: String { text.substring(with: view.selectedRange()) }

    func textViewDidChangeSelection(_ notification: Notification) {
        guard !updating else { return }
        let range = view.selectedRange()
        anchor = character(at: range.location).location
        move(to: max(range.location, NSMaxRange(range) - 1))
    }

    private func character(at offset: Int) -> NSRange {
        let index = min(max(0, offset), text.length - 1)
        // NSString reports CR and LF separately even when they form one line break.
        let start = text.character(at: index) == 0x0A ? index - 1 : index
        if start >= 0, start + 1 < text.length,
           text.character(at: start) == 0x0D, text.character(at: start + 1) == 0x0A {
            return NSRange(location: start, length: 2)
        }
        return text.rangeOfComposedCharacterSequence(at: index)
    }

    private func move(to offset: Int) {
        preferredX = nil
        updating = true
        defer { updating = false }
        view.layoutManager?.removeTemporaryAttribute(.underlineStyle, forCharacterRange: character(at: cursor))
        let active = character(at: offset)
        cursor = active.location
        view.setSelectedRange(NSUnionRange(character(at: anchor), active))
        view.layoutManager?.addTemporaryAttribute(.underlineStyle, value: NSUnderlineStyle.thick.rawValue,
                                                  forCharacterRange: active)
        view.scrollRangeToVisible(active)
    }

    private func moveByLine(_ command: HistoryVisualCommand) {
        guard let layout = view.layoutManager, let container = view.textContainer else { return }
        let glyph = layout.glyphIndexForCharacter(at: cursor)
        var line = NSRange()
        let rect = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: &line)
        let x = preferredX ?? rect.minX + layout.location(forGlyphAt: glyph).x
        var target = line
        var location: Int?
        if command == .up || command == .down {
            let adjacent = command == .up ? line.location - 1 : NSMaxRange(line)
            guard adjacent >= 0, adjacent < layout.numberOfGlyphs else { return }
            let next = layout.lineFragmentRect(forGlyphAt: adjacent, effectiveRange: &target)
            location = layout.characterIndex(for: CGPoint(x: x, y: next.midY), in: container,
                                             fractionOfDistanceBetweenInsertionPoints: nil)
        }
        let characters = layout.characterRange(forGlyphRange: target, actualGlyphRange: nil)
        let start = characters.location
        var end = NSMaxRange(characters) - 1
        if text.substring(with: character(at: end)).first?.isNewline == true {
            end = max(start, character(at: end).location - 1)
        }
        move(to: min(end, max(start, location ?? (command == .lineStart ? start : end))))
        if location != nil { preferredX = x }
    }

    func apply(_ command: HistoryVisualCommand) {
        switch command {
        case .left: move(to: cursor - 1)
        case .right: move(to: NSMaxRange(character(at: cursor)))
        case .swapEnds:
            let other = anchor
            anchor = cursor
            move(to: other)
        case .restart:
            anchor = cursor
            move(to: cursor)
        case .selectAll:
            anchor = 0
            move(to: text.length - 1)
        case .up, .down, .lineStart, .lineEnd: moveByLine(command)
        case .cancel, .copy: break
        }
    }
}
