# Timeline rendering benchmarks

Run from the repository root on an unlocked Mac with Xcode selected. Leave
the keyboard and pointer alone, keep both windows visible on the same
display, and use the same refresh settings, power mode and appearance for
comparisons. The driver uses the [isolated Release app and synthetic
fixtures](README.md#fixtures-and-boundaries). The default run takes keyboard focus.
Run one driver at a time. The display test requests app activation during
warm-up. Losing focus can close the panel and reset an active search.
The driver rejects interrupted samples. Use `--sizes 10000` with a separate
output path to repeat just the stress case.

```sh
python3 Benchmarks/render.py
python3 Benchmarks/render.py --gpu
python3 Benchmarks/render.py --seconds 12 --output .build/render-display-12s.json
python3 Benchmarks/render.py --sizes 200 --seconds 2 --output .build/frames-smoke.json
python3 Benchmarks/render.py --app-only --gpu
python3 -B -m unittest discover -s Benchmarks
```

By default, each history size (2,026 and 10,000) runs in a fresh process.
Each workload runs for at least six seconds with a settling period before
measurement. The driver writes raw timestamps, action and body counts,
environment details and summaries to `.build/render.json`. The optional
`--app-only` run has a separate default output, `.build/render-app.json`.
Keep modes, sizes and durations consistent when comparing revisions. Use
`--seconds 12` or longer if the default run has too few frames for P99.

## Comparing Timeline and Management

Run `python3 Benchmarks/render.py --scroll-only` for an isolated comparison of
both scroll views. Use `--sizes 2026 --seconds 6` for one fixture. This mode
writes `.build/scroll.json` and leaves keyboard focus alone. Run it separately
from GPU tracing.

The driver moves each native clip view at 2,400 points per second, reversing
at a depth of 3,200 points. A 120 Hz main-queue timer drives both windows.
The main callback statistics measure the timer cadence. A long interval
lasts at least 12.5 ms. `update_ms` covers each scroll request through
`displayIfNeeded()` and the Core Animation transaction flush.
`total_update_ms` sums that synchronous work over the scene. Compare equal
durations and check the number of callbacks as well as the P95. Background
work and work between callbacks fall outside that sum. This mode provides
no window FPS or displayed frame counts.

## What the app does

- **Scroll.** Move the real SwiftUI scroll position at 2,400 points per
  second between the top and a depth of up to 3,200 points. Check the
  observed viewport offset and ensure the viewport body updated.
- **Keyboard.** Send local up/down key events to the benchmark panel,
  reversing at index 35 and 0. Verify the selected ID after each event
  and wait 33 ms before continuing. No keystrokes go to other apps.
- **Search.** Alternate `Project note` and `发布清单`, wait for the store,
  verify the matching counts and allow 20 ms between completed searches.
  The search runs after scrolling and keyboard navigation, giving the
  in-memory index time to warm up. The benchmark never waits for it.
- **Preview.** Pin the Timeline detail window and alternate between two
  generated 1280 × 720 images. Wait for the expected preview ID and image
  and allow 80 ms before switching again. Verify that the preview panel
  stays visible and its image view updates.

## Reading the measurements

The display run samples the benchmark process's own Timeline window, then
the separate preview window for the preview scene. ScreenCaptureKit uses
the window number and owning PID. Only the timestamps of complete frames
are retained. No screen images, user history or video are written to disk.

- **Window updates.** `window_updates.hz` is the observed update rate over
  the span from the first to last complete frame in the scene. For continuous
  scrolling, this is the observed window FPS. For the other scenes, a static
  image between actions can produce a long gap. Their window gap statistics
  include this idle time, so only scrolling reports estimated missed window
  updates. Capture delivery and variable refresh can affect these estimates.
- **First frame.** `first_window_frame_ms` measures a warm reopen from
  `showPanel()` entry to the first complete window frame timestamp after
  that call. This is one observation per process. It can include the initial
  fade. It does not establish when a physical screen finished scanning out.
  The time to submit the display update and the first display-link callback
  are recorded separately. Missing window observations are never filled
  with callbacks. A scene with fewer than two complete frames fails.
- **Main thread.** `main_callbacks` measures the intervals between actual
  calls on the main run loop. The display run uses the panel's CADisplayLink.
  The nominal budget is the median target interval in a half-second
  calibration. A long gap lasts at least 1.5 budgets. Estimated misses per
  gap equal the nearest whole number of budgets minus one, floored at zero.
  Missed percentage divides these misses by observed intervals plus misses.
  The P95 and P99 use nearest rank and require 20 and 100 intervals respectively.
- **SwiftUI.** `body_evaluations` counts evaluations of ContentView, the
  viewport, HistoryRow and ClipboardImagePreview. One update can evaluate
  many row bodies. `buttons_per_action` counts calls to the history button
  builder divided by completed actions. SwiftUI can reuse a row body after
  rebuilding the button around it. Neither count measures GPU draws.
- **Action time.** `action_ms` measures synchronous event dispatch for an
  arrow key, or the direct selection call in app-only mode. For search it
  measures query assignment through `store.flush()`, including the wait for
  results and selection detail. `broad_ms` and `narrow_ms` separate the two
  alternating queries. These durations exclude the 33 and 20 ms pauses
  between actions. P95 requires 20 observations per group. An action may
  return before the corresponding frame appears.
- **Candidate checks.** `broad_checks` and `narrow_checks` count calls to the
  SQLite match function while reading result snapshots for each query.
  This includes all attempted search levels. A record can be checked more
  than once if the search expands. The count excludes summary and detail
  reads. Older runs without this probe omit both measurements.
- **GPU.** `--gpu` repeats the workloads using the GPU and Points of Interest
  instruments after the timing runs. The driver matches scene signposts and
  active Metal intervals to the benchmark PID, clips to each scene and merges
  overlapping channels. `active_ms` is the union duration and `active_percent`
  is its share of the traced scene. These exclude WindowServer work and
  cannot establish per-frame composition cost. A null value means no active
  intervals were attributed to that PID in the scene. The temporary trace
  and XML exports are deleted after processing.
- **App-only diagnostics.** This mode works without display refresh callbacks.
  It drives a 60 Hz main-queue timer, requests display updates and flushes
  transactions. It shows the panel without requesting keyboard focus and
  calls the store's selection action directly.
  Callback gaps describe main-thread availability under this workload.
  Window FPS, displayed-frame drops and first visible frame time are
  unavailable. The app still creates windows and runs SwiftUI.

## Shared timeline scrolling on December 31, 2026

Compared `3e1b7b5` plus the scroll driver with the shared timeline using
`python3 Benchmarks/render.py --scroll-only --seconds 6`. Each size ran
once per unsigned Release build on an Apple M1 Max with macOS 27.3.1
and Xcode 27.1. Long gaps are main-queue callback intervals of at least
12.5 ms. Each cell shows the baseline followed by the shared implementation.

| Items | Window | Callbacks | Update P95 (ms) | Long gaps | Total update (ms) |
|---:|---|---:|---:|---:|---:|
| 2,026 | Timeline | 714 → 720 | 12.99 → 9.91 | 12.48% → 0.56% | 2,246 → 2,271 |
| 2,026 | Management | 686 → 719 | 15.97 → 11.60 | 17.37% → 2.09% | 2,744 → 2,736 |
| 10,000 | Timeline | 719 → 721 | 13.32 → 9.87 | 14.21% → 0.56% | 2,287 → 2,249 |
| 10,000 | Management | 696 → 720 | 15.78 → 11.59 | 17.12% → 1.67% | 2,708 → 2,728 |

At 10,000 items the viewport updated 181 times in Timeline and 180 times in
Management, up from 121 and 123. Update P95 fell by about 26% in both windows.
Total synchronous work stayed within 2% of the baseline across both sizes.
These results cover the mixed fixture with two images. They do not measure
displayed frames or sustained scrolling through an image library.

## Search switching on December 30, 2026

Compared `7a0dd54` with the changes to result publication, row reuse and
candidate filtering. Both builds used unsigned Release 1.4.0 on an Apple
M1 Max with macOS 27.3.1 and Xcode 27.1. Each size ran once per build
with `python3 Benchmarks/render.py --app-only --seconds 8`. The times cover
query assignment through `store.flush()`. A separate display attempt
received complete window frames only during warm-up. These measurements
cannot establish window FPS or input-to-screen latency.

| Items | Queries | Median (ms) | P95 (ms) | Project note median (ms) | 发布清单 median (ms) | Buttons per query |
|---:|---:|---:|---:|---:|---:|---:|
| 2,026 | 88 → 139 | 68.10 → 35.94 | 74.31 → 38.23 | 67.96 → 36.57 | 68.15 → 33.28 | 39.88 → 16.27 |
| 10,000 | 56 → 102 | 129.86 → 55.78 | 133.71 → 68.08 | 113.90 → 63.10 | 130.75 → 48.18 | 42.71 → 16.29 |

At 10,000 items, the new probe counted a median of 8,000 matcher calls
for 7,998 title hits and 502 calls for 500 body hits. Both queries also
checked the two image rows. Row body evaluations per query fell from
27.12 to 14.62. Main-thread callback P99 went from 56.77 to 48.86 ms.

The [app suite](README.md) ran with `--sizes 10000 --launches 1 --samples 20`.
With the panel hidden, median time for a body hit was 137.33 → 64.44 ms
and a miss across all three search levels took 421.40 → 32.58 ms.
These store queries reused a warm index. Fresh persistence actors still
scan the database until the index is ready. The display state differed during
the window phases, so this comparison only reports hidden-panel search times.

The 10,000-item bitmaps occupy 2.45 MiB. The single process footprint
samples were 86.99 → 87.99 MiB at idle and 118.77 → 129.75 MiB
after the search phase, which also opens independent SQLite connections.
These samples include all app allocations.

## Navigation and search on December 30, 2026

The comparison used `python3 Benchmarks/render.py --app-only --seconds 8`
on an Apple M1 Max with macOS 27.3.1 and Xcode 27.1. Both unsigned Release
builds used the same timing and button probes. The control was `eb910a5`
with those probes and the same app-only focus behavior. Each size ran once
per build with the display asleep. Display attempts that lost focus or
lacked complete window frames were excluded.

| Items | Selection calls | Median (ms) | P95 (ms) | Buttons per call | Row bodies per call | Main P99 (ms) |
|---:|---:|---:|---:|---:|---:|---:|
| 2,026 | 226 → 228 | 0.543 → 0.058 | 0.594 → 0.075 | 39.54 → 2.58 | 2.59 → 2.58 | 33.32 → 31.96 |
| 10,000 | 213 → 235 | 2.461 → 0.058 | 2.698 → 0.078 | 40.45 → 2.62 | 2.61 → 2.62 | 34.19 → 30.90 |

Caching navigation offsets removed the per-key scan of the result order.
Projecting selection onto individual rows reduced button construction by
about 94% at both sizes. Row body counts per call stayed close to 2.6.
The selection timings cover the store call. The main queue continued to
show much longer gaps, and these runs cannot measure key-to-display delay.

| Items | Queries | Median (ms) | P95 (ms) | Project note median (ms) | 发布清单 median (ms) | Main P99 (ms) |
|---:|---:|---:|---:|---:|---:|---:|
| 2,026 | 84 → 89 | 73.41 → 67.84 | 77.11 → 74.34 | 71.26 → 67.77 | 74.01 → 67.86 | 54.70 → 55.09 |
| 10,000 | 47 → 55 | 151.15 → 129.98 | 167.23 → 136.07 | 135.84 → 113.83 | 162.82 → 130.74 | 59.30 → 59.23 |

At 10,000 items the median for the broad title query fell 16% and the
body query fell 20%. The matcher can stop decoding SQLite columns on a
title hit and reuses misses for repeated lines within a query. The fixture
repeats body text. The benefit can vary with the mix of titles and bodies.
Search completed more actions in eight seconds while main-queue P99
remained near 59 ms.

The separate [app suite](README.md) ran with `--sizes 10000 --launches 1
--samples 20`. Both panel scenarios ran with the display asleep. A run
with the display awake during the panel tests was excluded. Each measured
move starts at the first item after a warm reopen. It includes waiting for
selection detail, updating the panel and flushing the transaction. This
accounts for work outside the synchronous selection call measured above.

| Scenario | Median (ms) | P95 (ms) |
|---|---:|---:|
| First move after opening | 25.48 → 19.33 | 28.08 → 20.62 |
| Reopen after a search hit | 52.93 → 45.93 | 58.98 → 46.72 |
| Reopen after a miss | 56.09 → 48.85 | 59.67 → 50.59 |
| Broad query with panel update | 131.87 → 105.64 | 134.55 → 107.72 |
| Body query with panel hidden | 167.12 → 132.15 | 184.76 → 132.95 |
| No match across all three search levels | 448.06 → 408.47 | 484.49 → 415.62 |

## Scroll optimization on December 30, 2026

The before and after runs used the same Mac and display settings as the
[baseline](#display-baseline-on-december-30-2026), with 12 seconds per
scenario. Each size completed all four workloads. The optimized viewport
reuses rows while scrolling, moves its rendered range after consuming half
the overscan and tracks the exact visible bounds for keyboard navigation.
Pending hover requests update the preview delay separately from the panel.

| Items | Scroll FPS | Window P95 (ms) | Window P99 (ms) | Estimated missed updates | Main callbacks/s |
|---:|---:|---:|---:|---:|---:|
| 2,026 | 53.00 → 95.95 | 25.29 → 15.60 | 25.62 → 22.83 | 55.85% → 18.39% | 46.59 → 102.37 |
| 10,000 | 52.43 → 95.38 | 25.40 → 15.54 | 33.29 → 22.83 | 56.28% → 19.11% | 45.48 → 103.79 |

The window updated about 81–82% more often. Both sizes still fell short
of the calibrated 120 Hz. SwiftUI evaluated the panel body once per scroll
scenario, down from 547 and 531 times. The faster display link drove more
scroll commands in the same time, so total row body counts rose from 1,636
to 1,994 and 1,635 to 2,036. Per command they fell from 2.92 to 1.62 and
2.99 to 1.63 respectively.

The other scenarios also ran with the same delays and correctness checks.
For keyboard navigation the P99 window gap increased at both sizes even
as main-thread gaps decreased. These intervals include time between key
events and cannot establish input latency. Search and preview completed
similar numbers of actions. Each table compares one successful run per
size and build.

| Items | Scenario | Actions | Window P99 (ms) | Main P99 (ms) |
|---:|---|---:|---:|---:|
| 2,026 | keyboard | 337 → 339 | 41.98 → 50.19 | 53.10 → 30.19 |
| 2,026 | search | 114 → 118 | 75.04 → 74.09 | 54.94 → 54.16 |
| 2,026 | preview | 98 → 97 | 100.61 → 100.83 | 30.02 → 30.60 |
| 10,000 | keyboard | 316 → 322 | 42.18 → 50.23 | 67.93 → 30.05 |
| 10,000 | search | 65 → 68 | 164.90 → 160.74 | 58.33 → 54.74 |
| 10,000 | preview | 96 → 97 | 100.48 → 101.35 | 38.81 → 34.34 |

## Display baseline on December 30, 2026

The unsigned Release build used Pasket 1.4.0 at `d22dc34` plus the rendering
benchmark changes on an Apple M1 Max with macOS 27.3.1 and Xcode 27.1.
Each size ran in its own process with 12 seconds per scenario. The initial
six-second run had only 98 window intervals for search at 10,000 items.
The longer runs below had at least 225 intervals per scenario. Both requested
app activation before warm-up and passed focus, selection, search and preview
checks. Interrupted runs were excluded.

Both runs calibrated to 120 Hz (8.33 ms). The first three timings below
start at the same warm reopen. Each is a single observation per size.
The first window frame can precede the first main-thread callback.

| Items | Flush (ms) | First window frame (ms) | First callback (ms) | Scroll FPS | Estimated missed scroll updates |
|---:|---:|---:|---:|---:|---:|
| 2,026 | 87.13 | 104.71 | 139.86 | 53.00 | 55.85% |
| 10,000 | 69.08 | 91.51 | 108.84 | 52.43 | 56.28% |

Scroll rates differed by less than one FPS. Both were well below the
calibrated refresh rate. Miss estimates use that target and can include
capture and refresh scheduling effects. The window gap percentiles below
include pauses between actions. Main P99 measures callback gaps.

| Items | Scenario | Actions | Frames | Window P95 (ms) | Window P99 (ms) | Main P99 (ms) | Row bodies | Preview bodies |
|---:|---|---:|---:|---:|---:|---:|---:|---:|
| 2,026 | scroll | 560 | 635 | 25.29 | 25.62 | 27.45 | 1636 | 0 |
| 2,026 | keyboard | 337 | 654 | 33.45 | 41.98 | 53.10 | 1310 | 0 |
| 2,026 | search | 114 | 344 | 67.17 | 75.04 | 54.94 | 2976 | 0 |
| 2,026 | preview | 98 | 354 | 92.38 | 100.61 | 30.02 | 196 | 167 |
| 10,000 | scroll | 546 | 627 | 25.40 | 33.29 | 28.77 | 1635 | 0 |
| 10,000 | keyboard | 316 | 634 | 33.70 | 42.18 | 67.93 | 1244 | 0 |
| 10,000 | search | 65 | 226 | 162.16 | 164.90 | 58.33 | 1852 | 0 |
| 10,000 | preview | 96 | 382 | 91.54 | 100.48 | 38.81 | 192 | 173 |

Search throughput fell from 9.47 to 5.36 completed changes per second
at the larger size. Its P95 window gap grew from 67.17 to 162.16 ms.
This workload waits for each successful query and includes a 20 ms pause.
It measures repeated result changes, with no timing from physical input
to a displayed result. For a query with zero matches, see the separate
[search benchmark](SEARCH.md).

The separate six-second GPU traces ran before the warm-up activation
change. Only preview had Metal activity attributed to Pasket, with 3.77 ms
over 6.10 s at 2,026 items and 3.66 ms over 6.05 s at 10,000 items.
The other scenes had no attributed intervals. These results leave the
cost of WindowServer composition unknown.

## App-only run on December 30, 2026

The display was asleep during the Release run on the M1 Max with macOS
27.3.1 and Xcode 27.1. The table describes the main queue under a 60 Hz
timer with six seconds per workload. A long gap lasted at least 25 ms.
These measurements exclude the separate Metal trace runs.

| Items | Scenario | Actions | Main P95 (ms) | Main P99 (ms) | Long gaps | Row bodies | Preview bodies |
|---:|---|---:|---:|---:|---:|---:|---:|
| 2,026 | scroll | 345 | 19.31 | 21.59 | 0.58% | 931 | 0 |
| 2,026 | keyboard | 170 | 34.77 | 36.86 | 30.84% | 661 | 0 |
| 2,026 | search | 59 | 56.45 | 61.36 | 36.09% | 1561 | 0 |
| 2,026 | preview | 47 | 36.32 | 40.38 | 15.26% | 94 | 94 |
| 10,000 | scroll | 340 | 19.55 | 21.44 | 0.29% | 930 | 0 |
| 10,000 | keyboard | 161 | 31.97 | 36.99 | 31.90% | 624 | 0 |
| 10,000 | search | 34 | 56.43 | 63.96 | 17.91% | 974 | 0 |
| 10,000 | preview | 46 | 37.16 | 42.37 | 16.00% | 92 | 93 |

Search had the longest P99 main-thread gaps at both sizes. It completed
59 searches at 2,026 items and 34 at 10,000 in the same time budget.
The separate GPU runs exported all eight scenario intervals but attributed
no active Metal intervals to the app within them. GPU time, window FPS and
first visible frame time remain unmeasured in this run.
