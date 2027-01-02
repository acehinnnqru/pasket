import Foundation

enum SettingsCategory: String, CaseIterable {
    case general = "General"
    case shortcuts = "Shortcuts"
    case history = "History"
    case privacy = "Privacy"
    case appearance = "Appearance"

    var symbol: String {
        switch self {
        case .general: "slider.horizontal.3"
        case .shortcuts: "keyboard"
        case .history: "clock.arrow.circlepath"
        case .privacy: "checkmark.shield"
        case .appearance: "circle.lefthalf.filled"
        }
    }

    var keywords: String {
        switch self {
        case .general: "通用 常规"
        case .shortcuts: "keyboard hotkeys 键盘 快捷键 热键"
        case .history: "历史记录"
        case .privacy: "隐私 安全"
        case .appearance: "外观"
        }
    }
}

// Each item has one home. The sidebar counts and the editable search results use
// the same rows, including compound controls such as Vim mode and its keymaps.
enum SettingsGroup: String, CaseIterable {
    case startup = "Startup"
    case sync = "iCloud"
    case panel = "History panel"
    #if PASKET_DIRECT
    case updates = "Updates"
    #endif
    case shortcuts = "Keyboard shortcuts"
    case navigation = "Keyboard navigation"
    case limits = "History limits"
    case imageSearch = "Image text search"
    case passwords = "Passwords"
    case exclusions = "Application filters"
    case interface = "Interface"
    case historyRows = "History rows"
    case accent = "Accent color"
    case dock = "Dock icon"

    var category: SettingsCategory {
        switch self {
        case .startup, .sync, .panel: .general
        #if PASKET_DIRECT
        case .updates: .general
        #endif
        case .shortcuts, .navigation: .shortcuts
        case .limits, .imageSearch: .history
        case .passwords, .exclusions: .privacy
        case .interface, .historyRows, .accent, .dock: .appearance
        }
    }

    var items: [SettingsItem] {
        switch self {
        case .startup: [.login]
        case .sync: [.sync]
        case .panel: [.preview, .filter, .textSeparator, .folder]
        #if PASKET_DIRECT
        case .updates: [.updates]
        #endif
        case .shortcuts: [.showHistory, .openSettings, .pin, .delete, .pasteNext]
        case .navigation: [.vim]
        case .limits: [.days, .items, .textCharacters, .text, .images, .recycle]
        case .imageSearch: [.ocr, .index]
        case .passwords: [.mask, .skip]
        case .exclusions: [.excludedApps]
        case .interface: [.style, .motion]
        case .historyRows: [.sourceApp, .sourceDevice]
        case .accent: [.accent]
        case .dock: [.showInDock, .dockColor]
        }
    }
}

enum SettingsItem: String, CaseIterable {
    case login = "Start at Login"
    case sync = "Sync Clipboard History"
    case preview = "Keep Timeline preview open"
    case filter = "Remember type filter"
    case textSeparator = "Text Separator"
    case folder = "Default Image Save Folder"
    #if PASKET_DIRECT
    case updates = "Software Updates"
    #endif
    case showHistory = "Show Clipboard History"
    case openSettings = "Open Settings"
    case pin = "Pin"
    case delete = "Delete Selected Item"
    case pasteNext = "Paste Next"
    case vim = "Vim mode"
    case days = "Keep history for"
    case items = "Maximum records"
    case textCharacters = "Maximum text length"
    case text = "Text storage"
    case images = "Image storage"
    case recycle = "Auto Recycle Unavailable Items"
    case ocr = "Search Text in Images"
    case index = "Existing Images"
    case mask = "Mask Passwords"
    case skip = "Skip Passwords"
    case excludedApps = "Excluded Apps"
    case style = "Style"
    case motion = "Motion"
    case sourceApp = "Source app"
    case sourceDevice = "Source device"
    case accent = "Accent color"
    case showInDock = "Show in Dock"
    case dockColor = "Dock icon color"

