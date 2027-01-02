struct ClipboardPasteMenu {
    enum Action: Hashable {
        case together, queue, merge, roundedCorners, reverse, pin
        case layout(ClipboardImageMergeLayout)
        case preset(ClipboardImageBackground)

        var number: Int? {
            switch self {
            case .together: 1
            case .queue: 2
            case .merge: 3
            case .layout(let value): ClipboardImageMergeLayout.allCases.firstIndex(of: value).map { $0 + 4 }
            case .reverse: 7
            case .preset(let value): ClipboardImageBackground.allCases.firstIndex(of: value).map { $0 + 1 }
            default: nil
            }
        }
    }

    let canCombine: Bool
    let imageCount: Int
    let canPaste: Bool
    let canPin: Bool

    var reverseScope: String {
        switch (canCombine, imageCount > 1) {
        case (true, true): "Applies to Paste Together, Paste Queue, and Merge Images."
        case (true, false): "Applies to Paste Together and Paste Queue."
        case (false, true): "Applies to Paste Queue and Merge Images."
        case (false, false): "Applies to Paste Queue only."
        }
    }

    // Each row is one vertical navigation stop, including the inline choices.
    var rows: [[Action]] {
        var rows: [[Action]] = [[.together], [.queue]]
        if imageCount > 1 {
            // A two-image grid duplicates Side by Side. Keep Reverse Order on 7.
            let layouts = ClipboardImageMergeLayout.allCases.filter { $0 != .grid || imageCount > 2 }
            rows += [[.merge], layouts.map(Action.layout),
                     ClipboardImageBackground.allCases.map(Action.preset), [.roundedCorners]]
        }
        return rows + [[.reverse], [.pin]]
    }

    func isEnabled(_ action: Action) -> Bool {
        switch action {
        case .together: canCombine && canPaste
        case .queue, .merge: canPaste
        case .pin: canPin
        default: true
        }
    }

    var enabledRows: [[Action]] {
        rows.filter { $0.contains(where: isEnabled) }
    }

    func shortcuts(forBackground: Bool) -> [Action] {
        enabledRows.flatMap { $0 }.filter { action in
            if case .preset = action { return forBackground }
            return !forBackground
        }
    }
}
