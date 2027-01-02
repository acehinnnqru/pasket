import AppKit
import Carbon.HIToolbox

enum HistoryKeyboardMode {
    case standard, normal, insert, visual

    init(enabled: Bool, presentation: UUID, editing: UUID?) {
        if !enabled { self = .standard }
        else { self = presentation == editing ? .insert : .normal }
    }

    func command(for event: NSEvent, using map: HistoryKeymap = .init()) -> HistoryCommand? {
        guard self != .standard else { return nil }
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if modifiers.isEmpty, Int(event.keyCode) == kVK_Escape { return .escape }
        guard self == .normal else { return nil }
        if modifiers.isEmpty, [kVK_Return, kVK_ANSI_KeypadEnter].contains(Int(event.keyCode)) { return .paste }
        guard let key = HistoryKeymap.key(for: event) else { return nil }
        return HistoryCommand.allCases.first { !$0.menuOnly && map.hint($0) == key }
    }

    func rowTarget(for event: NSEvent, visibleIDs: [UUID], using map: HistoryKeymap = .init()) -> UUID? {
        guard self == .normal, let key = event.charactersIgnoringModifiers, key.count == 1,
              let digit = Int(key), (1...9).contains(digit), digit <= visibleIDs.count,
              let label = map.rowKey(digit), HistoryKeymap.key(for: event) == label else { return nil }
        return visibleIDs[digit - 1]
    }
}

enum HistoryFilterShortcut: Equatable {
    case types, apps, select(ClipboardFilter)

    static let all: [Self] = [.types, .apps] + ClipboardFilter.allCases.map(Self.select)

    // Like menu numbers, these keys are local to the filter. Custom movement keys take priority.
    func key(in map: HistoryKeymap) -> String? {
        let key: String
        switch self {
        case .types: key = "t"
        case .apps: key = "a"
        case .select(let type):
            guard let index = ClipboardFilter.allCases.firstIndex(of: type) else { return nil }
            key = String(index + 1)
        }
        guard !map.reserved.contains(key), key != map[.down], key != map[.up] else { return nil }
        return key
    }
}

enum HistoryFilterChoice: Hashable {
    case type(ClipboardFilter)
    case app(HistorySourceKey?)

    func moved(by offset: Int, sources: [HistoryFacets.Source], withinColumn: Bool) -> Self {
        let types = ClipboardFilter.allCases.map(Self.type)
        let apps: [Self] = [.app(nil)] + sources.map { .app($0.id) }
        let options: [Self]
        switch self {
        case .type: options = withinColumn ? types : types + apps
        case .app: options = withinColumn ? apps : types + apps
        }
        let index = options.firstIndex(of: self) ?? 0
        return options[(index + offset + options.count) % options.count]
    }
}

// Identifiers stay stable across key changes and are used for preference storage.
nonisolated enum HistoryCommand: String, CaseIterable {
    case insert, down, up, halfPageDown, halfPageUp, numbers
    case filter, resetFilter, options, more, collection, broaderMatches, visual, inspect, delete
    case pasteNext, cancelQueue, dismissNotice, noticeAction
    case pin, saveImage, deleteUnavailable, clearHistory, settings, background, roundedCorners, back
    case paste, escape

    private var definition: (title: String, key: String) {
        switch self {
        case .insert: ("Search", "i")
        case .down: ("Move down", "j")
        case .up: ("Move up", "k")
        case .halfPageDown: ("Move down four rows", "⌃D")
        case .halfPageUp: ("Move up four rows", "⌃U")
        case .numbers: ("Select a visible row", "1–9")
        case .filter: ("Filter by type or app", "f")
        case .resetFilter: ("Reset filters", "r")
        case .options: ("Open Options", "o")
        case .more: ("Open More", "m")
        case .collection: ("Pause or resume collection", "c")
        case .broaderMatches: ("Find broader matches", "b")
        case .visual: ("Select text", "v")
        case .inspect: ("Toggle preview", "⇧V")
        case .delete: ("Delete selection", "⇧D")
        case .pasteNext: ("Paste next", "n")
        case .cancelQueue: ("Cancel paste queue", "x")
        case .dismissNotice: ("Dismiss notification", "t")
        case .noticeAction: ("Use notification action", "a")
        case .pin: ("Pin", "p")
        case .saveImage: ("Save image", "s")
        case .deleteUnavailable: ("Delete unavailable files", "⇧U")
        case .clearHistory: ("Delete all entries", "⇧A")
        case .settings: ("Open Settings", ",")
        case .background: ("Choose image background", "b")
        case .roundedCorners: ("Toggle rounded corners", "c")
        case .back: ("Return from image backgrounds", "h")
        case .paste: ("Paste", "↩")
        case .escape: ("Back or dismiss", "esc")
        }
    }

    var title: String { definition.title }
    var defaultKey: String { definition.key }

    var menuOnly: Bool {
        switch self {
        case .pin, .saveImage, .deleteUnavailable, .clearHistory, .settings, .background, .roundedCorners, .back: true
        default: false
        }
    }

    func sharesContext(with other: Self) -> Bool {
        menuOnly == other.menuOnly || self == .down || self == .up || other == .down || other == .up
    }

    var repeats: Bool {
        switch self {
        case .up, .down, .halfPageUp, .halfPageDown: true
        default: false
        }
    }
}