    var keywords: String {
        switch self {
        case .login: "launch automatically log in boot 登录 开机 自启 自动启动 开机启动"
        case .sync: "iCloud Drive Apple Account device name Handoff Universal Clipboard 同步 云盘 账号 设备名 机器名 剪贴板 接力 通用剪贴板"
        case .preview: "window 时间线 预览 窗口 固定"
        case .filter: "memory reset types minute seconds until quit 筛选 过滤 记住 记忆 类型"
        case .textSeparator: "paste together delimiter new line newline space blank line none 文本分隔符 合并粘贴 一起粘贴 换行 空格 空行 无"
        case .folder: "directory path picture export 图片 图像 保存 文件夹 路径 导出"
        #if PASKET_DIRECT
        case .updates: "automatic check install stable test beta release version 更新 升级 版本 正式版 测试版"
        #endif
        case .showHistory: "global open 剪贴板 历史记录 呼出 全局"
        case .openSettings: "preferences 打开设置 偏好设置"
        case .pin: "keep on screen 固定 置顶"
        case .delete: "remove trash 删除 移除"
        case .pasteNext: "paste queue 粘贴队列 下一个"
        case .vim: "keymaps bindings normal mode search 键位 映射 导航 模式"
        case .days: "retention cleanup age days duration unlimited 保留时间 天数 期限 清理 不限"
        case .items: "retention count entries items unlimited 条数 数量 记录上限 不限"
        case .textCharacters: "characters per copy limit 字符数 文本长度 文字 单次"
        case .text: "retention size capacity links email unlimited 容量 存储 空间 文本 文字 不限"
        case .images: "retention size capacity thumbnails pictures unlimited 容量 存储 空间 图片 图像 缩略图 不限"
        case .recycle: "cleanup missing files automatically remove 自动清理 失效 文件 回收"
        case .ocr: "ocr recognize recognition index 图片 图像 文字识别 识图 索引 搜索"
        case .index: "ocr index pause resume indexing backfill 图片 图像 文字识别 已有 索引 搜索 暂停"
        case .mask: "hide confidential sensitive pins paste queue 密码 隐藏 遮罩 脱敏 敏感"
        case .skip: "ignore confidential sensitive detect 密码 忽略 跳过 过滤 敏感"
        case .excludedApps: "source applications ignore skip filter 来源 应用 排除 忽略 黑名单"
        case .style: "theme liquid glass classic material 主题 风格 样式 液态玻璃 经典"
        case .motion: "follow system reduced animations transitions gifs 动画 动效 减弱动态效果"
        case .sourceApp: "timeline management application name icon 历史 来源 应用 名称 图标 显示"
        case .sourceDevice: "timeline management mac cloud color icon 历史 来源 设备 名称 图标 云朵 颜色 显示"
        case .accent: "system tint blue purple pink red orange yellow green graphite 颜色 配色 强调色 主题色"
        case .showInDock: "visibility 程序坞 显示 图标"
        case .dockColor: "space silver orange mint blue lavender graphite 程序坞 图标颜色 配色"
        }
    }
}

struct SettingsNavigation {
    // A nil query is the collapsed magnifier. An empty query still shows the current category.
    private(set) var category: SettingsCategory = .general
    private(set) var query: String?
    private(set) var scope: SettingsCategory?
    private(set) var terms: [String] = []

    var isSearching: Bool { !terms.isEmpty }

    mutating func search(_ text: String?) {
        query = text
        let tokens = (text ?? "").split(whereSeparator: \.isWhitespace).map(String.init)
        if terms != tokens {
            terms = tokens
            scope = nil
        }
    }

    mutating func select(_ value: SettingsCategory?) {
        if isSearching { scope = value }
        else if let value { category = value }
    }

    struct Section: Identifiable {
        let id: SettingsGroup
        let items: [SettingsItem]
    }

    struct Results {
        let sections: [Section]
        let counts: [SettingsCategory: Int]
        let selected: SettingsCategory?
        var total: Int { counts.values.reduce(0, +) }
        var items: [SettingsItem] { sections.flatMap(\.items) }
        var showsLimits: Bool { sections.contains { $0.id == .limits } }
    }

    func results(excludedApps: [ClipboardCaptureFilters.Application] = [], folderName: String? = nil,
                 deviceName: String? = nil) -> Results {
        var counts: [SettingsCategory: Int] = [:]
        var sections: [Section] = []
        for group in SettingsGroup.allCases {
            if !isSearching {
                guard group.category == category else { continue }
                #if PASKET_DIRECT
                // Outside search, Updates is a footer action.
                if group == .updates { continue }
                #endif
                sections.append(Section(id: group, items: group.items))
                continue
            }

            let matches = group.items.filter { item in
                var text = [group.category.rawValue, group.category.keywords, group.rawValue,
                            item.rawValue, item.keywords].joined(separator: " ")
                if item == .excludedApps {
                    for app in excludedApps { text += " \(app.name) \(app.bundleIdentifier)" }
                }
                if item == .folder, let folderName { text += " \(folderName)" }
                if item == .sync, let deviceName { text += " \(deviceName)" }
                return terms.allSatisfy { text.localizedStandardContains($0) }
            }
            guard !matches.isEmpty else { continue }
            counts[group.category, default: 0] += matches.count
            sections.append(Section(id: group, items: matches))
        }
        // Removing an excluded app can eliminate the last match in a scoped category.
        let selected = isSearching ? scope.flatMap { counts[$0] == nil ? nil : $0 } : category
        if let selected, isSearching { sections.removeAll { $0.id.category != selected } }
        return Results(sections: sections, counts: counts, selected: selected)
    }
}
