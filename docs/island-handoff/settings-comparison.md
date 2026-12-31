# Minimal · Settings and Island optimization

Compared b72bfb6 with df27983 on perf/extreme-isolation. Eight pairs ran in alternating order, each in a fresh Qt Quick process with the QML disk cache disabled. The offscreen 800 × 550 window used software rendering and stub desktop services. These measurements exclude compositor latency and the rest of the desktop.

| Median | Before | After | Change |
|---|---:|---:|---:|
| Settings load CPU | 223.05 ms | 102.05 ms | -54.2% |
| Added anonymous PSS at open | 6.45 MiB | 2.77 MiB | -57.0% |
| Added anonymous PSS after tour | 10.52 MiB | 7.71 MiB | -26.7% |
| Sum of CPU during measured actions | 284.26 ms | 167.97 ms | -40.9% |
| Palette CPU | 0.20 ms | 3.08 ms | +1440.0% |
| Advanced CPU | 0.21 ms | 4.75 ms | +2161.9% |
| Apps CPU | 4.88 ms | 6.68 ms | +36.9% |
| Appearance CPU | 11.73 ms | 4.92 ms | -58.1% |
| Dashboard CPU | 5.03 ms | 6.16 ms | +22.5% |
| Island CPU | 12.48 ms | 6.59 ms | -47.2% |
| Geometry CPU | 9.71 ms | 11.29 ms | +16.2% |
| Content CPU | 16.19 ms | 12.94 ms | -20.0% |
| Hover CPU | 0.75 ms | 7.96 ms | +961.3% |

CPU covers the request through Loader.Ready for opening, then synchronous property changes for subsequent actions. The sum excludes waits and frame grabs. The [CSV](optimization-phase4.csv) also records elapsed time through a window grab, which can include part of the entry animation. Memory is the change in Pss_Anon since the inactive expanded Island was created. Idle shell PSS requires a separate compositor test.

All 12 settled Settings screenshots matched pixel for pixel. In a separate hover fixture with media, networking, Bluetooth, battery and keep-awake unavailable, the visual tree fell from 69 to 44 items. With all five restored it returned to 69 at the same width.

The source check, lint, QML suite and standalone shell JavaScript assertions passed. The full run passed 19 of 26 suites. Socket restrictions blocked Rust, native clients, agents, apps, care, session and shell tests, as well as the separate smoke test. No live desktop changes.


## Full-access verification

The three commits from the original bundle are now on [perf/extreme-isolation](https://github.com/AnesuBlessed/minimal/tree/perf/extreme-isolation). All 26 suites passed locally with no skips. [GitHub Checks](https://github.com/AnesuBlessed/minimal/actions/runs/52748288935) passed on 7e110a1, including the real shell in a private Wayland session. The [hardware measurements and task counts](optimization-phase4.csv) cover both the fresh and settled shell. The active login stayed on main.
