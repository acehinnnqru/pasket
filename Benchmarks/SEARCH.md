# Pasket 1.4.0 search results

Median latency for a search with no results fell from **545 to 105 ms**
at 2,026 items (−80.7%) and from **2,601 to 440 ms** at 10,000 items
(−83.1%). The 10,000-item P95 fell from 2,611 to 446 ms. Process CPU time
for the same query dropped by 82.9%.

The largest savings came from initials and fuzzy matching. At 10,000 items,
the median for each pass fell from over a second to under 175 ms.
Both still scan the filtered history. Searching for a phrase in about 5%
of bodies took 48.3% less time, while the broad query in the visible
Timeline changed by less than 1 ms.

The fixture repeats many lines. The [distinct text check](#misses-with-distinct-text)
shows a smaller gain for the same miss when each field is unique.
These results cover completed queries on synthetic data. Search cancellation
during typing and the time to display a frame are outside the measurement.

## Comparison method

The [baseline](BASELINE.md) and optimized app ran consecutively on the same
Mac on December 30, 2026. Both used the Pasket 1.4.0 source tree at `225cefb`
with identical benchmark code, five launches and 20 warm samples per size.
The two builds differed only in the following files. Git blob IDs in the
[benchmark output](README.md#reproduce-the-search-comparison) identify each
version independently of the working tree's HEAD.

| File | Before | After |
|---|---|---|
| [ClipboardSearch.swift](../pasket/ClipboardSearch.swift) | `e68c5af` | `b6b311e` |
| [ClipboardDatabase.swift](../pasket/ClipboardDatabase.swift) | `4796c37` | `d5387c1` |

- `search.miss` measures the time from setting `zzzzzzz` to completing all
  three search levels with zero results. `search.body_hit` uses `发布清单`,
  present in about 5% of entries. Both run with the panel hidden.
- `search.timeline_hit` matches most notes with `Project note` and includes
  updating the visible panel. All three queries wait for the store to finish.
- Each `snapshot.miss_*` row runs an independent database read at one level.
  These timings help locate expensive work and need not add up to the store
  measurements.

The matcher skips redundant literal checks and avoids preparing ASCII lines
that cannot contain the query characters in order. Each single-keyword search
level also remembers up to 128 rejected lines of at most 2 KiB each.
[Regression tests](../Tests/PasketCoreTests/ClipboardSearchTests.swift) cover
repeated lines, OCR, multiple keywords, cache eviction and Unicode.
A comparison of both matchers on 300 generated records, 28 queries and
three levels returned identical ranks in all 50,400 comparisons across
`en_US` and `tr_TR`.

## Misses with distinct text

Many app fixtures share source names and bodies, so the cache can reuse
rejected lines. This separate Swift `-O` check used 1,000 rows of four
unique fields each, including a mixed English and Chinese body. It timed
all three matching passes together, excluding the database, store and UI.
The two matchers alternated order. Each had one warm-up and five measured
runs. All queries returned zero results.

| Query | Median before (ms) | After (ms) | Change |
|---|---:|---:|---:|
| `zzzzzzz` | 173.51 | 76.63 | -55.8% |
| `剪辑图片` | 189.02 | 85.33 | -54.9% |
| `Project 未找到` | 190.25 | 130.23 | -31.5% |
| `prjxt` | 174.25 | 77.40 | -55.6% |

## Repeat at the default limit

To check the higher memory reading, we repeated the 2,026-item suite with
the optimized build first, keeping five launches and 20 warm samples per
workload. Median miss latency was 545.94 ms in the baseline and 105.27 ms
in the optimized app.

| Physical footprint after search | Before (MiB) | After (MiB) | Change (MiB) |
|---|---:|---:|---:|
| 2,026 items, first run | 110.75 | 121.19 | +10.44 |
| 2,026 items, reversed order | 111.88 | 120.44 | +8.56 |
| 10,000 items, first run | 123.33 | 121.77 | −1.56 |

At 2,026 items the optimized app stayed close to its pre-search footprint
(121.09 and 121.39 MiB), while the baseline footprint fell during search.
Each reading covers the whole process at a single point in time. Identifying
which allocations account for this difference requires a separate profile.
The tables below use the original pair of runs.

## Search latency

Elapsed times are in milliseconds. Negative changes indicate lower latency.
The six search workloads each have 20 measured iterations per history size.

| Items | Metric | Median before | After | Change | P95 before | After | Change |
|---:|---|---:|---:|---:|---:|---:|---:|
| 2,026 | `search.miss` | 545.09 | 104.97 | -80.7% | 551.28 | 110.38 | -80.0% |
| 2,026 | `search.body_hit` | 102.68 | 72.43 | -29.5% | 107.37 | 73.45 | -31.6% |
| 2,026 | `search.timeline_hit` | 73.09 | 71.97 | -1.5% | 74.57 | 74.11 | -0.6% |
| 2,026 | `snapshot.miss_literal` | 36.88 | 17.74 | -51.9% | 37.56 | 18.38 | -51.1% |
| 2,026 | `snapshot.miss_initials` | 235.52 | 30.45 | -87.1% | 238.20 | 31.20 | -86.9% |
| 2,026 | `snapshot.miss_fuzzy` | 246.61 | 34.84 | -85.9% | 249.99 | 35.84 | -85.7% |
| 10,000 | `search.miss` | 2,601.40 | 440.26 | -83.1% | 2,611.06 | 445.68 | -82.9% |
| 10,000 | `search.body_hit` | 316.96 | 163.89 | -48.3% | 320.95 | 166.74 | -48.0% |
| 10,000 | `search.timeline_hit` | 136.08 | 135.65 | -0.3% | 140.10 | 137.26 | -2.0% |
| 10,000 | `snapshot.miss_literal` | 182.92 | 87.75 | -52.0% | 184.81 | 88.18 | -52.3% |
| 10,000 | `snapshot.miss_initials` | 1,166.45 | 151.59 | -87.0% | 1,168.38 | 154.93 | -86.7% |
| 10,000 | `snapshot.miss_fuzzy` | 1,222.18 | 173.23 | -85.8% | 1,231.34 | 175.66 | -85.7% |

## Other workloads

Median elapsed time in milliseconds. Launch milestones use five fresh
processes per size. All remaining rows use 20 warm samples.

| Metric | 2,026 before | After | Change | 10,000 before | After | Change |
|---|---:|---:|---:|---:|---:|---:|
| `launch.delegate` | 170.54 | 162.97 | -4.4% | 171.71 | 164.35 | -4.3% |
| `launch.history_ready` | 448.44 | 440.40 | -1.8% | 478.50 | 466.86 | -2.4% |
| `launch.show_return` | 319.08 | 311.14 | -2.5% | 320.47 | 311.25 | -2.9% |
| `panel.timeline.after_search` | 102.01 | 102.22 | +0.2% | 121.63 | 120.99 | -0.5% |
| `panel.timeline.move` | 21.93 | 22.25 | +1.5% | 24.33 | 24.78 | +1.8% |
| `panel.timeline.reopen` | 60.56 | 61.14 | +1.0% | 62.29 | 62.46 | +0.3% |
| `window.management` | 111.64 | 111.46 | -0.2% | 115.94 | 109.50 | -5.6% |
| `window.pin` | 9.80 | 9.66 | -1.4% | 9.62 | 9.63 | +0.1% |
| `window.settings` | 146.74 | 147.95 | +0.8% | 150.74 | 150.71 | 0.0% |
| `window.statistics` | 83.58 | 84.54 | +1.2% | 85.28 | 85.04 | -0.3% |
| `history.facets` | 2.38 | 2.36 | -0.8% | 11.14 | 11.14 | 0.0% |
| `history.filter_links` | 52.77 | 53.95 | +2.2% | 65.45 | 65.29 | -0.3% |
| `history.jump_last_page` | 11.67 | 12.51 | +7.2% | 19.33 | 19.32 | -0.1% |
| `history.retention_preview` | 5.41 | 5.64 | +4.2% | 14.48 | 14.39 | -0.6% |
| `management.delete_one` | 42.00 | 38.32 | -8.8% | 70.22 | 69.62 | -0.9% |
| `management.export_50` | 9.79 | 9.76 | -0.3% | 9.83 | 9.84 | +0.1% |
| `layout.timeline` | 0.39 | 0.39 | -1.0% | 1.69 | 1.68 | -0.5% |
| `capture.duplicate` | 40.55 | 40.04 | -1.3% | 68.10 | 68.51 | +0.6% |
| `capture.file` | 48.31 | 48.60 | +0.6% | 76.02 | 76.50 | +0.6% |
| `capture.png` | 91.23 | 91.06 | -0.2% | 119.00 | 119.38 | +0.3% |
| `capture.text` | 46.23 | 46.37 | +0.3% | 74.47 | 74.38 | -0.1% |
| `copy.text` | 40.68 | 40.87 | +0.5% | 67.98 | 69.19 | +1.8% |
| `queue.simulated_paste` | 97.59 | 99.28 | +1.7% | 106.04 | 105.99 | 0.0% |
| `image.merge_pair` | 117.13 | 117.77 | +0.5% | 146.96 | 147.49 | +0.4% |
| `image.ocr` | 204.75 | 204.35 | -0.2% | 204.55 | 205.45 | +0.4% |
| `image.preview` | 3.94 | 3.93 | -0.1% | 3.91 | 3.92 | +0.2% |
| `image.thumbnail` | 6.41 | 6.46 | +0.8% | 6.27 | 6.49 | +3.6% |

## CPU and memory

Search CPU is median process CPU time in milliseconds. Idle CPU is the
percentage of one core during a five-second observation. Launch footprint
is the median of five readings. Other memory values are single readings in
MiB. RSS is the resident set high-water mark. Small differences between
these runs can reflect background activity or measurement noise.

| Metric | 2,026 before | After | Change | 10,000 before | After | Change |
|---|---:|---:|---:|---:|---:|---:|
| `search.miss.cpu_ms` | 553.57 | 105.17 | -81.0% | 2,621.22 | 449.36 | -82.9% |
| `search.body_hit.cpu_ms` | 103.60 | 73.09 | -29.4% | 325.67 | 164.68 | -49.4% |
| `search.timeline_hit.cpu_ms` | 74.31 | 72.89 | -1.9% | 136.98 | 136.67 | -0.2% |
| `snapshot.miss_literal.cpu_ms` | 42.23 | 23.24 | -45.0% | 188.77 | 93.51 | -50.5% |
| `snapshot.miss_initials.cpu_ms` | 235.55 | 30.45 | -87.1% | 1,168.29 | 151.64 | -87.0% |
| `snapshot.miss_fuzzy.cpu_ms` | 246.83 | 34.88 | -85.9% | 1,223.22 | 173.60 | -85.8% |
| `idle.cpu_percent` | 0.56 | 0.62 | +11.2% | 0.65 | 0.56 | -14.1% |
| `memory.launch.MiB` | 77.24 | 77.89 | +0.8% | 81.50 | 81.72 | +0.3% |
| `memory.idle.MiB` | 83.67 | 84.84 | +1.4% | 87.95 | 87.80 | -0.2% |
| `memory.timeline.MiB` | 93.02 | 94.44 | +1.5% | 101.03 | 100.42 | -0.6% |
| `memory.windows.MiB` | 131.50 | 133.39 | +1.4% | 142.45 | 140.80 | -1.2% |
| `memory.history.MiB` | 120.97 | 121.09 | +0.1% | 132.72 | 131.03 | -1.3% |
| `memory.search.MiB` | 110.75 | 121.19 | +9.4% | 123.33 | 121.77 | -1.3% |
| `memory.clipboard.MiB` | 115.88 | 124.53 | +7.5% | 133.11 | 132.20 | -0.7% |
| `memory.images.MiB` | 163.17 | 172.16 | +5.5% | 173.34 | 174.02 | +0.4% |
| `memory.peak_rss.MiB` | 356.77 | 360.34 | +1.0% | 367.27 | 367.20 | 0.0% |

## Reopening Timeline after search

This follow-up compares `195e0c3` with a change to
[ClipboardStore.swift](../pasket/ClipboardStore.swift) that starts restoring
history when the panel closes. The store's Git blob changed from `d9808db`
to `cd0b20d`. Both builds used the same Timeline benchmark including the new
`after_miss` case. Only the store differed. Both ran on the same M1 Max
on December 30, 2026 with one Release launch per size, one warm-up and
20 measured iterations. The run stopped after the Timeline phase.

Times are in milliseconds. `after_search` follows a broad hit for
`Project note` and `after_miss` follows a completed search for `zzzzzzz`.
Both hide the panel for 100 ms, then time reopening, waiting for the store
and updating the display. The measurements exclude the search and the
hidden interval, during which the optimized app can do work. The unchanged
`reopen` case ends after updating the display without waiting for the store.
Compare each row across builds.

| Items | Scenario | Median before | After | Change | P95 before | After |
|---:|---|---:|---:|---:|---:|---:|
| 2,026 | `after_search` | 102.55 | 64.68 | -36.9% | 106.49 | 69.53 |
| 2,026 | `after_miss` | 73.14 | 66.78 | -8.7% | 74.59 | 68.19 |
| 2,026 | `reopen` | 62.23 | 64.30 | +3.3% | 64.49 | 66.51 |
| 10,000 | `after_search` | 121.74 | 62.67 | -48.5% | 124.59 | 64.33 |
| 10,000 | `after_miss` | 90.31 | 65.05 | -28.0% | 91.42 | 65.29 |
| 10,000 | `reopen` | 62.23 | 63.77 | +2.5% | 62.76 | 67.40 |

At 10,000 items the median wait fell by 59 ms after a hit and 25 ms after a
miss. Ordinary reopen measured 1.5–2.1 ms slower across the two sizes in
this run. The benchmark verifies the restored selection and item count.
It does not measure frame presentation or total CPU time across dismissal
and reopening. Shorter hidden intervals may leave more work pending at open.
