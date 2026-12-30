# Pasket app benchmarks

See the [Pasket 1.4.0 baseline](BASELINE.md), [search optimization comparison](SEARCH.md)
and [panel reopen measurements](SEARCH.md#reopening-timeline-after-search).

Use a logged-in Mac with Xcode selected, Python 3.9 or newer and a few minutes
of uninterrupted desktop time. Keep the display, power mode, locale and background
load consistent when comparing revisions. The app opens real windows and takes
keyboard focus. Leave the keyboard and pointer alone during the window phases.

From the repository root, run the full suite or a short integration check.

```sh
python3 Benchmarks/run.py
python3 Benchmarks/run.py --sizes 200 --launches 2 --samples 2 --output .build/smoke.json
```

For [Timeline rendering benchmarks](RENDERING.md), run
`python3 Benchmarks/render.py --gpu` with an unlocked, awake display. This
separate suite measures window updates, main-thread timing, SwiftUI body
evaluations and process-attributed Metal work.

The driver builds the entire unsigned Release target in `.build/BenchmarkDerivedData`.
Only this build defines `PASKET_BENCHMARK`. It has a separate bundle identifier and
preferences, a temporary SQLite database, generated media and a unique named
pasteboard. It simulates granted setup permissions and the destination of paste
events. No permission prompts, global paste events or production history are needed.
The driver deletes its temporary data after each size. Run one suite at a time.

The default output is `.build/benchmark.json`. It contains the machine and build
information, raw samples and summaries keyed by history size and metric.
The `search_sources` field records Git blob IDs for the matcher, database,
candidate index and persistence code. This distinguishes builds that share
a base revision. The console table
pairs elapsed milliseconds with median process CPU milliseconds.
For each size the driver seeds data in a separate process, launches five new
processes and runs the interactive and storage workloads in the last process.
Each repeated workload gets one unreported warm-up and 20 measured iterations.
The median averages the middle pair for even counts. P95 uses the nearest rank
and is omitted for fewer than 20 samples. Treat small-sample tails as indicative.
An incorrect result, lost panel, failed database operation or wrong sample count
fails the run.

## Reproduce the search comparison

The reports use the original 1.4.0 benchmark revisions. After rebasing onto
1.4.1, the corresponding commits are `3a9430c` (originally `195e0c3`),
`e1c5a0f` (`d22dc34`), `6b8c208` (`eb910a5`) and `19d4e96` (`7a0dd54`).
Window and preview behavior changed upstream, so repeat both sides of a
comparison on the same base.

From revision `3a9430c`, which contains the search optimization, build a control with the
same app and benchmark code. Restore only the two search files from the
1.4.0 release in a temporary directory. Both runs write their results under
the original repository's `.build` directory.

```sh
mkdir -p .build
control=$(mktemp -d "$PWD/.build/timeline-before-XXXXXX")
cp -R pasket pasket.xcodeproj "$control/"
mkdir "$control/Benchmarks"
cp Benchmarks/run.py "$control/Benchmarks/"
for file in ClipboardSearch.swift ClipboardDatabase.swift; do
    git show "225cefb:pasket/$file" > "$control/pasket/$file"
done
python3 "$control/Benchmarks/run.py" --output .build/benchmark-timeline-before.json
python3 Benchmarks/run.py --output .build/benchmark-timeline-after.json
```

## Fixtures and boundaries

- The default sizes are 2,026 entries (the standard item limit) and 10,000
  entries (stress). The item limit equals the fixture size. Five-item groups
  span about 35 days across eight synthetic sources. The initial mix includes
  English and Chinese notes, longer bodies, links, email addresses and two
  1280 × 720 screenshots generated from text. Copy statistics are initialized
  before the first measured launch. The OS file cache stays warm.
- Launch times are cumulative from the driver's monotonic timestamp immediately
  before process creation. The three milestones are the delegate's startup task,
  return from the controller's initial show path and completion of store startup
  with history selected and the panel displayed. This models a returning user.
  It skips relaunch coordination, login-item detection and onboarding.
- Ordinary panel reopen reuses an unchanged result revision and ends after
  the display update. The two search reopen scenarios hide the panel for
  100 ms after a completed hit (`after_search`) or miss (`after_miss`).
  Both time reopening through `flush()` and the display update, excluding
  the search and hidden interval. Both check that the full history and first
  selection are restored. Movement selects the second item.
  Window metrics include AppKit ordering, with the Management results
  loaded before sampling. The pin metric ends after showing a new text pin.
  Display checks use `displayIfNeeded()` and `CATransaction.flush()`. They do
  not establish first visible frame time, animation smoothness or input latency.
- Layout builds bypass the geometry cache. The page jump loads the last page
  after a filter reset. The retention preview proposes halving the count and
  stops at confirmation. Export includes the newest 50 items and disk sync.
- The visible Timeline query `Project note` matches most notes. With the panel
  hidden, `发布清单` matches about 5% of entries. Both return results in
  reverse copy order. The miss `zzzzzzz` falls back through literal,
  initials and fuzzy matching. Independent snapshot timings repeat the
  same miss at each level on a fresh persistence actor. The interactive
  store can reuse a warm candidate index. These separate reads have
  different warm-up conditions and their timings need not add up.
- After the window phases, operations run with history hidden. Store barriers
  use `flush()`, which also waits for selection detail. Capture starts at a
  forced poll after writing the named pasteboard and includes persistence and
  result refresh. The normal 350 ms polling interval is excluded. The queue
  uses the actual paste controller's wait intervals with synthetic focus,
  access and event delivery. Deletion removes one synthetic text capture.
- Image tests use a fresh text screenshot per iteration. They cover import,
  thumbnail and preview reads, Vision recognition on a local file and a
  side-by-side merge including the pasteboard write. OCR measures recognition
  separately from background scheduling and index maintenance.
- Process CPU includes all app threads during each interval. Idle CPU is the
  percentage of one core over five seconds with the panel hidden and collection
  enabled, following a one-second settling period. Memory samples are physical
  footprint snapshots after each phase. Peak RSS is the process high-water
  mark from `getrusage` and has a different accounting basis. Neither establishes
  a leak. Use [Instruments](../docs/DEVELOPMENT.md#profiling-history-opens)
  for frame timing, allocation lifetimes or stack-level attribution.
