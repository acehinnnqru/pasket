#!/usr/bin/env python3
"""Benchmark Timeline rendering on a logged-in Mac using the isolated Release app."""

import argparse
import ctypes
import datetime
import json
import math
import os
from pathlib import Path
import statistics
import subprocess
import tempfile

import metal
from run import APP, ROOT, build, output, summary


SCENES = ("scroll", "keyboard", "search", "preview")


def gaps(stamps):
    intervals = [b - a for a, b in zip(stamps, stamps[1:])]
    if not all(math.isfinite(t) for t in stamps) or any(t <= 0 for t in intervals):
        raise ValueError("Timestamps must be finite and strictly increasing")
    return intervals


def cadence(times, period=None):
    values = gaps(times)
    if not values:
        return None
    ordered = sorted(values)
    n = len(values)
    result = dict(intervals=n, hz=n / sum(values), median_ms=statistics.median(values) * 1000,
                  p95_ms=ordered[math.ceil(n * .95) - 1] * 1000 if n >= 20 else None,
                  p99_ms=ordered[math.ceil(n * .99) - 1] * 1000 if n >= 100 else None,
                  worst_ms=ordered[-1] * 1000)
    if period:
        # Count missed opportunities only for continuously driven work.
        late = sum(t >= 1.5 * period for t in values)
        missed = sum(max(0, math.floor(t / period + .5) - 1) for t in values)
        result.update(long_gap_percent=100 * late / n, estimated_missed=missed,
                      estimated_missed_percent=100 * missed / (n + missed))
    return result


def summarize(raw):
    app_only = raw["appOnly"]
    period = 1/60 if app_only else statistics.median(gaps(raw["calibration"]))
    if set(raw["samples"]) != set(SCENES):
        raise ValueError("Incomplete render run")
    show = raw["show"]
    first = next((t for t in raw["panelFrames"] if show <= t < raw["samples"]["scroll"]["start"]), None)
    result = dict(budget_ms=period*1000, show_to_flush_ms=(raw["flushed"]-show)*1000,
                  first_window_frame_ms=(first-show)*1000 if first else None, scenes={})
    if not app_only:
        result["first_display_callback_ms"] = (raw["firstCallback"]-show) * 1000
    for name in SCENES:
        sample = raw["samples"][name]
        start, end = sample["start"], sample["end"]
        callbacks = sample["callbacks"]
        if not (len(callbacks) >= 3 and start <= callbacks[0] < callbacks[-1] <= end
                and sample["actions"] > 0 and sum(sample["bodies"].values()) > 0):
            raise ValueError(f"Missing interaction or SwiftUI updates in {name}")
        scene = dict(seconds=end-start, actions=sample["actions"], body_evaluations=sample["bodies"],
                     main_callbacks=cadence(callbacks, period))
        if "buttonBuilds" in sample:
            scene["buttons_per_action"] = sample["buttonBuilds"] / sample["actions"]
        if name in ("keyboard", "search") and "actionDurationsMS" in sample:
            durations = sample["actionDurationsMS"]
            if len(durations) != sample["actions"] or not all(math.isfinite(t) and t >= 0 for t in durations):
                raise ValueError(f"Invalid action durations in {name}")
            scene["action_ms"] = summary(durations)
            if name == "search" and len(durations) > 1:
                scene["broad_ms"] = summary(durations[::2])
                scene["narrow_ms"] = summary(durations[1::2])
                if "searchChecks" in sample:
                    checks = sample["searchChecks"]
                    if len(checks) != len(durations) or not all(isinstance(n, int) and n >= 0 for n in checks):
                        raise ValueError("Invalid matcher evaluation counts")
                    scene["broad_checks"] = summary(checks[::2])
                    scene["narrow_checks"] = summary(checks[1::2])
        if not app_only:
            frames = raw["previewFrames" if name == "preview" else "panelFrames"]
            stamps = [t for t in frames if start <= t < end]
            scene["window_updates"] = cadence(stamps, period if name == "scroll" else None)
            scene["window_frame_count"] = len(stamps)
            if scene["window_updates"] is None:
                raise ValueError(f"No complete {name} frames. Check the display and window visibility.")
        result["scenes"][name] = scene
    return result


def scroll_summary(samples):
    scenes = {}
    for name in ("timeline", "management"):
        sample = samples[name]
        times = sample["actionDurationsMS"]
        callbacks = sample["callbacks"]
        if (len(times) != len(callbacks) or len(times) < 3 or not sample["bodies"]["row"]
                or not all(math.isfinite(t) and t >= 0 for t in times)):
            raise ValueError(f"Invalid native scroll sample for {name}")
        scenes[name] = dict(main_callbacks=cadence(callbacks, 1/120), update_ms=summary(times),
                            total_update_ms=sum(times), body_evaluations=sample["bodies"], actions=len(times))
    return dict(scenes=scenes)


