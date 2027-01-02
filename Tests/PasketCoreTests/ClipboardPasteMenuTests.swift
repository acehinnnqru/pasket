import Testing
@testable import PasketCore

@MainActor
struct ClipboardPasteMenuTests {
    private func numbers(_ menu: ClipboardPasteMenu) -> [ClipboardPasteMenu.Action?] {
        let commands = menu.shortcuts(forBackground: false)
        return (1...7).map { number in commands.first { $0.number == number } }
    }

    @Test func textAndFilesHaveDirectActionsWithoutSeparatorChoices() {
        let menu = ClipboardPasteMenu(canCombine: true, imageCount: 0, canPaste: true, canPin: true)
        #expect(menu.rows == [[.together], [.queue], [.reverse], [.pin]])
        #expect(numbers(menu) == [.together, .queue, nil, nil, nil, nil, .reverse])
        #expect(menu.reverseScope == "Applies to Paste Together and Paste Queue.")

        let mixed = ClipboardPasteMenu(canCombine: false, imageCount: 0, canPaste: true, canPin: true)
        #expect(mixed.enabledRows == [[.queue], [.reverse], [.pin]])
        #expect(numbers(mixed) == [nil, .queue, nil, nil, nil, nil, .reverse])
        #expect(mixed.reverseScope == "Applies to Paste Queue only.")
    }

    @Test func mergeHasInlineLayoutAndBackgroundRowsWithSeparateShortcuts() {
        let menu = ClipboardPasteMenu(canCombine: true, imageCount: 3, canPaste: true, canPin: true)
        let presets: [ClipboardPasteMenu.Action] = [.preset(.transparent), .preset(.aurora), .preset(.sunset),
                                                    .preset(.mint), .preset(.graphite)]
        #expect(menu.rows == [[.together], [.queue], [.merge],
                              [.layout(.horizontal), .layout(.vertical), .layout(.grid)],
                              presets, [.roundedCorners], [.reverse], [.pin]])
        #expect(numbers(menu) == [.together, .queue, .merge, .layout(.horizontal), .layout(.vertical),
                                  .layout(.grid), .reverse])
        #expect(menu.shortcuts(forBackground: true) == presets)
        #expect(presets.compactMap(\.number) == [1, 2, 3, 4, 5])
        #expect(menu.reverseScope == "Applies to Paste Together, Paste Queue, and Merge Images.")
    }

    @Test func savedImageAndImageFileCanMergeWithoutGridOrPasteTogether() {
        let menu = ClipboardPasteMenu(canCombine: false, imageCount: 2, canPaste: true, canPin: true)
        #expect(menu.enabledRows.contains([.layout(.horizontal), .layout(.vertical)]))
        #expect(numbers(menu) == [nil, .queue, .merge, .layout(.horizontal), .layout(.vertical), nil, .reverse])
        #expect(menu.reverseScope == "Applies to Paste Queue and Merge Images.")
    }

    @Test func disabledCommandsAreSkippedByNavigationAndShortcuts() {
        let menu = ClipboardPasteMenu(canCombine: true, imageCount: 2, canPaste: false, canPin: false)
        let choices: [ClipboardPasteMenu.Action] = [.layout(.horizontal), .layout(.vertical), .roundedCorners, .reverse]
        #expect(menu.shortcuts(forBackground: false) == choices)
        #expect(menu.enabledRows.first == [.layout(.horizontal), .layout(.vertical)])
    }
}
