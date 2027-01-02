// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "PasketCore",
    platforms: [.macOS("26.0")],
    targets: [
        .target(
            name: "PasketCore",
            path: "pasket",
            exclude: ["ApplicationController.swift", "HistoryWindows.swift", "ContentView.swift", "HistoryTimelineView.swift", "HistoryManagementView.swift", "ClipboardPinView.swift", "MyApp.swift",
                      "ClipboardShareView.swift", "PasketWindowViews.swift", "ShortcutSettingsView.swift", "HistoryStatisticsView.swift", "PasketToastView.swift", "Assets.xcassets", "pasket.entitlements"],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        .testTarget(name: "PasketCoreTests", dependencies: ["PasketCore"],
                    swiftSettings: [.defaultIsolation(MainActor.self)])
    ],
    swiftLanguageModes: [.v5]
)