def launch(count, seconds, app_only, gpu=False, scroll_only=False):
    ticks = ctypes.CDLL(None).mach_absolute_time
    ticks.restype = ctypes.c_uint64
    with tempfile.TemporaryDirectory(prefix="pasket-bench-") as directory:
        folder = Path(directory)
        trace = folder / "render.trace"
        for mode in ("seed", "render"):
            env = dict(PASKET_BENCH_DIR=directory, PASKET_BENCH_MODE=mode, PASKET_BENCH_COUNT=str(count),
                       PASKET_BENCH_SAMPLES=str(seconds), PASKET_BENCH_APP_ONLY=str(int(app_only)),
                       PASKET_BENCH_TICKS=str(ticks()), PASKET_BENCH_SCROLL_ONLY=str(int(scroll_only)))
            limit = 90 + 4 * seconds
            if gpu and mode == "render":
                # The full system trace adds unrelated instruments and expensive finalization.
                args = ["xcrun", "xctrace", "record", "--template", "Blank", "--no-prompt",
                        "--instrument", "GPU", "--instrument", "Points of Interest",
                        "--time-limit", f"{limit}s", "--output", trace]
                for key, value in env.items():
                    args.extend(["--env", key + "=" + value])
                subprocess.run(args + ["--launch", "--", APP.parent], check=True, timeout=limit + 60)
            else:
                subprocess.run([APP / "MacOS/pasket"], env=dict(os.environ, **env), check=True, timeout=limit)
        raw = json.loads((folder / "render.json").read_text())
        if scroll_only:
            return dict(summary=scroll_summary(raw), raw=raw)
        if raw["appOnly"] != app_only:
            raise ValueError("Unexpected render mode")
        if gpu:
            return metal.analyze(trace, raw["pid"], SCENES)
        return dict(summary=summarize(raw), raw=raw)


def describe(result):
    def fmt(number):
        return f"{number:.2f}" if number is not None else "-"
    print("                           Hz    P95 ms    P99 ms  worst ms    late %   missed %")
    for name, scene in result["summary"]["scenes"].items():
        for key in ("main_callbacks", "window_updates"):
            if key in scene:
                vals = scene[key]
                label = name + (" window" if key == "window_updates" else " main")
                print(f"{label:<19}" + "".join(f"{fmt(vals.get(k)):>10}" for k in
                      ("hz", "p95_ms", "p99_ms", "worst_ms", "long_gap_percent", "estimated_missed_percent")))
    print("SwiftUI body counts       actions    panel  viewport      row  preview")
    for name, scene in result["summary"]["scenes"].items():
        counts = scene["body_evaluations"]
        print(f"{name:<24}{scene['actions']:9}" + "".join(f"{counts[k]:9}" for k in
              ("panel", "viewport", "row", "preview")))
    for name, scene in result["summary"]["scenes"].items():
        if "action_ms" in scene:
            print(f"{name} buttons/action: {scene['buttons_per_action']:.2f}")
            for key in ("action_ms", "broad_ms", "narrow_ms"):
                if key in scene:
                    times = scene[key]
                    print(f"  {key} median {times['median']:.3f}, P95 {fmt(times['p95'])}")
            if "broad_checks" in scene:
                print(f"  Matcher calls per query (median)  broad {scene['broad_checks']['median']:g}, "
                      f"narrow {scene['narrow_checks']['median']:g}")
    if "show_to_flush_ms" not in result["summary"]:
        for name, scene in result["summary"]["scenes"].items():
            print(f"{name} update P95 {fmt(scene['update_ms']['p95'])} ms, total {scene['total_update_ms']:.0f} ms")
        return
    print("Reopen to flush (ms):", fmt(result["summary"]["show_to_flush_ms"]))
    print("First window frame (ms):", fmt(result["summary"]["first_window_frame_ms"]), flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sizes", type=int, nargs="+", default=[2026, 10000])
    parser.add_argument("--seconds", type=int, default=6, help="minimum seconds per scenario")
    parser.add_argument("--gpu", action="store_true", help="repeat separately with the Instruments GPU trace")
    parser.add_argument("--app-only", action="store_true", help="use a 60 Hz main timer, no window frame capture")
    parser.add_argument("--scroll-only", action="store_true", help="compare native scrolling in both windows on a 120 Hz timer")
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    if min(args.sizes) < 100 or len(set(args.sizes)) != len(args.sizes) or args.seconds < 1:
        parser.error("use unique sizes of at least 100 and a positive duration")
    if args.scroll_only:
        if args.gpu:
            parser.error("--scroll-only measures main-thread work only")
        args.app_only = True
    if not args.app_only:
        cg = ctypes.CDLL("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics")
        if cg.CGDisplayIsAsleep(cg.CGMainDisplayID()) or not cg.CGDisplayIsActive(cg.CGMainDisplayID()):
            parser.error("Wake the display and unlock the Mac, or use --app-only for main-thread diagnostics")
    filename = "scroll.json" if args.scroll_only else "render-app.json" if args.app_only else "render.json"
    path = args.output or ROOT / ".build" / filename
    path.parent.mkdir(parents=True, exist_ok=True)
    focus = "The benchmark takes keyboard focus." if not args.app_only else "App-only diagnostics."
    print(f"Building unsigned Release. {focus}", flush=True)
    report = dict(version=build(), revision=output("git", "rev-parse", "HEAD"),
                  dirty=bool(output("git", "status", "--porcelain")),
                  date=datetime.datetime.now().astimezone().isoformat(), seconds=args.seconds,
                  cpu=output("sysctl", "-n", "machdep.cpu.brand_string"),
                  macOS=output("sw_vers", "-productVersion"), xcode=output("xcodebuild", "-version"),
                  mode="scroll" if args.scroll_only else "app-only" if args.app_only else "display", results={})
    for count in args.sizes:
        print(f"{count:,} items, {report['mode']}", flush=True)
        result = launch(count, args.seconds, args.app_only, scroll_only=args.scroll_only)
        report["results"][count] = result
        describe(result)
        path.write_text(json.dumps(report, indent=2, allow_nan=False) + "\n")
    if args.gpu:
        for count, result in report["results"].items():
            print(f"Tracing GPU work for {count:,} items", flush=True)
            result["metal"] = launch(count, args.seconds, args.app_only, gpu=True)
            print(result["metal"], flush=True)
            path.write_text(json.dumps(report, indent=2, allow_nan=False) + "\n")
    print(path)


if __name__ == "__main__":
    main()