struct HistoryKeymap: Equatable {
    private(set) var overrides: [String: String] = [:]
    // Only the active copy masks shortcuts owned by other Pasket actions.
    var reserved: Set<String> = []

    init(saved: [String: String] = [:]) {
        guard !saved.isEmpty else { return }
        for command in HistoryCommand.allCases {
            if let key = saved[command.rawValue], Self.valid(key, for: command) {
                set(key, for: command)
            }
        }
        // Older keymaps could assign Shift-V or swap the original preview key with another command.
        if saved[HistoryCommand.visual.rawValue] == nil {
            if overrides[HistoryCommand.inspect.rawValue] == nil, conflict(for: .inspect) != nil {
                set("v", for: .inspect)
            }
            if conflict(for: .visual) != nil {
                for key in ["⇧V", "⌃V"] + "abcdefghijklmnopqrstuvwxyz".map(String.init) {
                    set(key, for: .visual)
                    if conflict(for: .visual) == nil { break }
                }
            }
        }
        if HistoryCommand.allCases.contains(where: { conflict(for: $0) != nil }) { overrides = [:] }
    }

    subscript(command: HistoryCommand) -> String {
        overrides[command.rawValue] ?? command.defaultKey
    }

    func hint(_ command: HistoryCommand) -> String? {
        let key = self[command]
        return reserved.contains(key) ? nil : key
    }

    func rowKey(_ number: Int) -> String? {
        let key = (self[.numbers] == "⌃1–9" ? "⌃" : "") + String(number)
        return reserved.contains(key) ? nil : key
    }

    static func key(for event: NSEvent) -> String? {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        guard flags.isEmpty || flags == .control || flags == .shift,
              let characters = event.charactersIgnoringModifiers else { return nil }
        return key(characters, control: flags == .control, shift: flags == .shift)
    }

    private static func key(_ characters: String, control: Bool, shift: Bool) -> String? {
        guard characters.count == 1, let character = characters.first, character.isASCII,
              !(control && shift) else { return nil }
        if character.isLetter {
            if shift { return "⇧" + characters.uppercased() }
            return control ? "⌃" + characters.uppercased() : characters.lowercased()
        }
        if character.isNumber && !shift { return (control ? "⌃" : "") + characters }
        if !control && !shift && ",./;[]\\'-=`".contains(character) { return characters }
        return nil
    }

    private static func valid(_ label: String, for command: HistoryCommand) -> Bool {
        if command == .numbers { return label == "1–9" || label == "⌃1–9" }
        guard command != .escape, command != .paste, let last = label.last, !last.isNumber else { return false }
        return key(String(last), control: label.hasPrefix("⌃"), shift: label.hasPrefix("⇧")) == label
    }

    private mutating func set(_ label: String, for command: HistoryCommand) {
        overrides[command.rawValue] = label == command.defaultKey ? nil : label
    }

    private func conflict(for command: HistoryCommand) -> HistoryCommand? {
        HistoryCommand.allCases.first {
            $0 != command && command.sharesContext(with: $0) && self[$0] == self[command]
        }
    }

    enum EditError: LocalizedError {
        case unsupported, reserved(String), conflict(HistoryCommand)
        var errorDescription: String? {
            switch self {
            case .unsupported: "Use a letter, a letter with Shift or Control, or a symbol like slash (/)."
            case .reserved(let name): "This key is assigned to \(name) in Keyboard shortcuts."
            case .conflict(let other): "Change \(other.title) first. This key would overlap another action."
            }
        }
    }

    // Swaps are staged together, so it is possible to trade i and f without a temporary key.
    @discardableResult
    mutating func assign(_ label: String, to command: HistoryCommand,
                         reservedBy: [String: String] = [:]) throws -> HistoryCommand? {
        guard Self.valid(label, for: command) else { throw EditError.unsupported }
        var draft = self
        draft.set(label, for: command)
        let other = draft.conflict(for: command)
        if let other { draft.set(self[command], for: other) }
        for action in [command, other].compactMap({ $0 }) {
            if let conflict = draft.conflict(for: action) { throw EditError.conflict(conflict) }
            let keys = action == .numbers ? (1...9).compactMap { draft.rowKey($0) } : [draft[action]]
            for key in keys {
                if let owner = reservedBy[key] { throw EditError.reserved(owner) }
            }
        }
        self = draft
        return other
    }
}

extension GlobalShortcutManager {
    func reservedHistoryKeys(queueActive: Bool) -> [String: String] {
        let bindings: [(GlobalShortcut?, RecordingAction)] = [
            (shortcut, .showHistory),
            (settingsShortcut, .openSettings), (deletionShortcut, .deleteSelectedItem),
            (pinShortcut, .pin), (shareShortcut, .share), (queueActive ? pasteNextShortcut : nil, .pasteNext)
        ]
        var result: [String: String] = [:]
        for (shortcut, action) in bindings {
            if let shortcut { result[shortcut.displayName] = action.title }
        }
        return result
    }

    func activeHistoryKeymap(queueActive: Bool) -> HistoryKeymap {
        var map = historyKeymap
        map.reserved = Set(reservedHistoryKeys(queueActive: queueActive).keys)
        return map
    }
}
