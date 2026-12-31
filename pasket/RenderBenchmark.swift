#if PASKET_BENCHMARK
import AppKit
import Carbon.HIToolbox
import OSLog
import QuartzCore
import ScreenCaptureKit

/// The benchmark hooks observe the real SwiftUI views without invalidating them.
@MainActor
final class RenderProbe: NSObject {
    static var active: RenderProbe?
    let appOnly = ProcessInfo.processInfo.environment["PASKET_BENCH_APP_ONLY"] == "1"
    var scroll: ((CGFloat) -> Void)?
    var offset: CGFloat = 0
    var panelBodies = 0
    var viewportBodies = 0
    var buttonBuilds = 0
    var actionDurationsMS: [Double] = []
    var matcherEvaluations = 0
    var searchChecks: [Int] = []
    var rowBodies = 0
    var previewBodies = 0
    private(set) var callbacks: [Double] = []
    private(set) var targets: [Double] = []
    var step: ((Double) -> Void)?

    func reset() {
        panelBodies = 0
        viewportBodies = 0
        buttonBuilds = 0
        actionDurationsMS.removeAll(keepingCapacity: true)
        searchChecks.removeAll(keepingCapacity: true)
        rowBodies = 0
        previewBodies = 0
        callbacks.removeAll(keepingCapacity: true)
        targets.removeAll(keepingCapacity: true)
    }

    @objc func tick(_ link: CADisplayLink) {
        sample(target: link.targetTimestamp)
    }

    func sample(target: Double? = nil) {
        let now = CACurrentMediaTime()
        callbacks.append(now)
        if let target { targets.append(target) }
        step?(now)
    }
}

/// Only inspect the window server's timestamps for this process's test window.
/// Keep buffers off the main thread and never retain or encode their pixels.
private nonisolated final class WindowFrames: NSObject, SCStreamOutput {
    private let queue = DispatchQueue(label: "PasketBenchmark.window")
    private var times: [Double] = []
    private let secondsPerTick: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return Double(info.numer) / Double(info.denom) / 1e9
    }()

    func start(_ window: NSWindow, fps: Int) async throws -> SCStream {
        let number = await window.windowNumber
        let content = try await SCShareableContent.currentProcess
        guard let own = content.windows.first(where: {
            $0.windowID == number && $0.owningApplication?.processID == getpid()
        }) else { throw CocoaError(.fileNoSuchFile) }
        let config = SCStreamConfiguration()
        config.width = 160
        config.height = 120
        config.showsCursor = false
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
        let stream = SCStream(filter: SCContentFilter(desktopIndependentWindow: own),
                              configuration: config, delegate: nil)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await stream.startCapture()
        return stream
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen,
              let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                          as? [[SCStreamFrameInfo: Any]])?.first,
              info[.status] as? Int == SCFrameStatus.complete.rawValue,
              let time = info[.displayTime] as? UInt64 else { return }
        let seconds = Double(time) * secondsPerTick
        if seconds > (times.last ?? 0) { times.append(seconds) }
    }

    func readings() -> [Double] { queue.sync { times } }
}

private struct RenderSample: Encodable {
    let start, end: Double
    let callbacks, targets: [Double]
    let actions: Int
    let buttonBuilds: Int
    let actionDurationsMS: [Double]
    let searchChecks: [Int]
    let bodies: [String: Int]
    let offset: Double
}

private struct RenderRun: Encodable {
    let pid: Int32
    let appOnly: Bool
    let maxFPS: Int
    let show, flushed: Double
    let firstCallback: Double
    let calibration: [Double]
    let panelFrames, previewFrames: [Double]
    let samples: [String: RenderSample]
}

