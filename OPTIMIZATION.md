# Minimal optimization tracker

**31 December 2026 · [Island assignment](docs/island-handoff/TASK.md) · [Baseline report](docs/island-handoff/optimization-phase5.md) · [Implementation report](docs/island-handoff/REPORT.md)**

Keep the desktop responsive on low-end hardware with the usual visuals, motion and
features enabled. The first priority is **consistent fresh idle shell memory at or
below 80 MiB**. The latest two GPU readings were 81.01 and 80.41 MiB.
Settings first visibility improved from 233 to 206.5 ms in six paired launches.
All 30 repeat switches stayed below 80 ms on one ten-page route.

**Post-merge status (31 December 2026).** PR #154 (`288c342`) and the
reviewed Island redesign (PR #155, including battery/spectrum consumer
release, Calendar selection preservation and the stronger inventory check)
are merged to `main`; the merge commits are `9c4a52b` and `bdd446e`, on top
of which `main` is at `b302ac6` (wallpaper additions). PR #155 states the
80 MiB and latency goals remain unconfirmed: the table below is still the
open work, now measured against current `main` rather than the lab branch.

**1 January 2027.** Priority 1's "separate host and private-session
activity" check is implemented for the smoke budget: `perf-snapshot.sh`
now also reports `session_task_starts_per_minute` (new surviving processes
owned by the test user) and [budget.sh](tests/smoke/budget.sh) budgets
that count instead of the whole-host `/proc/stat` counter, which remains
as a diagnostic. The 50/min value is carried over from the old host limit
and stays provisional until a real Arch smoke run calibrates it.

The historical measurements below include comparisons with `main` at `8b1ea10`.
Use the linked baseline for the latest run conditions and open targets.

## What still needs work

The 80 MiB goal applies to Quickshell's proportional set size (PSS). PSS divides
shared memory among the processes using it. Keep the compositor, helpers and
whole-computer counters separate. The priorities and timing endpoints below
are proposed for this pass. Earlier plans, local measurements and audits
informed the targets. The automated smoke limits live in [budget.sh](tests/smoke/budget.sh).

| Priority | Goal | Evidence so far | Next check |
| --- | --- | --- | --- |
| 1 | Fresh idle shell ≤80 MiB PSS | Latest readings 81.01 and 80.41 MiB. Earlier pairs ranged from 72.5 to 90.0 MiB. | Alternate run order on comparable hardware. Keep every sample, including huge pages and swap. |
| 1 | Reduce memory retained after use | Median 111.50 MiB after three tours in the latest pair of runs. An earlier set reached 104.1 MiB under different conditions. | Profile surviving allocations after eviction and check for drift over hours with notifications. |
| 1 | Explain idle task starts | The headless CI run at `288c342` recorded 41/min against a whole-host limit of 50. An earlier local test recorded 503/min. A separate minute traced 399 of 496 starts to installed audio checks. | Exercise the event watcher and fallback in isolation. Keep host and private-session activity separate. |
| 2 | Settings first visible frame <200 ms | Median 233 → 206.5 ms in six paired runs. Two of six were under 200 ms. | Check slow requests, direct sections, focus and reduced motion separately. |
| 2 | Repeat Island page switches <80 ms | 30 of 30 passed on one ten-page route. Slowest repeat was 68 ms. | Rotate routes and loads. Measure the first visit and return after eviction separately. |
| 2 | Launcher, clipboard and picker layer mapped in <50 ms | Normal picker medians were 55.95 ms on first map and 25.45 ms on repeats. First focused image took 149 ms. | Remeasure all three. Keep mapping, usable content and input separate. |
| 3 | Foot startup <100 ms | First input reached the Fish binding in 775.3 ms. Median repeat input took 102.2 ms. The fastfetch greeting now runs once per login instead of every terminal (task 06). | Re-trace configured shell startup through prompt emission and first accepted input; separate the once-per-login greeting from Fish/font first-touch cost. |
| 3 | Lock screen visible in <500 ms | The December audit recorded 657 ms. A later launcher test reached a mock locker in 36.3 ms. Real visibility remains unverified. | Require a disposable authorized test login and a recovery path for visibility. Time compositor lock separately. |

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

### Idle activity during the review

All 26 local suites passed on the code in `3fb38aa`. The separate headless
test failed only the host task limit. Earlier host readings were 118 and 65/min
locally and 20/min on GitHub. This time the host recorded 503 starts. During
59.8 seconds inside that minute, the host recorded 502 starts while the private
test session's last assigned PID advanced by one. The host counts processes
and threads from every login.

With the test shell closed, a separate 60-second sample observed 67 calls to
`audioctl.sh state` from the installed Quickshell. The calls and their
descendants accounted for at least 399 of 496 starts in that sample. The
trigger for those calls remains unverified.

