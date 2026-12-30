# Minimal optimization tracker

**30 December 2026 · `perf/extreme-isolation` · tested through `7e110a1`**

Keep the desktop responsive on low-end hardware with the usual visuals, motion and
features enabled. The first priority is **consistent fresh idle shell memory at or
below 80 MiB**. The branch reached that goal in two of four hardware runs.
The comparison used `main` at `8b1ea10`. The changes have yet to reach the live desktop.

## What still needs work

The 80 MiB goal applies to Quickshell's proportional set size (PSS). PSS divides
shared memory among the processes using it. Keep the compositor, helpers and
whole-computer counters separate. The priorities and timing endpoints below
are proposed for this pass. Earlier plans, local measurements and audits
informed the targets. The automated smoke limits live in [budget.sh](tests/smoke/budget.sh).

| Priority | Goal | Evidence so far | Next check |
| --- | --- | --- | --- |
| 1 | Fresh idle shell ≤80 MiB PSS | First pair of lab runs 75.5 and 72.5 MiB. Five hours later 89.7 and 90.0 MiB. | Repeat both run orders with comparable app loads. Keep every reading and the memory breakdown. A single low reading leaves this open. |
| 1 | Reduce memory retained after use | 104.1 MiB after three tours, up 30.1 MiB from fresh idle in that set. | Profile which allocations survive closing the panels. Repeat the tour and check for drift over hours with notifications. |
| 1 | Explain idle task starts | Limit 50/min across the host. Local tests measured 118 and 65, a separate minute without the test shell measured 53, and GitHub measured 20. | Record host and isolated session activity together for a full minute. Attribute starts before changing a service. Keep the existing limit. |
| 2 | Settings first visible frame <200 ms | 259.5 → 234 ms in four paired runs from `b72bfb6` to `df27983`. Offscreen construction used 102 ms of CPU. | Measure the request through the first frame showing content, including the opening animation. Check focus, direct section requests and reduced motion. |
| 2 | Repeat Island page switches <80 ms | Full per-page coverage is missing. | Record first opens, warm switches and returns after eviction for each page. Keep these cases separate. |
| 2 | Launcher, clipboard and picker layer mapped in <50 ms | Repeat medians met the goal. The picker's first-open median was 58.15 ms across six trials on `edf9a53`. | Inspect the slow first opens and repeat on the current branch. Record the first usable content separately from the layer event. |
| 3 | Foot startup <100 ms | An earlier local series measured 167 ms. | Recheck cold and warm launches on the same configuration through the first usable prompt. |
| 3 | Lock screen visible in <500 ms | The December audit recorded 657 ms. The lock path has changed since then. | Recheck the visible lock screen on an authorized test login with a recovery path. Record the compositor lock event separately. |

### Verification still open

- [ ] Check frame gaps and input response during playback, transitions and scrolling at native resolution. Repeat at a higher refresh rate when available.
- [ ] Compare GPU use and power for blur on and off, glass and solid surfaces, and static and video wallpaper. Keep brightness and the workload fixed. Record actual energy or power readings and distinguish context switches from hardware wakeups.
- [ ] Check memory and frame pacing on one and multiple physical displays, including mixed scales, rotation and hotplug.
- [ ] Measure notification delivery from the D-Bus request to the first visible frame, then measure recovery after a burst.
- [ ] Add repeatable per-page, notification and post-reload measurements to the benchmark tools. Cover unnecessary hidden polling and unbounded image decoding with focused regression tests.
- [ ] Compare slow panel requests under quiet and busy conditions with CPU, I/O and thermal samples. Keep hardware and live-session checks separate from simulated results.

## What has been measured

The GPU tests used isolated 1366 × 768 Hyprland sessions on Intel HD 4400,
120 test application entries and 12 wallpapers. Each set contains two runs
per build with reversed order. The first set compared `9940cdb` with main.
The later startup check used `7e110a1`, which changed the cache check and its tests.

