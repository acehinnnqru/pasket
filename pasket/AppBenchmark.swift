#if PASKET_BENCHMARK
import AppKit
import QuartzCore

/// Runs inside the optimized menu-bar app. Only the benchmark build has this entry point.
@MainActor
final class AppBenchmark {
    let controller: ApplicationController
    let directory: URL
    let count: Int
    let samples: Int
    let board = NSPasteboard.withUniqueName()
    var store: ClipboardStore { controller.store }

    private let mode: String
    private let launchTicks: UInt64
    private var metrics: [String: [Double]] = [:]
    private var warmingUp = false

    init() {
        let env = ProcessInfo.processInfo.environment
        guard let id = Bundle.main.bundleIdentifier, id == "com.acehinnnqru.pasket.benchmark",
              let path = env["PASKET_BENCH_DIR"], URL(filePath: path).lastPathComponent.hasPrefix("pasket-bench-"),
              let mode = env["PASKET_BENCH_MODE"], ["seed", "launch", "suite", "render"].contains(mode),
              let count = Int(env["PASKET_BENCH_COUNT"] ?? ""), count >= 100,
              let samples = Int(env["PASKET_BENCH_SAMPLES"] ?? ""), samples > 0,
              let launchTicks = UInt64(env["PASKET_BENCH_TICKS"] ?? "") else {
            fputs("Run this build with python3 Benchmarks/run.py\n", stderr)
            exit(2)
        }
        self.mode = mode
        self.count = count
        self.samples = samples
        self.launchTicks = launchTicks
        directory = URL(filePath: path, directoryHint: .isDirectory)
        if mode == "seed" { UserDefaults.standard.removePersistentDomain(forName: id) }
        let setup = AppSetup(clipboardAllowed: { true }, pasteAllowed: { true })
        setup.finishShortcutSetup(hasShortcut: false, neverAskAgain: true)
        let store = ClipboardStore(directory: directory, pasteboard: board)
        // Keep the paste controller's timing and focus checks, with a synthetic destination.
        let paste = ClipboardPasteController(toasts: store.toasts, systemAccess: store.systemAccess,
            hasAccess: { true }, inputReleased: { _ in true }, hasKeyWindow: { false },
            clipboardChangeCount: { [board] in board.changeCount }, postPaste: { _, _ in true })
        controller = ApplicationController(store: store, setup: setup, pasteController: paste)
    }

