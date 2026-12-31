# Minimal handoff review

**30–31 December 2026 · [Lab revision ca1b72e](https://github.com/AnesuBlessed/minimal/compare/d75d833...ca1b72e)**

This review predates the [latest measurements](optimization-phase5.md).
It covers the picker, idle counting, benchmark cost and service timers.
The review used `7e110a1` and `d75d833`. Integration reached `ca1b72e` on
`perf/extreme-isolation`. The source links below point to that revision.

## 04 · Timer review accepted with one correction

The original timer report abbreviated the weather guard
to the enabled flag. [WeatherService](https://github.com/AnesuBlessed/minimal/blob/ca1b72eecf3f0604df68f61a966cab7c37610409/services/WeatherService.qml#L46-L49)
also requires a nonempty location name and finite coordinates. A default
installation with no location therefore skips the periodic request. The
20-minute forecast feeds the closed Island and automatic Night Light. Gating
it on panel visibility could leave both stale. I kept the runtime behavior.

| Timer | Result with all panels closed |
| --- | --- |
| [System metrics](https://github.com/AnesuBlessed/minimal/blob/ca1b72eecf3f0604df68f61a966cab7c37610409/services/SystemService.qml#L490-L501) | History reads CPU and network every 20 seconds on AC and 30 seconds on battery. A hidden tick skips memory and uptime. |
| [Temperature](https://github.com/AnesuBlessed/minimal/blob/ca1b72eecf3f0604df68f61a966cab7c37610409/services/SystemService.qml#L503-L516) | Stopped. The 5-second timer needs System or desktop Power. First-use hardware discovery is separate. |
| [Weather](https://github.com/AnesuBlessed/minimal/blob/ca1b72eecf3f0604df68f61a966cab7c37610409/services/WeatherService.qml#L495-L500) | A configured location can trigger `curl` if no request is in flight. Startup and location changes have their own triggers. |
| [Wallpaper](https://github.com/AnesuBlessed/minimal/blob/ca1b72eecf3f0604df68f61a966cab7c37610409/services/WallpaperService.qml#L390-L399) | The 20-second probe timer runs while the backend is unready and idle. It stops during a probe or apply and once ready. |

I added [offscreen checks](https://github.com/AnesuBlessed/minimal/blob/ca1b72eecf3f0604df68f61a966cab7c37610409/tools/qml-load-tests.py#L455-L502) in
`514f356`. Four temporary copies deliberately broke hidden reads, temperature
polling, the weather guard and wallpaper recovery respectively. Each failed
the corresponding check. Fake file reads and processes cannot establish CPU cost.

## 02 · Idle test accepted and strengthened

The proposed test passed and caught an incorrect
rate calculation. It also passed when I deliberately replaced the minute
wait with one second while leaving the denominator at 60. The fake counter
always advances by five. [The integrated version](https://github.com/AnesuBlessed/minimal/blob/ca1b72eecf3f0604df68f61a966cab7c37610409/tests/perf-snapshot-tests.sh#L69-L98)
in `25dccc7` checks the requested waits and catches both faults.

The simulated rates are 300/min and 5/min. Both samples show one direct
helper and four session processes. The host counter includes unrelated
process and thread starts. The 50/min host budget remains unchanged.

## 01 · Picker report verified

All 108 picker rows matched the [phase 3 archive](optimization-phase3.csv)
by revision, trial, stage and value. Each revision had six matched trials.
Two baseline repeats were exactly 50 ms and correctly counted as misses.

| Revision | Open | Median | Maximum | Misses at ≥50 ms |
| --- | --- | ---: | ---: | ---: |
| `8b1ea10` | First | 88.5 ms | 273.6 ms | 6/6 |
| `edf9a53` | First | 58.15 ms | 104.8 ms | 6/6 |
| `8b1ea10` | Repeat | 50.5 ms | 55.0 ms | 32/48 |
| `edf9a53` | Repeat | 25.8 ms | 36.0 ms | 0/48 |

All six paired first opens improved. The slowest pair was `f5maps1`,
273.6 → 104.8 ms. The archive measures layer mapping. The [later picker experiment](optimization-phase5.md#wallpaper-picker) also measured focused content.

## 03 · No submission, completed independently

The benchmark folder contained unchanged inputs and no
report. I completed the task in the lab in `5ff6562`. The [mock test](https://github.com/AnesuBlessed/minimal/blob/ca1b72eecf3f0604df68f61a966cab7c37610409/tests/bench-tests.sh)
detected two `tr` calls per sampled PID before the edit and zero afterward.
A separate three-process fixture confirmed the count fell from six to zero.
Output matched byte for byte, including 2.00% CPU, 10 voluntary context
switches and 42.0 MiB PSS. A deliberately broken parser failed on the
process name containing a space and a closing parenthesis. This saves work
only while running the diagnostic.

## Verification

All 26 strict suites passed with zero skips both locally and on GitHub.
ShellCheck, Ruff, Rust formatting, Clippy, source checks and `git diff --check`
passed. All 38 core and service singletons loaded and 154 QML files compiled.
[GitHub Checks](https://github.com/AnesuBlessed/minimal/actions/runs/52812027039)
passed all three jobs on `ca1b72e`. The [headless job](https://github.com/AnesuBlessed/minimal/actions/runs/52812027039/job/163475974533)
recorded 21 host task starts in a minute under the unchanged limit of 50.

The separate local headless test
failed one check. The host recorded 503 task starts against the limit of
50/min. The private session's last assigned PID advanced by one during the
59.8 seconds that our observer
covered inside that minute. The zero-skip suite result and this failure
cover different tests. Neither changes the 80 MiB goal for fresh GPU sessions.

## What explains the host count

With the test shell closed, the machine recorded 408 and 557 starts in two
separate minutes. In a third minute,
the installed shell launched `audioctl.sh state` 67 times. Sampling identified
399 of 496 task starts in that process tree. Short-lived tasks can disappear
between samples. The events triggering those launches remain unverified.

I used a private session bus, PipeWire server and virtual sink to check the
lab's [existing audio watcher](https://github.com/AnesuBlessed/minimal/commit/d70bb424c9032d146ae8927670db9c6c7ff56ee8).
The two comparisons below ran in both orders.

| Check | Installed code | Lab code |
| --- | --- | --- |
| 67 routing requests | 402 task starts each run | One watcher at startup, zero additional starts per run, identical route snapshots |
| Eight volume changes in Quickshell | 56 starts and eight repeated route snapshots | Eight starts and no repeated snapshots |

The commands generating eight volume changes produced eight starts on their
own. Both services detected adding and removing another virtual sink. The
watcher can fall back to the old helper. A live hardware test is still needed
to establish the effect on the host total. No settings or running desktop
services were changed.

[Optimization tracker](https://github.com/AnesuBlessed/minimal/blob/ca1b72eecf3f0604df68f61a966cab7c37610409/OPTIMIZATION.md#small-independent-tasks) ·
[GitHub Checks](https://github.com/AnesuBlessed/minimal/actions/runs/52812027039)