| Median | Main | Lab | Reduction |
| --- | ---: | ---: | ---: |
| Fresh shell PSS, first set | 97.4 MiB | 74.0 MiB | 24.0% |
| Fresh shell PSS, later set | 114.4 MiB | 89.9 MiB | 21.4% |
| First picker open, shell PSS | 165.6 MiB | 114.2 MiB | 31.0% |
| Settled shell PSS after three tours | 143.3 MiB | 104.1 MiB | 27.4% |
| Shell CPU time during three tours | 5.395 s | 3.990 s | 26.0% |

File-backed PSS on the lab build rose from 24.5 to 39.2 MiB between sets.
Anonymous PSS changed from 49.5 to 50.6 MiB. Much of the variation came from
file-backed pages. The tests shared libraries with a running desktop.

- [x] Defer unused Settings sections and controls. The offscreen comparison matched all 12 settled screenshots. Some editors now do more work on first use.
- [x] Reduce resident helpers from five to three in the isolated desktop. Reuse wallpaper crops and load artwork and greeter video on demand.
- [x] Reduce the scheduled cache check from nine task starts to four in 12 paired trials. Keep the detailed manual report and abort cleanup on an invalid size scan.
- [x] Save startup and settled PSS breakdowns in smoke artifacts. All 26 local suites and [GitHub Checks](https://github.com/AnesuBlessed/minimal/actions/runs/52748288935) passed on `7e110a1`. The separate local smoke test exceeded the host-wide task limit.

## How to verify a change

1. Record the baseline and candidate commits, hardware, renderer, resolution, refresh rate, power mode, active applications and sample count. Alternate build order with the same fixtures.
2. Follow the [desktop measurement procedure](docs/DEVELOPMENT.md#measuring-desktop-performance). For each tour open and close Home, Weather, System, Calendar, Settings, Alerts, Controls and the picker. Wait 20 seconds after each tour and another 20 seconds after the third. Record total, anonymous, file-backed and swap PSS at the same stages.
3. Report the median and slow samples for each interaction. Label the endpoint as layer mapped, content visible or input ready. Compare equivalent endpoints. Mark missing or blocked checks explicitly.
4. Run the focused test and review the diff. Update this tracker with the revision, evidence and remaining tradeoffs when a change is accepted. Keep normal controls, visual quality and existing test limits intact.

## Small independent tasks

These can be reviewed separately. A report records evidence for review. Leave
the corresponding goal open until the result has been checked against the branch.

| Task | Deliverable | Acceptance check |
| --- | --- | --- |
| 01 · Picker | Analyze paired first and repeat opens in the phase 3 data. | Match trials across revisions and identify slow opens without mixing map time and content readiness. |
| 02 · Idle counter | Exercise a 60-second interval with the existing fake process counters and fake sleep. | Verify the host rate, shell helpers and session process count independently. |
| 03 · Benchmark cost | Remove the two redundant `tr` calls per sampled PID in the idle benchmark. | Prove the arithmetic and output still match using the mock benchmark test. This saves work only during measurement. |
| 04 · Timers | Review the system, weather and wallpaper service timers. | Cite the guard and action for each repeating timer. Separate normal idle work from recovery. |

Use one task folder per handoff. Save `REPORT.md` there with the source revision,
files changed, exact commands and outcomes, findings, and anything unverified.
Keep proposed edits with the report for review before integration.

## Evidence

Local measurements live under the ignored `build/` directory in the benchmark
checkout. See `optimization-phase3.csv` for layer timings, `optimization-phase4.csv`
and `optimization-phase4.html` for the two GPU sets and idle counts, and
`settings-comparison.md` for offscreen tests. These files are local to that machine.

Historical references include the [timing goals](https://github.com/AnesuBlessed/minimal/blob/30184c332c0a3a8b5badc99370ce081bac3eab15/PERFORMANCE_PLAN.md#L141-L146),
[benchmark proposals](https://github.com/AnesuBlessed/minimal/blob/fc30ed8b2007dadbc20f22b351f70c174cf72c00/PERFORMANCE.md#L129-L137)
and [December desktop audit](https://github.com/AnesuBlessed/minimal/blob/e59a06bf847fb540d285f2c6d231b5f6e6b40f9c/docs/performance/2026-12-desktop-audit.md#L63-L75).
