import Foundation

// Bundle IDs survive display name changes. Older captures may only have a name.
nonisolated enum HistorySourceKey: Hashable, Sendable {
    case bundle(String)
    case name(String)

    init(_ source: ClipboardSource) {
        if let bundle = source.bundleIdentifier, !bundle.isEmpty {
            self = .bundle(bundle)
        } else {
            self = .name(source.name)
        }
    }
}

struct HistorySourceLabel {
    struct Device {
        let name: String
        let colorIndex: Int
    }

    let app: ClipboardSource
    var device: Device?

    var fullName: String {
        guard let device else { return app.name }
        return "\(app.name) · \(device.name)"
    }

    func visibleText(appStyle: HistorySourceStyle, deviceStyle: HistorySourceStyle) -> String? {
        switch (appStyle, deviceStyle) {
        case (.name, .name): fullName
        case (.name, .icon): app.name
        case (.icon, .name): device?.name
        case (.icon, .icon): nil
        }
    }
}

nonisolated struct HistoryFacets: Sendable {
    struct Source: Identifiable, Sendable {
        let id: HistorySourceKey
        let name: String
        var count: Int
    }

    private(set) var counts: [ClipboardFilter: Int] = [:]
    private var apps: [HistorySourceKey: Source] = [:]
    var sources: [Source] {
        apps.values.sorted {
            if $0.count != $1.count { return $0.count > $1.count }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    mutating func add(kind: ClipboardKind, hasImagePreview: Bool, source: ClipboardSource, count: Int) {
        for filter in ClipboardFilter.allCases {
            if filter == .all || (filter == .images ? hasImagePreview : filter.kind == kind) {
                counts[filter, default: 0] += count
            }
        }
        let key = HistorySourceKey(source)
        apps[key, default: Source(id: key, name: source.name, count: 0)].count += count
    }
}