    func run() async {
        do {
            if mode == "seed" {
                try await seed()
            } else {
                if mode == "render" { RenderProbe.active = RenderProbe() }
                try await launch()
                if mode == "suite" { try await exercise() }
                if mode == "render" { try await render(seconds: samples) }
                await controller.finishPendingWork()
                try check(store.storageError == nil, "Saving history")
                controller.shortcuts.stop()
            }
            board.releaseGlobally()
            try JSONEncoder().encode(metrics).write(to: directory.appending(path: "metrics.json"), options: .atomic)
            exit(0)
        } catch {
            board.releaseGlobally()
            fputs("Benchmark failed: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }

    func check(_ condition: Bool, _ operation: String) throws {
        if !condition {
            let reason = store.storageError ?? store.copyError ?? store.notice ?? "unexpected result"
            throw NSError(domain: "PasketBenchmark", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "\(operation): \(reason)"])
        }
    }

    private func record(_ metric: String, _ value: Double) {
        if !warmingUp { metrics[metric, default: []].append(value) }
    }

    private func usage() -> rusage {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return usage
    }

    private func cpuMS() -> Double {
        let r = usage()
        return Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) * 1_000
            + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1_000
    }

    func measure<T>(_ name: String, _ body: () async throws -> T) async throws -> T {
        let cpu = cpuMS()
        let start = DispatchTime.now().uptimeNanoseconds
        let result = try await body()
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
        let consumed = cpuMS() - cpu
        try check(store.storageError == nil, name)
        record(name + ".ms", elapsed)
        record(name + ".cpu_ms", consumed)
        return result
    }

    private func footprint(_ phase: String) throws {
        var info = task_vm_info_data_t()
        var size = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &size)
            }
        }
        try check(result == KERN_SUCCESS, "Reading physical footprint")
        record("memory.\(phase).MiB", Double(info.phys_footprint) / 1_048_576)
    }

    private func launch() async throws {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        func sinceSpawn() -> Double {
            Double(mach_absolute_time() - launchTicks) * Double(timebase.numer) / Double(timebase.denom) / 1e6
        }
        record("launch.delegate.ms", sinceSpawn())
        try check(NSScreen.main != nil, "A logged-in macOS desktop is required")
        controller.start()
        record("launch.show_return.ms", sinceSpawn())
        await controller.benchmarkStartup?.value
        try displayPanel()
        record("launch.history_ready.ms", sinceSpawn())
        try check(store.totalCount == count && store.selectedItem != nil && !store.isLoading, "History startup")
        try footprint("launch")
        controller.hidePanel(restorePreviousApplication: false)
    }

    private func displayPanel() throws {
        guard let panel = controller.benchmarkPanel, panel.isVisible && store.isPresented else {
            throw NSError(domain: "PasketBenchmark", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "History panel lost focus during measurement"])
        }
        panel.displayIfNeeded()
        CATransaction.flush()
    }

    private func exercise() async throws {
        try await Task.sleep(for: .seconds(1))
        let start = DispatchTime.now().uptimeNanoseconds
        let cpu = cpuMS()
        try await Task.sleep(for: .seconds(5))
        let elapsedMS = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
        record("idle.cpu_percent", (cpuMS() - cpu) * 100 / elapsedMS)
        try footprint("idle")

        try await phase("timeline") { _ in try await panel() }
        try await phase("windows") { _ in try await windows() }
        try await phase("history") { _ in try await history() }
        try await phase("search") { _ in try await search() }
        try await phase("clipboard", clipboard)
        try await phase("images", images)
        record("memory.peak_rss.MiB", Double(usage().ru_maxrss) / 1_048_576)
    }

    private func phase(_ name: String, _ iteration: (Int) async throws -> Void) async throws {
        print("  \(name)")
        fflush(stdout)
        for i in 0...samples {
            warmingUp = i == 0
            try await iteration(i)
            try check(store.storageError == nil && store.totalCount == count, name)
        }
        try footprint(name)
    }

    private func panel() async throws {
        try await Task.sleep(for: .milliseconds(100))
        let revision = store.historyRevision
        try await measure("panel.timeline.reopen") {
            controller.showPanel()
            try displayPanel()
        }
        try check(!store.isSearching && store.historyRevision == revision, "Reusing history")
        try await Task.sleep(for: .milliseconds(150))
        try await measure("panel.timeline.move") {
            store.moveSelection(by: 1)
            await store.flush()
            try displayPanel()
        }
        try check(store.selectedID == store.resultReferences[1].id, "Moving selection")

        try await measure("search.timeline_hit") {
            store.query = "Project note"
            await store.flush()
            try displayPanel()
        }
        try check(store.matchingCount > count / 2 && store.matchingCount < count, "Timeline search")
        try await reopenAfterSearch("panel.timeline.after_search")

        store.query = "zzzzzzz"
        await store.flush()
        try displayPanel()
        try check(store.matchingCount == 0 && store.searchLevel == .fuzzy, "Timeline miss")
        try await reopenAfterSearch("panel.timeline.after_miss")

        guard let pin = try await measure("window.pin", { await controller.benchmarkPin() }), pin.isVisible else {
            throw CocoaError(.coderValueNotFound, userInfo: [NSLocalizedDescriptionKey: "Missing pin"])
        }
        pin.close()
    }

    private func reopenAfterSearch(_ metric: String) async throws {
        controller.hidePanel(restorePreviousApplication: false)
        try await Task.sleep(for: .milliseconds(100))
        try await measure(metric) {
            controller.showPanel()
            await store.flush()
            try displayPanel()
        }
        try check(store.query.isEmpty && store.matchingCount == count && store.selectedItem != nil
                  && store.selectedID == store.resultReferences.first?.id, "Restoring history")
    }

    private func windows() async throws {
        for (title, action) in [("Settings", controller.showSettings), ("Statistics", controller.showStatistics),
                                ("Management", controller.showManagement)] {
            let window = try await measure("window." + title.lowercased()) {
                action()
                let deadline = ContinuousClock.now + .seconds(10)
                while ContinuousClock.now < deadline {
                    if let window = NSApp.windows.first(where: { $0.title == "Pasket " + title && $0.isVisible }),
                       title != "Management" || controller.benchmarkManagement?.loading == false {
                        window.displayIfNeeded()
                        CATransaction.flush()
                        return window
                    }
                    try await Task.sleep(for: .milliseconds(1))
                }
                throw CocoaError(.coderValueNotFound, userInfo: [NSLocalizedDescriptionKey: "Timeout opening " + title])
            }
            if title == "Management" {
                try check(controller.benchmarkManagement?.references.count == count, "Management results")
            }
            window.close()
            try await Task.sleep(for: .milliseconds(100))
        }
    }
}
#endif