extension AppBenchmark {
    fileprivate func renderScenario(_ name: StaticString, probe: RenderProbe, panel: NSWindow,
                                    seconds: Int, work: (Double) async throws -> Int) async throws -> RenderSample {
        try await Task.sleep(for: .milliseconds(250))
        func ready() -> Bool {
            panel.isVisible && (probe.appOnly || panel.isKeyWindow)
                && (panel === controller.benchmarkPanel ? store.isPresented : controller.benchmarkManagement?.loading == false)
        }
        try check(ready(), "Panel focus before \(name)")
        let poster = HistoryPerformance.signposter
        probe.reset()
        let signpost = poster.beginInterval(name, id: poster.makeSignpostID())
        let start = CACurrentMediaTime()
        let actions = try await work(start + Double(seconds))
        probe.step = nil
        let end = CACurrentMediaTime()
        poster.endInterval(name, signpost)
        try check(ready() && store.storageError == nil,
                  "Panel focus after \(name)")
        try check(actions > 0 && probe.callbacks.count > 2, "No display link or actions in \(name)")
        print("  \(name)  \(actions) actions, \(probe.callbacks.count) callbacks")
        fflush(stdout)
        return RenderSample(start: start, end: end, callbacks: probe.callbacks, targets: probe.targets,
                            actions: actions, buttonBuilds: probe.buttonBuilds, actionDurationsMS: probe.actionDurationsMS,
                            searchChecks: probe.searchChecks,
                            bodies: ["panel": probe.panelBodies, "viewport": probe.viewportBodies,
                                     "row": probe.rowBodies, "preview": probe.previewBodies],
                            offset: probe.offset)
    }

    // Drive the native clip view so the measurement doesn't include a SwiftUI
    // ScrollPosition write for every timer tick. No focus or frame capture.
    private func compareScrolling(seconds: Int) async throws {
        func timeline(in view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView, let document = scroll.documentView,
               document.bounds.height > 3_200 { return scroll }
            return view.subviews.lazy.compactMap { timeline(in: $0) }.first
        }

        var results: [String: RenderSample] = [:]
        for management in [false, true] {
            let probe = RenderProbe()
            RenderProbe.active = probe
            if management { controller.showManagement() } else { controller.showPanel() }
            let deadline = ContinuousClock.now + .seconds(10)
            while management && controller.benchmarkManagement?.loading != false && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            try await Task.sleep(for: .milliseconds(500))
            let window = management ? NSApp.windows.first { $0.title == "Pasket Management" } : controller.benchmarkPanel
            guard let window, let root = window.contentView, let scroll = timeline(in: root),
                  let document = scroll.documentView else { throw CocoaError(.coderValueNotFound) }
            let range = min(3_200, document.bounds.height - scroll.contentView.bounds.height)
            let name = management ? "management" : "timeline"
            results[name] = try await renderScenario("Native Scroll", probe: probe, panel: window, seconds: seconds) { end in
                let timer = DispatchSource.makeTimerSource(queue: .main)
                timer.schedule(deadline: .now(), repeating: .nanoseconds(8_333_333))
                var peak: CGFloat = 0
                timer.setEventHandler {
                    let start = CACurrentMediaTime()
                    let distance = (start - (end - Double(seconds))) * 2_400
                    let y = range - abs(range - distance.truncatingRemainder(dividingBy: 2 * range))
                    probe.sample()
                    scroll.contentView.scroll(to: CGPoint(x: 0, y: y))
                    scroll.reflectScrolledClipView(scroll.contentView)
                    window.displayIfNeeded()
                    CATransaction.flush()
                    probe.actionDurationsMS.append((CACurrentMediaTime() - start) * 1_000)
                    peak = max(peak, probe.offset)
                }
                timer.resume()
                defer { timer.cancel() }
                try await Task.sleep(for: .seconds(seconds))
                try check(peak > 300 && probe.viewportBodies > 0 && probe.rowBodies > 0, "Scrolling " + name)
                return probe.callbacks.count
            }
            if management { window.close() } else { controller.hidePanel(restorePreviousApplication: false) }
        }
        try JSONEncoder().encode(results).write(to: directory.appending(path: "render.json"), options: .atomic)
    }

