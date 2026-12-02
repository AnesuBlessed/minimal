# Performance plan

This document is the working plan for latency, idle cost and robustness. It is
ordered by user-visible impact per unit of risk, not by how interesting the
change is. Every figure comes from `./scripts/bench.sh` on the reference
machine (2-core Celeron N4000, 3.6 GB RAM, Intel UHD 600, 1366×768, Qt 6.12.1);
re-run it after any change instead of trusting this table.

## Where the time actually goes

| Path | Now | Dominated by |
| :--- | ---: | :--- |
| `zenith-ctl` dispatch | 0.9 ms | fork + exec + exit |
| Launcher (`SUPER + A`) | ~145 ms | rofi process start + theme parse (~29 ms) + icon theme |
| Clipboard (`SUPER + V`) | ~125 ms | rofi process start |
| Picker (`SUPER + W`) | ~450 ms | cold Quickshell start (~300 ms is a blank Quickshell) + thumbnails |
| Island view switch | `TBD` | page rebuild on every switch (Loader `active` destroys the page) |
| Notification popup | `TBD` | D-Bus → sync fork → snapshot file → FileView reload |
| Idle CPU | 2.3 % of one CPU | Hyprland compositing (1.1 %), quickshell timers (1.2 %) |
| Idle RAM | ~70 MB shell, ~31 MB compositor | QML object graphs + Qt scene-graph textures |

The three spawn-a-process paths (launcher, clipboard, picker) are the ones that
cannot be tuned below ~100 ms, because the floor is process startup. Tuning QML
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
- **Notification countdown.** Popups show a ring around the app icon that
  sweeps for the same timeout the engine uses, and pauses when the stack is
  hovered. The delegate model is now an index (`cards.length`), so the daemon's
  per-frame snapshot rewrites no longer destroy and recreate every card.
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

Expected result: launcher and clipboard under ~30 ms; picker under ~80 ms.

1. **Resident launcher.** Build the launcher as a Quickshell layer surface that
   lives for the session, hidden until summoned. A Rust subcommand
   (`zenith-native apps`) scans `$XDG_DATA_DIRS/applications` into a cache
   (name, exec, icon, keywords, mime types) and watches for changes. QML renders
   the list; Enter launches through the existing session dispatcher. This
   removes rofi from the hot path entirely, including its 29 ms theme parse.
   Keep the rofi theme file for users who prefer it, behind a config switch.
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

Phase 2 is feature work, not tuning: new Rust index, new overlay surfaces, new
input routing. It is the only path to a "massive" change in the numbers above.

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
   snapshot every 32 ms while a card springs, and QML reloads the file. Keep the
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