To isolate the cost, we ran the [audio service](services/AudioService.qml#L774-L821)
against a private PipeWire server with a virtual sink. Eight volume changes
produced 56 task starts with the service from `8b1ea10`, eight with `3fb38aa`
and eight with just the commands generating those changes. Reversing the order
gave the same counts. Both services detected adding and removing a second sink.
The lab watcher already existed in `d70bb42`. Its fallback still uses the
old helper. These tests leave the live hardware and Bluetooth behavior open.

## How to verify a change

1. Record the baseline and candidate commits, hardware, renderer, resolution, refresh rate, power mode, active applications and sample count. Alternate build order with the same fixtures.
2. Follow the [desktop measurement procedure](docs/DEVELOPMENT.md#measuring-desktop-performance). For each tour open and close Home, Weather, System, Calendar, Settings, Alerts, Controls and the picker. Wait 20 seconds after each tour and another 20 seconds after the third. Record total, anonymous, file-backed and swap PSS at the same stages.
3. Report the median and slow samples for each interaction. Label the endpoint as layer mapped, content visible or input ready. Compare equivalent endpoints. Mark missing or blocked checks explicitly.
4. Run the focused test and review the diff. Update this tracker with the revision, evidence and remaining tradeoffs when a change is accepted. Keep normal controls, visual quality and existing test limits intact.

## Small independent tasks

The review used the phase 3 archive and source at `7e110a1`. These checks leave
the hardware memory, first-open latency and host task-rate goals open.

| Task | Review outcome | Verified evidence |
| --- | --- | --- |
| 01 · Picker | Verified all 108 layer timings. | `edf9a53` beat `8b1ea10` on 6/6 paired first opens. The slowest pair was `f5maps1` (273.6 → 104.8 ms). Repeat misses at ≥50 ms fell from 32/48 to 0/48. |
| 02 · Idle counter | Extended the [mock snapshot test](tests/perf-snapshot-tests.sh) in `25dccc7`. | Five starts yield 300/min over one second and 5/min over 60 seconds. Both waits are checked. Each sample has one direct helper and four session processes. |
| 03 · Benchmark cost | Completed separately in `5ff6562`. | The [idle diagnostic test](tests/bench-tests.sh) saw two `tr` calls per sampled PID fall to zero. The fixture still reports 2.00% CPU, 10 voluntary switches and 42.0 MiB PSS. Only the diagnostic saves work. |
| 04 · Timers | Clarified the report's weather condition and added [offscreen tests](tools/qml-load-tests.py) in `514f356`. | With the Island closed, [graph history](services/SystemService.qml#L489-L516) reloads CPU and network every 20 s on AC or 30 s on battery. Temperature polling stops. Weather updates and wallpaper recovery can each start a process. |
| 05 · Timer inventory gate | Added [tools/island-inventory.py](tools/island-inventory.py) and a `--check` step in the QML suite (`perf/island-finish` redesign). | The inventory lists every timer, process and loader per file with its gate; `--check` fails on a repeating timer that runs ungated forever. One-shot startup timers and the self-stopping Polkit reconnect pass. Current count: 0 ungated. Static evidence: [tools-inventory.md](docs/island-handoff/evidence/tools-inventory.md). |
| 06 · Image bounds + Foot greeting | Bounded the last two unbounded images (launcher banner, clipboard thumbnails) at their frames' physical size and extended the inventory `--check` to fail on unbounded images. The Fish greeting now runs once per login instead of fastfetch+jq (with a package scan) on every terminal; `MINIMAL_GREETING=0` disables it. | Inventory `--check` passes with 0 unbounded declarations; synthetic parser tests cover the new failure. Repeat Foot launches no longer pay the greeting collect at all. Hardware timing effects are **unverified** here (no Fish/compositor in the sandbox); re-measure cold vs warm Foot on the laptop. |

[Weather](services/WeatherService.qml#L46-L49) requires an enabled service,
a location name and valid coordinates. The 20-minute refresh also supplies the
[closed Island](island/IslandDormant.qml#L60-L70) and [automatic Night Light](services/NightLightService.qml#L18-L19).
The [wallpaper probe](services/WallpaperService.qml#L390-L399) runs on a 20-second
timer only while the backend is unavailable and no operation is in progress.
The tests use fake processes and file reads. Live CPU cost remains unmeasured.

See the [review of those four tasks](docs/island-handoff/REVIEW.md). For the
new assignment, keep the [implementation report](docs/island-handoff/REPORT.md)
on the same branch as the changes. Link each result to reproducible evidence.

## Evidence

- [Phase 3 timings](docs/island-handoff/optimization-phase3.csv) include layer mapping.
- [Phase 4 data](docs/island-handoff/optimization-phase4.csv) include two GPU sets,
  idle counts and the [offscreen Settings comparison](docs/island-handoff/settings-comparison.md).
- [Phase 5 measurements](docs/island-handoff/optimization-phase5.csv) accompany
  the [latest analysis](docs/island-handoff/optimization-phase5.md).
- [Static timer/process/loader inventory](docs/island-handoff/evidence/tools-inventory.md)
  accompanies the `perf/island-finish` redesign; hardware re-measurement on the
  laptop is still open (see [REPORT.md](docs/island-handoff/REPORT.md)).

Historical references include the [timing goals](https://github.com/AnesuBlessed/minimal/blob/30184c332c0a3a8b5badc99370ce081bac3eab15/PERFORMANCE_PLAN.md#L141-L146),
[benchmark proposals](https://github.com/AnesuBlessed/minimal/blob/fc30ed8b2007dadbc20f22b351f70c174cf72c00/PERFORMANCE.md#L129-L137)
and [December desktop audit](https://github.com/AnesuBlessed/minimal/blob/e59a06bf847fb540d285f2c6d231b5f6e6b40f9c/docs/performance/2026-12-desktop-audit.md#L63-L75).
