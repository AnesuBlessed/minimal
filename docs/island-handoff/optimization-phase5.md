# Minimal performance check · 31 December 2026

[Review the seven commits](https://github.com/AnesuBlessed/minimal/compare/ca1b72e...288c342) · [Pull request #154](https://github.com/AnesuBlessed/minimal/pull/154) · [Measurement data](optimization-phase5.csv)

All desktop measurements used an isolated 1366 × 768 Hyprland session on Intel HD Graphics 4400. Shell tests used 120 fixture applications and 12 wallpapers. The lab had a private home, clipboard fixtures and a private session bus. System services and real devices were unavailable. No live login or password was used.

## Shell memory

Fresh idle shell memory was at or below 80 MiB in **0 of 2 runs** with the new build. Median idle PSS was **80.71 MiB**, 2.90 MiB lower than the starting branch. Median settled PSS after three tours was **111.50 MiB**, 4.84 MiB lower than before.

| Pair | Build | Idle | Anonymous | File-backed | Picker open | Settled | Swap at rest | Shell CPU time |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | ca1b72e | 81.91 | 44.85 | 37.02 | 122.98 | 113.96 | 0.00 | 4.26 |
| 1 | a096c38 | 81.01 | 43.82 | 37.15 | 121.44 | 113.14 | 0.00 | 4.51 |
| 2 | a096c38 | 80.41 | 43.49 | 36.88 | 119.77 | 109.85 | 0.00 | 4.49 |
| 2 | ca1b72e | 85.31 | 48.30 | 36.96 | 129.32 | 118.72 | 0.00 | 4.61 |

Memory values are MiB. Shell CPU time is in seconds. PSS apportions shared pages among processes. Anonymous and file-backed columns describe idle memory. The remaining share is shared memory. Every run used its own compositor and fresh user directories. The desktop running on the same host can affect the share of mapped files. Host task counts in the CSV include unrelated activity.

The baseline in the second pair had 4 MiB of anonymous huge pages at idle and 6 MiB after use. The other runs had zero at idle. That difference makes the median saving sensitive to allocation behavior. The first pair, with zero huge pages at idle in both builds, dropped from 81.91 to 81.01 MiB.

The comparison used [`ca1b72e`](https://github.com/AnesuBlessed/minimal/commit/ca1b72eecf3f0604df68f61a966cab7c37610409) and [`a096c38`](https://github.com/AnesuBlessed/minimal/commit/a096c387f8920eddce745a708667585dccb5c4a8). We measured the shell after six seconds of startup and a 20-second idle interval. Each tour opened and closed Home, Weather, System, Calendar, Settings, Alerts, Controls and the picker. We waited 20 seconds after each tour and a further 20 seconds after the third. The picker sample is from the first tour. The lock scripts are inactive during these tours.

## Opening the Island

We compared [`1ce2b44`](https://github.com/AnesuBlessed/minimal/commit/1ce2b44db96dafc168b3b2a841dd33a258abd47d) with [`a096c38`](https://github.com/AnesuBlessed/minimal/commit/a096c387f8920eddce745a708667585dccb5c4a8) to test the animation and memory changes. The order of the builds alternated. Each shell opened Home, Controls and Settings once apiece, rotating which page opened first. We timed from the request inside the shell through the swapped frame that contained a loaded, visible page at more than 1% combined opacity. This excludes shortcut dispatch. The last two columns show the median of each run’s longest gap between frames up to 98% opacity. All times are in milliseconds.

| Page | Pairs | Before median | After median | After slowest | After 98% median | Before gap median | After gap median |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Settings | 6 | 233 | 206.5 | 215 | 262.5 | 48 | 43.5 |
| Home | 6 | 253.5 | 215 | 257 | 245 | 44.5 | 49 |
| Controls | 6 | 218.5 | 169.5 | 177 | 232 | 33 | 28.5 |

Settings improved in all six pairs. Home opened sooner in five of six pairs but its median longest frame gap rose from 44.5 to 49 ms. The slowest gap on Home was 69 ms in the new build.

Settings opened in under 200 ms in 2 of 6 final paired launches. The readings were 206, 174, 215, 207, 214, 178 ms. The separate ten-page tour opened Settings in 280 ms. Reduced motion took 127 ms in one test. An earlier animation prototype had a 183.5 ms median over six starts. One resize experiment took 440 ms. Keep these experiments separate from the final comparison.

## Moving between pages

We visited the pages below in order with the Island open, went around three more times, closed it for 20 seconds to let the page cache expire, then repeated the route. Only the first row starts with a closed Island. Each row times the transition from the preceding page, including any change in height. A return after eviction is a separate measurement.

| Destination | First visit (ms) | Repeat samples (ms) | Repeat median (ms) | After eviction (ms) |
| --- | --- | --- | --- | --- |
| Settings | 280 | 55, 59, 57 | 57 | 187 |
| Controls | 87 | 6, 7, 7 | 7 | 14 |
| Home | 141 | 59, 60, 68 | 60 | 85 |
| Weather | 152 | 23, 17, 20 | 20 | 21 |
| System | 44 | 27, 17, 59 | 27 | 25 |
| Calendar | 115 | 25, 26, 37 | 26 | 25 |
| Battery | 26 | 11, 12, 16 | 12 | 11 |
| Media Center | 35 | 21, 59, 11 | 21 | 9 |
| Capture | 71 | 9, 10, 12 | 10 | 29 |
| Notifications | 94 | 2, 2, 2 | 2 | 3 |

30 of 30 repeat switches took under 80 ms. The slowest was 68 ms. The result covers this route in one session. It does not establish a bound for every pair of pages or every system load.

## Wallpaper picker

Preparing the layout at startup stayed out of the branch. In six alternating pairs it barely changed first-open time, raised idle memory and made several repeat launches slower. All launches selected the expected fixture image and acquired keyboard focus. Timings start immediately before the native toggle. A mapped layer can still be waiting for the selected wallpaper.

| Picker experiment | Idle PSS (MiB) | First map (ms) | First focused frame with image (ms) | Repeat map (ms) | Repeats ≥50 ms |
| --- | --- | --- | --- | --- | --- |
| Normal | 82.13 | 55.95 | 149 | 25.45 | 0/18 |
| Precompiled layout | 82.93 | 55.25 | 146 | 38.15 | 4/18 |

The table reports medians. The first launch in each shell ran before three repeats. The test used the shell just before the shorter page resizes were added.

## Lock launcher and terminal

We compared [`a096c38`](https://github.com/AnesuBlessed/minimal/commit/a096c387f8920eddce745a708667585dccb5c4a8) with [`e316ace`](https://github.com/AnesuBlessed/minimal/commit/e316ace2726346a498af11207424a011b6cd6c55). The lock launcher reduced task starts from 37 to 26 in every one of 14 pairs. The median from launch to the mock locker went from 46.9 to 36.3 ms, faster in 14 pairs. All pairs used primed caches, real date helpers and stubbed desktop services. Real lock-screen visibility, the 500 ms goal and password entry remain unverified.

Foot ran with the project configuration, generated palette and Fish prompt in a private desktop. Fish finished emitting the first prompt at 719.6 ms. A test key reached its Fish binding at 775.3 ms. The next eight launches had medians of 85.1 and 102.2 ms. The input time includes dispatch through wtype. These readings leave the 100 ms input goal open.

## Verification

- [`1ce2b44`](https://github.com/AnesuBlessed/minimal/commit/1ce2b44db96dafc168b3b2a841dd33a258abd47d) pauses six hidden busy animations. [`4c0fa38`](https://github.com/AnesuBlessed/minimal/commit/4c0fa383da98c71e654a7e11dea877378c8ff7c9) defers unused Island content. The original volume and brightness rendering stayed in place after a visual comparison. All 23 recorded state and geometry checks matched.
- [`7d9ed5a`](https://github.com/AnesuBlessed/minimal/commit/7d9ed5a90e4b32212fc6e71764deb1b15fbc5a00) prevents clipboard preview timers from restarting after close or on text-only histories. The tests cover filtering, image requests and closing the panel.
- [`a096c38`](https://github.com/AnesuBlessed/minimal/commit/a096c387f8920eddce745a708667585dccb5c4a8) keeps the full opening duration, reaches the page margins earlier and shortens resizes while a page is already open. All 26 local suites and [GitHub checks](https://github.com/AnesuBlessed/minimal/actions/runs/52907626370) passed.
- [`b60a05d`](https://github.com/AnesuBlessed/minimal/commit/b60a05d1ced284a2ec5c6c52fca618d291ade17c) combines the date check and link operation for a warm lock and reduces cache lookup work. The [first CI run on this change](https://github.com/AnesuBlessed/minimal/actions/runs/52908310903) exposed a cache collision when two edits were one nanosecond apart.
- [`e316ace`](https://github.com/AnesuBlessed/minimal/commit/e316ace2726346a498af11207424a011b6cd6c55) uses the full modification timestamp and a field separator that preserves spaces. I reproduced the collision with Ubuntu’s uutils 0.8.0. The same regression test passed with GNU coreutils 9.12 and uutils after the change. The local lock layout, runtime and shell suites passed. [The subsequent CI run](https://github.com/AnesuBlessed/minimal/actions/runs/52909424061) passed shell tests but caught a timing assumption in an existing launcher regression test.
- [`288c342`](https://github.com/AnesuBlessed/minimal/commit/288c342e9f8f7bbfe4360b3f68183e0aca0ff1e2) pins directory and file timestamps in that test. The production runtime is identical to [`e316ace`](https://github.com/AnesuBlessed/minimal/commit/e316ace2726346a498af11207424a011b6cd6c55). All 118 local Rust binary unit tests passed. The launcher regression also passed 100 consecutive reruns. [GitHub checks for the final revision](https://github.com/AnesuBlessed/minimal/actions/runs/52910257151) passed. The full test suite passed 26 of 26 checks locally and on GitHub with zero skips. The headless shell passed on GitHub with 41 whole-host task starts in one minute against the limit of 50. This is separate from the installed desktop.

The [CSV](optimization-phase5.csv) includes individual samples from the measured runs and separately labelled experiments. It uses the existing lab format. The original temporary captures and local lab wrappers are unavailable in this repository. See [the assignment](TASK.md) for the repeatable measurement procedure and the limits of headless comparisons.