    func render(seconds: Int) async throws {
        guard let panel = controller.benchmarkPanel, let probe = RenderProbe.active else {
            throw CocoaError(.coderValueNotFound, userInfo: [NSLocalizedDescriptionKey: "Missing benchmark panel"])
        }
        defer { RenderProbe.active = nil }
        if probe.appOnly && ProcessInfo.processInfo.environment["PASKET_BENCH_SCROLL_ONLY"] == "1" {
            try await compareScrolling(seconds: seconds)
            return
        }
        let appOnly = probe.appOnly
        // Acquire focus before warm-up so the nonactivating panel doesn't
        // have to borrow it from another app for the full set of scenarios.
        if !appOnly { NSApp.activate() }
        controller.showPanel()
        try await Task.sleep(for: .milliseconds(300))
        guard let screen = panel.screen else { throw CocoaError(.coderValueNotFound, userInfo: [NSLocalizedDescriptionKey: "No display for panel"]) }
        let fps = max(1, screen.maximumFramesPerSecond)
        var link: CADisplayLink?
        var timer: DispatchSourceTimer?
        defer { link?.invalidate(); timer?.cancel() }
        if appOnly {
            // Explicit diagnostic mode for a sleeping display. No presentation estimates.
            let source = DispatchSource.makeTimerSource(queue: .main)
            source.schedule(deadline: .now(), repeating: .nanoseconds(16_666_667))
            source.setEventHandler {
                probe.sample()
                panel.displayIfNeeded()
                panel.childWindows?.forEach { $0.displayIfNeeded() }
                CATransaction.flush()
            }
            timer = source
            source.resume()
        } else {
            let display = panel.displayLink(target: probe, selector: #selector(RenderProbe.tick(_:)))
            display.preferredFrameRateRange = CAFrameRateRange(minimum: Float(fps), maximum: Float(fps), preferred: Float(fps))
            display.add(to: .main, forMode: .common)
            link = display
        }
        let history = WindowFrames()
        let stream = appOnly ? nil : try await history.start(panel, fps: fps)
        try await Task.sleep(for: .milliseconds(500))
        let calibration = probe.targets
        try check(appOnly || calibration.count >= 5, "No display link callbacks. Unlock the Mac and wake the display")
        controller.hidePanel(restorePreviousApplication: false)
        try await Task.sleep(for: .milliseconds(350))
        probe.reset()
        let show = CACurrentMediaTime()
        controller.showPanel()
        panel.displayIfNeeded()
        CATransaction.flush()
        let flushed = CACurrentMediaTime()
        try await Task.sleep(for: .milliseconds(400))
        guard let first = probe.callbacks.first else { throw CocoaError(.coderValueNotFound, userInfo: [NSLocalizedDescriptionKey: "No callback after opening"]) }

        var results: [String: RenderSample] = [:]
        guard let scroll = probe.scroll else { throw CocoaError(.coderValueNotFound, userInfo: [NSLocalizedDescriptionKey: "Timeline did not register its scroll position"]) }
        let range = min(3_200, store.historyLayout().height - panel.frame.height)
        results["scroll"] = try await renderScenario("Render Scroll", probe: probe, panel: panel, seconds: seconds) { end in
            var steps = 0
            var peak: CGFloat = 0
            probe.step = { now in
                let distance = (now - (end - Double(seconds))) * 2_400
                scroll(range - abs(range - distance.truncatingRemainder(dividingBy: 2 * range)))
                peak = max(peak, probe.offset)
                steps += 1
            }
            try await Task.sleep(for: .seconds(seconds))
            try check(peak > 300 && probe.viewportBodies > 0, "Scrolling the Timeline viewport")
            return steps
        }
        scroll(0)
        try await Task.sleep(for: .milliseconds(200))
        await store.flush()
        results["keyboard"] = try await renderScenario("Render Keyboard", probe: probe, panel: panel, seconds: seconds) { end in
            var steps = 0
            var down = true
            while CACurrentMediaTime() < end {
                guard let index = store.resultReferences.firstIndex(where: { $0.id == store.selectedID }) else {
                    throw CocoaError(.coderValueNotFound, userInfo: [NSLocalizedDescriptionKey: "Missing keyboard selection"])
                }
                if index >= 35 { down = false }
                if index == 0 { down = true }
                let key = down ? "\u{f701}" : "\u{f700}"
                guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.function, .numericPad],
                    timestamp: CACurrentMediaTime(), windowNumber: panel.windowNumber, context: nil, characters: key,
                    charactersIgnoringModifiers: key, isARepeat: steps > 0, keyCode: UInt16(down ? kVK_DownArrow : kVK_UpArrow))
                else { throw CocoaError(.coderValueNotFound, userInfo: [NSLocalizedDescriptionKey: "Failed to create arrow key event"]) }
                let start = CACurrentMediaTime()
                if appOnly {
                    store.moveSelection(by: down ? 1 : -1)
                } else {
                    NSApp.sendEvent(event)
                }
                probe.actionDurationsMS.append((CACurrentMediaTime() - start) * 1_000)
                let expected = index + (down ? 1 : -1)
                if store.selectedID != store.resultReferences[expected].id {
                    let actual = store.resultReferences.firstIndex { $0.id == store.selectedID }
                    try check(false, "Arrow key \(steps + 1) expected index \(expected), got \(actual ?? -1), panel key \(panel.isKeyWindow)")
                }
                steps += 1
                try await Task.sleep(for: .milliseconds(33))
            }
            return steps
        }
        results["search"] = try await renderScenario("Render Search", probe: probe, panel: panel, seconds: seconds) { end in
            var steps = 0
            while CACurrentMediaTime() < end {
                let broad = steps.isMultiple(of: 2)
                let query = broad ? "Project note" : "发布清单"
                probe.matcherEvaluations = 0
                let start = CACurrentMediaTime()
                store.query = query
                await store.flush()
                probe.actionDurationsMS.append((CACurrentMediaTime() - start) * 1_000)
                probe.searchChecks.append(probe.matcherEvaluations)
                let matches = broad ? store.matchingCount > count / 2 : store.matchingCount == (count + 19) / 20
                try check(store.query == query && matches,
                          "Search \(steps + 1) got \(store.matchingCount) matches, query unchanged \(store.query == query), panel key \(panel.isKeyWindow)")
                steps += 1
                try await Task.sleep(for: .milliseconds(20))
            }
            return steps
        }
        try await stream?.stopCapture()
        store.query = ""
        await store.flush()
        controller.appearance.keepTimelinePreviewOpen = true
        defer { controller.appearance.keepTimelinePreviewOpen = false }
        let images = store.items.filter { $0.image != nil }
        try check(images.count == 2, "Seeded images")
        store.select(images[0].id)
        try await Task.sleep(for: .milliseconds(500))
        guard let preview = panel.childWindows?.first(where: { $0.isVisible && $0 is NSPanel }) else {
            throw CocoaError(.coderValueNotFound, userInfo: [NSLocalizedDescriptionKey: "Missing preview panel"])
        }
        let detail = WindowFrames()
        let detailStream = appOnly ? nil : try await detail.start(preview, fps: fps)
        results["preview"] = try await renderScenario("Render Preview", probe: probe, panel: panel, seconds: seconds) { end in
            var steps = 0
            while CACurrentMediaTime() < end {
                let id = images[(steps + 1) % 2].id
                store.select(id)
                let deadline = ContinuousClock.now + .seconds(3)
                while store.previewID != id || store.previewImage == nil {
                    try check(ContinuousClock.now < deadline, "Preview image timeout")
                    try await Task.sleep(for: .milliseconds(3))
                }
                try check(preview.isVisible, "Preview panel hidden")
                steps += 1
                try await Task.sleep(for: .milliseconds(80))
            }
            try check(probe.previewBodies > 0, "Rendering the image preview")
            return steps
        }
        try await detailStream?.stopCapture()
        controller.hidePanel(restorePreviousApplication: false)
        let report = RenderRun(pid: getpid(), appOnly: appOnly, maxFPS: fps, show: show, flushed: flushed, firstCallback: first,
                               calibration: calibration, panelFrames: history.readings(), previewFrames: detail.readings(),
                               samples: results)
        try JSONEncoder().encode(report).write(to: directory.appending(path: "render.json"), options: .atomic)
    }
}
#endif
