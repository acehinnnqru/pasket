#!/usr/bin/env python3
"""Build and drive Pasket's isolated macOS Release benchmark."""

import argparse
import ctypes
import datetime
import json
import math
import os
from pathlib import Path
import plistlib
import statistics
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
DERIVED = ROOT / ".build/BenchmarkDerivedData"
APP = DERIVED / "Build/Products/Release/pasket.app/Contents"
BUNDLE = "com.acehinnnqru.pasket.benchmark"


def build():
    subprocess.run([
        "xcodebuild", "-quiet", "-project", "pasket.xcodeproj", "-scheme", "pasket",
        "-configuration", "Release", "-derivedDataPath", DERIVED, "CODE_SIGNING_ALLOWED=NO",
        "SWIFT_ACTIVE_COMPILATION_CONDITIONS=PASKET_BENCHMARK", f"PRODUCT_BUNDLE_IDENTIFIER={BUNDLE}",
        "INFOPLIST_KEY_CFBundleDisplayName=Pasket Benchmark", "build",
    ], check=True, cwd=ROOT)
    info = plistlib.loads((APP / "Info.plist").read_bytes())
    if info["CFBundleIdentifier"] != BUNDLE:
        raise RuntimeError("Refusing to launch a non-benchmark bundle")
    return info["CFBundleShortVersionString"]


def run(count, launches, samples):
    # Use the same boot-relative clock on both sides of exec, including on Python 3.9.
    ticks = ctypes.CDLL(None).mach_absolute_time
    ticks.restype = ctypes.c_uint64
    metrics = {}
    print(f"{count:,} items, {launches} launches, {samples} measured iterations", flush=True)
    with tempfile.TemporaryDirectory(prefix="pasket-bench-") as directory:
        report = Path(directory) / "metrics.json"
        for mode in ["seed"] + ["launch"] * (launches - 1) + ["suite"]:
            env = dict(os.environ, PASKET_BENCH_DIR=directory, PASKET_BENCH_MODE=mode,
                       PASKET_BENCH_COUNT=str(count), PASKET_BENCH_SAMPLES=str(samples))
            env["PASKET_BENCH_TICKS"] = str(ticks())
            subprocess.run([APP / "MacOS/pasket"], env=env, check=True, timeout=180 + samples * 120)
            for name, values in json.loads(report.read_text()).items():
                if not values or not all(math.isfinite(x) and x >= 0 for x in values):
                    raise ValueError(f"Invalid observations for {name}")
                metrics.setdefault(name, []).extend(values)
            report.unlink()
    for name, values in metrics.items():
        if name.startswith("launch.") or name == "memory.launch.MiB":
            expected = launches
        elif name.startswith(("memory.", "idle.")):
            expected = 1
        else:
            expected = samples
        if len(values) != expected:
            raise ValueError(f"{name} has {len(values)} observations, expected {expected}")
    return metrics


def summary(values):
    n = len(values)
    return dict(n=n, median=statistics.median(values), max=max(values),
                p95=sorted(values)[math.ceil(n * .95) - 1] if n >= 20 else None)


def describe(metrics):
    print(f"{'Metric':<36} {'n':>4} {'median':>10} {'p95':>10} {'max':>10} {'CPU ms¹':>10}")
    rows = {name: summary(values) for name, values in sorted(metrics.items())}
    for name, row in rows.items():
        if name.endswith(".cpu_ms"):
            continue
        p95 = "-" if row["p95"] is None else f'{row["p95"]:.3f}'
        cpu = rows.get(name.removesuffix(".ms") + ".cpu_ms")
        cpu = f'{cpu["median"]:.3f}' if cpu else "-"
        print(f'{name:<36} {row["n"]:4} {row["median"]:10.3f} {p95:>10} {row["max"]:10.3f} {cpu:>10}')
    print("¹ Median process CPU time. P95 requires at least 20 samples.", flush=True)
    return rows


def output(*args):
    return subprocess.check_output(args, cwd=ROOT, text=True).strip()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sizes", type=int, nargs="+", default=[2026, 10000])
    parser.add_argument("--launches", type=int, default=5)
    parser.add_argument("--samples", type=int, default=20)
    parser.add_argument("--output", type=Path, default=ROOT / ".build/benchmark.json")
    args = parser.parse_args()
    if min(args.sizes) < 100 or len(set(args.sizes)) != len(args.sizes):
        parser.error("use distinct history sizes of at least 100")
    if min(args.launches, args.samples) < 1:
        parser.error("launches and samples must be positive")
    print("Building the unsigned Release benchmark. Pasket windows will briefly take focus.", flush=True)
    report = {
        "version": build(),
        "date": datetime.datetime.now().astimezone().isoformat(),
        "revision": output("git", "rev-parse", "HEAD"),
        "dirty": bool(output("git", "status", "--porcelain")),
        # Include the candidate index and the query that applies it to the matcher.
        "search_sources": {name: output("git", "hash-object", f"pasket/{name}")
                           for name in ("ClipboardSearch.swift", "ClipboardDatabase.swift",
                                        "ClipboardSearchIndex.swift", "ClipboardPersistence.swift")},
        "macOS": output("sw_vers", "-productVersion"),
        "xcode": output("xcodebuild", "-version"),
        "cpu": output("sysctl", "-n", "machdep.cpu.brand_string"),
        "ram_bytes": int(output("sysctl", "-n", "hw.memsize")),
        "results": {},
    }
    for size in args.sizes:
        metrics = run(size, args.launches, args.samples)
        report["results"][size] = dict(summary=describe(metrics), samples=metrics)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(report, indent=2) + "\n")
    print(args.output)


if __name__ == "__main__":
    main()
