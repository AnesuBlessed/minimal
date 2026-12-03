# Performance plan

## Super+A dual-pane launcher study

Status: **original Rofi launcher restored; changes not yet benchmarked in a
live desktop.** Super+A runs `zenith-ctl toggle launcher`; Super+Tab uses the
window view of the same theme. The 960×420 dual-pane theme retains drun,
window, run, icons and wallpaper crops. No extra launcher or binding is used.

Rofi's desktop cache with reload disabled skips directory scans and can leave
installed/removed apps stale. The theme now disables that cache, scanning on
each open. This correctness-first choice may add startup cost. `-no-config`
skips additional system/user Rofi configuration parsing while retaining the
explicit theme and its configuration; user Rofi config overrides therefore do
not apply to these two views. This avoids redundant parsing but has not been
timed. Rofi still initializes the configured modes, including PATH scanning.
See [Rofi startup](https://github.com/davatorium/rofi/blob/next/source/rofi.c)
and [drun cache](https://github.com/davatorium/rofi/blob/next/source/modes/drun.c).

Picker grid and coverflow use antialiased rounded image masks, and coverflow
uses mipmapping for its skewed/scaled cards. Both background buffers in all
layouts use bounded source sizes. Masks add GPU texture/effect work, so the
speed/quality tradeoff needs measurement on the target hardware. Crops remain
individually published, not globally atomic across processes and outputs.

Benchmark cold and warm launcher opens, post-install/removal app freshness,
large app lists, picker selection and scrolling, GPU/memory use, and multiple
scales on a real desktop. `RUNS=10 ./scripts/bench.sh latency` measures
zenith-ctl invocation to Hyprland's `openlayer` event, not keypress, first
painted frame or input readiness. The generic `rofi` namespace can match an
unrelated surface; the benchmark opens and closes surfaces. No live Hyprland,
Rofi or Quickshell environment was available for visual or timing verification.

This document is the working plan for latency, idle cost and robustness. It is
ordered by user-visible impact per unit of risk, not by how interesting the
change is. Every figure comes from `./scripts/bench.sh` on the reference
machine (2-core Celeron N4000, 3.6 GB RAM, Intel UHD 600, 1366×768, Qt 6.12.1);
re-run it after any change instead of trusting this table.

## Historical Rofi baseline: where the time went

| Path | Historical | Dominated by |
| :--- | ---: | :--- |
| `zenith-ctl` dispatch | 0.9 ms | fork + exec + exit |
| Launcher (`SUPER + A`) | ~145 ms | rofi process start + theme parse (~29 ms) + icon theme |
| Clipboard (`SUPER + V`) | ~125 ms | rofi process start |
| Picker (`SUPER + W`) | ~450 ms | cold Quickshell start (~300 ms is a blank Quickshell) + thumbnails |
| Island view switch | `TBD` | page rebuild on every switch (Loader `active` destroys the page) |
| Notification popup | `TBD` | D-Bus → sync fork → snapshot file → FileView reload |
| Idle CPU | 2.3 % of one CPU | Hyprland compositing (1.1 %), quickshell timers (1.2 %) |
| Idle RAM | ~70 MB shell, ~31 MB compositor | QML object graphs + Qt scene-graph textures |

The historical launcher, clipboard and picker all spawned processes. Their
startup cost was material on the reference machine; there is no universal
100 ms floor, and the launcher takes that path by default. Tuning QML
across them buys single-digit milliseconds. To make the rice feel instant, the
UI has to already be resident.

## Phase 1 — stop paying twice (applied)

- **Session confirmation bled through.** The overlay was 98 % opaque, so the
  Session heading and action cards ghosted through it. It is now fully opaque
  and consumes pointer input.
- **Metrics ran with the island closed.** `consumerVisible` was bound to
  `overviewOpen || insightOpen`; the page stays `overview` while the island is
  dormant, so the 1 s/2 s/30 s `/proc` and disk timers never stopped. It now
  requires `active`.
- **Insight tabs built five pages at once.** A `StackLayout` instantiated
  Weather, Calendar, Media, System and Battery on the first insight open. Each
  tab now has its own Loader; a page is built when first selected and stays
  built for the session.
- **Notification delegates.** The delegate model uses an index (`cards.length`),
  so the daemon's snapshot rewrites no longer destroy and recreate every card.
  The countdown ring now reads the engine's actual remaining visible time;
  entrance/retraction and waiting overflow do not spend the countdown. Snapshots
  still update during the countdown, including while the card is stationary.
- **Hovering no longer kills a notification on release.** The engine measured
  wall-clock age, so a hovered card expired the instant the pointer left. Age
  now accumulates only while the stack is not frozen.
- **Clipboard thumbnails/previews are persistent and bounded** (rofi: newest
  24, Island: 200 files), so a login does not re-decode the whole history.
- **Picker reflection chain removed** (dead, ~15 objects per card, ~20 % of
  picker startup CPU).
- **Dispatcher hardening**: pidfiles carry `pid starttime`, and cmdline is
  checked before signalling, so a recycled PID cannot kill the shell.

## Phase 2 — remove the process starts (the real win)

The following are unmeasured ideas, not latency guarantees.

1. **Launcher.** Keep the original Rofi implementation and profile its existing
   modes, icon loading and startup on the target system. A resident replacement
   or second launcher is not part of the requested design.
2. **Clipboard presentation.** Reuse the Island `ClipboardPage` data model for a
   top-right overlay (32 px gap, same wallpaper crop) so `SUPER + V` does not
   start rofi. Keep `cliphist` as the store; thumbnails already come from the
   Rust cache.
3. **Picker as an overlay in the shell.** Move the picker layouts into the
   resident shell behind a full-screen layer surface. Cold-start cost becomes
   zero after login, and the picker no longer duplicates a 145 MB Quickshell
   process. If isolation is preferred, the alternative is a warm hidden picker
   process, which buys latency at the cost of RAM — explicitly a trade, not a
   free win.

The remaining overlay ideas are unimplemented feature work, not measured tuning.

## Phase 3 — page and notification smoothness

1. **Keep visited pages warm for the duration of one expanded session**, then
   unload them when the island closes. Switching back to a page you already
   opened should not rebuild its object tree. Heavy pages (Settings, Insights,
   Wallpaper) can be prefetched asynchronously ~400 ms after the island opens,
   when the user is reading the overview and the CPU is otherwise idle.
2. **Split `SettingsPage`.** It is 2 419 lines and builds every section on open;
   `visible: section === …` hides but does not defer creation. Split each
   section into a component behind a Loader. The Island section alone is a third
   of the file.
3. **Notification motion in QML.** The Rust engine currently writes a JSON
   snapshot every 32 ms while a card morphs or counts down, and QML reloads the file. Keep the
   engine as the source of truth for cards and expiry, but animate `y`/`opacity`
   with QML springs on card add/remove. That removes the 31 Hz file rewrite,
   JSON parse and property storm, and lets the daemon sleep at 100 ms whenever
   it is idle.
4. **Event-driven daemon.** Replace the 100 ms non-blocking accept loop with
   `poll()` on the socket (libc) so an idle daemon wakes only for commands and
   expiry deadlines. Current idle cost is 0.13 % of one CPU and 10 wakeups/s;
   this makes it effectively zero.

## Phase 4 — keep it honest

- Extend `scripts/bench.sh` with: first-open and repeat-open for every Island
  page (timestamped from inside QML behind a debug flag), notification
  D-Bus-to-first-pixel latency, and a PSS floor measurement after a reload.
- Add a regression gate: fail `scripts/check.sh` if a service timer is armed
  while the island is dormant, if a `Process` runs on a repeating short timer,
  or if an `Image` decodes without a `sourceSize` bound.
- Log every accepted change here with before/after numbers on this hardware.

### Circular System page gauges

The System insight uses small Canvas arcs that repaint on metric/color changes;
it reuses the existing visible-consumer sampling and keeps no chart history.
Foot now uses a translucent background and Hyprland's existing blur when
enabled; this can increase compositor GPU work. No on-device measurements were
made for either change.

### Notification and dashboard interaction pass

The notification hit rectangles follow the snapshots already delivered by the
native bridge; no new polling timer or notification daemon was added. Dashboard
notification age reuses the existing minute clock. No compositor performance
measurements were made.

### Lock and corner styling

The smaller shared surface radii do not add a polling loop. The lock clock
continues its existing update cadence and reads the local settings file; lock
power hover retains its existing polling interval. No live GPU, frame-time or
lock-screen measurements were made.

### Display overview

The display map requests a `hyprctl -j monitors` snapshot only when entered,
a monitor/configuration event occurs while open, or Refresh is pressed. It adds
no recurring poll. No live desktop frame-time or power measurement was made.

### Display scale preview

During an active scale preview, the visible Settings page polls helper status
once per second for its countdown. The independent watchdog sleeps for 20
seconds; neither runs a recurring poll outside a preview. No live performance
measurements were made.

Display mode previews use the same on-demand snapshot and temporary countdown
as scale previews; the mode list is bounded and virtualized. No live timings
were measured.

Orientation previews reuse the same on-demand display snapshot and watchdog as
scale and mode previews. No live performance measurements were made.

Display arrangement computes a bounded graph of at most 16 active outputs only
when a preview is requested. It uses the existing temporary watchdog and status
countdown. No live desktop performance measurements were made.

Saved display presets are read on entering the Displays section or changing the
selected output. They do not add background polling or a startup service.
No live disk, compositor or frame-time measurements were made.

Edge alignment adds a small calculation only when requesting an arrangement
preview. No live performance measurements were made.

The update tool builds in a temporary directory only when explicitly requested;
it does not add any background processes. Update build time and disk use have not
been measured on a target machine.

Backup and restore run only on demand and copy selected files; required time and
space depend on the user's configuration. The Settings sidebar uses a clipped
scrolling viewport rather than an always-growing column. Neither change has been
measured on a live desktop.

Display-map snapping evaluates twelve candidate edge positions per reference
output on drag release, not in a background loop. Expanded Island fit uses a
small arithmetic calculation when screen or layout geometry changes. Live frame
rate, latency and compositor behavior have not been measured.

The responsive lock layout runs once per lock, using a bounded monitor query and
a temporary config only when needed. The hover watcher converts the chosen scale
to integer hitboxes once on startup. No live lock latency was measured.
