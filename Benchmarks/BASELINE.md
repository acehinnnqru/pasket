# Pasket 1.4.0 performance baseline

This run used the search implementation from `225cefb` with the same
[benchmark harness](README.md) as the [optimized build](SEARCH.md).
Both use Timeline and order matching records by copy time, newest first.

The unsigned Release app ran on December 30, 2026 on an Apple M1 Max with
32 GiB RAM, macOS 27.3.1 and Xcode 27.1 (27A9275). The two synthetic
histories contain 2,026 entries (default limit) and 10,000 entries (stress).
Each query ran to completion without cancellation.

## Findings

- A search with no results was the slowest operation. The median for
  `zzzzzzz` grew from 545 ms to 2.60 s. At 10,000 entries, independent
  database reads took 183 ms for literal matching, 1.17 s for initials and
  1.22 s for fuzzy matching.
- Reopening an unchanged Timeline took 61–62 ms. Reopening after a search
  took 102–122 ms, including clearing the query and loading selection detail.
  Computing Timeline geometry without the cache took 0.39 ms at the default
  limit and 1.69 ms at 10,000 entries.
- Text capture grew from 46 to 74 ms and copying text from 41 to 68 ms.
  Both include persistence and result refresh. Capture starts after the
  pasteboard write and excludes the polling interval.

macOS logged sandbox extension warnings during file capture. The benchmark
verified file names and row counts. File access across relaunch in a signed
sandbox remains unverified. Automated checks covered window visibility and
selection. The run did not measure physical input or frame presentation.

## Process launch

Five fresh processes per size. Values in milliseconds are cumulative from spawn.
The OS file cache was warm.

| Milestone | 2,026 median | Max | 10,000 median | Max |
|---|---:|---:|---:|---:|
| `launch.delegate.ms` | 170.54 | 172.68 | 171.71 | 172.93 |
| `launch.show_return.ms` | 319.08 | 320.70 | 320.47 | 324.79 |
| `launch.history_ready.ms` | 448.44 | 459.91 | 478.50 | 492.36 |

## Repeated workloads

Each row has 20 samples per size after warm-up. Wall medians, nearest-rank
P95s and median process CPU times are in milliseconds. CPU time can exceed
elapsed time when multiple threads are active.

| Metric | 2,026 median | P95 | CPU | 10,000 median | P95 | CPU |
|---|---:|---:|---:|---:|---:|---:|
| `panel.timeline.after_search` | 102.01 | 104.16 | 112.97 | 121.63 | 125.48 | 134.26 |
| `panel.timeline.move` | 21.93 | 23.58 | 23.61 | 24.33 | 25.53 | 25.99 |
| `panel.timeline.reopen` | 60.56 | 61.42 | 61.28 | 62.29 | 65.36 | 63.04 |
| `window.management` | 111.64 | 114.45 | 113.19 | 115.94 | 122.79 | 141.08 |
| `window.pin` | 9.80 | 10.05 | 7.41 | 9.62 | 10.12 | 7.29 |
| `window.settings` | 146.74 | 148.82 | 136.60 | 150.74 | 158.37 | 140.54 |
| `window.statistics` | 83.58 | 86.60 | 81.82 | 85.28 | 87.72 | 83.52 |
| `search.body_hit` | 102.68 | 107.37 | 103.60 | 316.96 | 320.95 | 325.67 |
| `search.miss` | 545.09 | 551.28 | 553.57 | 2,601.40 | 2,611.06 | 2,621.22 |
| `search.timeline_hit` | 73.09 | 74.57 | 74.31 | 136.08 | 140.10 | 136.98 |
| `snapshot.miss_fuzzy` | 246.61 | 249.99 | 246.83 | 1,222.18 | 1,231.34 | 1,223.22 |
| `snapshot.miss_initials` | 235.52 | 238.20 | 235.55 | 1,166.45 | 1,168.38 | 1,168.29 |
| `snapshot.miss_literal` | 36.88 | 37.56 | 42.23 | 182.92 | 184.81 | 188.77 |
| `layout.timeline` | 0.39 | 0.40 | 0.39 | 1.69 | 1.72 | 1.69 |
| `history.facets` | 2.38 | 2.44 | 2.39 | 11.14 | 11.30 | 11.15 |
| `history.filter_links` | 52.77 | 54.03 | 53.25 | 65.45 | 66.00 | 65.96 |
| `history.jump_last_page` | 11.67 | 12.32 | 12.17 | 19.33 | 19.55 | 19.49 |
| `history.retention_preview` | 5.41 | 5.54 | 8.69 | 14.48 | 14.75 | 20.02 |
| `management.delete_one` | 42.00 | 43.16 | 41.89 | 70.22 | 71.69 | 70.58 |
| `management.export_50` | 9.79 | 10.20 | 9.52 | 9.83 | 10.09 | 9.44 |
| `capture.duplicate` | 40.55 | 42.62 | 39.70 | 68.10 | 69.77 | 67.32 |
| `capture.file` | 48.31 | 49.74 | 47.40 | 76.02 | 77.35 | 75.07 |
| `capture.png` | 91.23 | 95.00 | 103.37 | 119.00 | 122.42 | 131.11 |
| `capture.text` | 46.23 | 50.20 | 45.90 | 74.47 | 76.49 | 73.89 |
| `copy.text` | 40.68 | 41.55 | 40.05 | 67.98 | 69.82 | 68.46 |
| `queue.simulated_paste` | 97.59 | 100.10 | 78.46 | 106.04 | 108.40 | 106.70 |
| `image.merge_pair` | 117.13 | 120.10 | 118.56 | 146.96 | 149.07 | 148.15 |
| `image.ocr` | 204.75 | 213.43 | 75.09 | 204.55 | 210.33 | 75.34 |
| `image.preview` | 3.94 | 4.09 | 3.99 | 3.91 | 4.02 | 4.02 |
| `image.thumbnail` | 6.41 | 6.53 | 7.69 | 6.27 | 6.65 | 7.59 |

## Process resources

Launch footprint is the median of five readings. Other rows are single
observations in the process that ran the suite. Idle CPU is measured over
five seconds as a percentage of one core. Memory rows use physical footprint
except for peak resident set size (RSS).

| Metric | 2,026 | 10,000 |
|---|---:|---:|
| `idle.cpu_percent` | 0.56 | 0.65 |
| `memory.launch.MiB` | 77.24 | 81.50 |
| `memory.idle.MiB` | 83.67 | 87.95 |
| `memory.timeline.MiB` | 93.02 | 101.03 |
| `memory.windows.MiB` | 131.50 | 142.45 |
| `memory.history.MiB` | 120.97 | 132.72 |
| `memory.search.MiB` | 110.75 | 123.33 |
| `memory.clipboard.MiB` | 115.88 | 133.11 |
| `memory.images.MiB` | 163.17 | 173.34 |
| `memory.peak_rss.MiB` | 356.77 | 367.27 |
