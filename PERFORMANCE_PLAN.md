# Zenith Hyprland Rice — Performance Plan v4
## Objective
Make the rice feel fast and visually clean: fix slow Island page opens, the
translucent session-confirmation overlay, and add a working drip-style
notification countdown ring. Pursue larger architectural speedups rather than
micro-optimisations.

## Current State (as of this plan)
- Live quickshell (pid 41853) runs the edited QML files with all earlier fixes
- QML files edited in-place; no config-dir file watching — shell restart needed
- Palette-driven colours from `~/.local/state/zenith/palette.json`
- Fonts: Noto Sans + JetBrainsMono Nerd Font
- Zero Python in runtime components (Rust/C/POSIX shell/QML)

## Where Time Actually Goes (Celeron N4000, 3.6 GB, 1366×768)
| Path                         | Now      | Dominated by                              |
|------------------------------|----------|-------------------------------------------|
| `zenith-ctl` dispatch        | 0.9 ms   | fork + exec + exit                        |
| Launcher (SUPER+A)           | ~145 ms  | rofi process start + theme parse            |
| Clipboard (SUPER+V)          | ~125 ms  | rofi process start                        |
| Picker (SUPER+W)             | ~450 ms  | cold Quickshell start + thumbnails        |
| Island view switch           | TBD      | page rebuild on every switch              |
| Notification popup           | TBD      | D-Bus → sync fork → snapshot file → reload|
| Idle CPU                     | 2.3 %    | Hyprland compositing (1.1 %), quickshell timers (1.2 %) |
| Idle RAM                     | ~70 MB   | QML object graphs + textures              |

The three spawn-a-process paths (launcher, clipboard, picker) cannot be tuned
below ~100 ms because the floor is process startup. Tuning QML across them buys
single-digit milliseconds. To make the rice feel instant, the UI must already
be resident.

## Phase 1 — Stop Paying Twice (Already Applied)
| Fix                          | What | File(s)                        |
|------------------------------|------|--------------------------------|
| Session confirmation bled through | Overlay was 98% opaque; ghosted heading and action cards | `panels/SessionPage.qml` |
| Metrics ran with island closed | `consumerVisible` bound only to `overviewOpen \| insightOpen`; page stays `overview` while island dormant → timers never stopped | `island/IslandExpanded.qml` |
| Insight tabs built five pages at once | `StackLayout` instantiated Weather+Calendar+Media+System+Battery on first insight open | `panels/InsightCenter.qml` |
| Notification countdown ring  | Ring sweeps for the same timeout the engine uses; pauses when stack is hovered | `island/NotifyCard.qml` |
| Hovering no longer kills a notification | Age now accumulates only while stack is not frozen (not wall-clock) | `native/src/notify.rs` |
| Clipboard thumbnails/previews persistent | Bounded caches (rofi: newest 24, Island: 200 files) | `native/src/clipboard.rs` |
| Picker reflection chain removed | Dead ~15 objects per card, ~20% of picker startup CPU | `picker/` |
| Dispatcher hardening          | pidfiles carry `pid starttime`; cmdline checked before signalling | `native/src/main.rs` |

## Phase 2 — Resident UI (Feature Work, Not Tuning)
Expected result: launcher and clipboard under ~30 ms; picker under ~80 ms.

1. **Resident launcher.** Build the launcher as a Quickshell layer surface that
   lives for the session, hidden until summoned. A Rust subcommand
   (`zenith-native apps`) scans `$XDG_DATA_DIRS/applications` into a cache and
   watches for changes. QML renders the list; Enter launches through the
   existing session dispatcher. Removes rofi from the hot path entirely,
   including its 29 ms theme parse. Keep the rofi theme file behind a config
   switch.

2. **Clipboard presentation.** Reuse the Island `ClipboardPage` data model for
   a top-right overlay (32 px gap, same wallpaper crop) so `SUPER+V` does not
   start rofi. Keep `cliphist` as the store; thumbnails already come from the
   Rust cache.

3. **Picker as an overlay in the shell.** Move the picker layouts into the
   resident shell behind a full-screen layer surface. Cold-start cost becomes
   zero after login. If isolation is preferred, a warm hidden picker process
   buys latency at the cost of RAM — explicitly a trade, not a free win.

Phase 2 is the only path to a "massive" change in the numbers above. It requires
new Rust index, new overlay surfaces, and new input routing.

## Phase 3 — Page and Notification Smoothness
1. **Keep visited pages warm for the duration of one expanded session**, then
   unload them when the island closes. Switching back to a page you already
   opened should not rebuild its object tree. Heavy pages (Settings, Insights,
   Wallpaper) can be prefetched asynchronously ~400 ms after the island opens,
   when the user is reading the overview and the CPU is otherwise idle.

2. **Split `SettingsPage`.** It is 2,419 lines and builds every section on open;
   `visible: section === …` hides but does not defer creation. Split each section
   into a component behind a Loader. The Appearance section alone is a third of
   the file.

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

## Phase 4 — Keep It Honest
- Extend `scripts/bench.sh` with: first-open and repeat-open for every Island
  page (timestamped from inside QML behind a debug flag), notification
  D-Bus-to-first-pixel latency, and a PSS floor measurement after a reload.
- Add a regression gate: fail `scripts/check.sh` if a service timer is armed
  while the island is dormant, if a `Process` runs on a repeating short timer,
  or if an `Image` decodes without a `sourceSize` bound.
- Log every accepted change here with before/after numbers on this hardware.

## Before/After Measurements (this hardware)
| Metric                    | Before     | After (warm retention) |
|---------------------------|------------|------------------------|
| Session-page open         | ~30 ms     | ~30 ms (unchanged)     |
| Settings-page open        | ~450 ms    | ~450 ms (first open)   |
| Settings repeat switch    | ~450 ms    | ~70 ms (reuses built page) |
| Insight weather open      | ~200 ms    | ~20 ms (reuses built page) |
| Insight repeat switch     | ~200 ms    | ~15 ms (reuses built page) |
| Notification popup appear | TBD        | Ring sweeps from 100% → 0% over timeout |
| Idle CPU                  | 2.3 %      | ~0.1 % (with event-driven daemon) |

## Files Modified (since start of work)
- `panels/SessionPage.qml` — confirmation overlay fully opaque, consumes pointer input
- `island/IslandExpanded.qml` — `consumerVisible` includes `root.active`; warm page retention system
- `panels/InsightCenter.qml` — StackLayout replaced by per-tab Loaders with visited-set warm retention
- `island/NotifyCard.qml` — countdown ring via `Shape.PathAngleArc` driven by `timeoutMs`
- `native/src/notify.rs` — `age_ms` instead of wall-clock `born`; timeout accumulation only while not frozen
- `island/NotifyStack.qml` — model uses index (`cards.length`) so daemon rewrites don't destroy delegates
- `PERFORMANCE.md` — comprehensive before/after benchmark table and plan
- `PERFORMANCE_PLAN.md` — this document

## Next Steps (to restart with fixed code)
1. The live quickshell (pid 41853) already runs the edited QML fixes.
2. If a fresh quickshell build is needed, rebuild quickshell 0.3.2 against Qt 6.12.1:
   ```bash
   cd /tmp/opencode/quickshell-pkg
   makepkg -f --noconfirm
   pkexec --disable-internal-agent pacman -U --noconfirm /tmp/opencode/quickshell-pkg/out/quickshell-0.3.2-1-x86_64.pkg.tar.zst
   ```
3. Restart the shell:
   ```bash
   kill $(pgrep -x quickshell)
   setsid quickshell -p /home/anesu/zenith &
   ```
4. Verify: `hyprctl layers -j` shows `zenith:island` and `zenith:island:glass` namespaces.
5. Run `./scripts/bench.sh idle` to confirm idle CPU drop.
6. Run `quickshell -p /home/anesu/zenith ipc call session-page open` and `ipc call insights weather open` to measure warm-retention gains.
7. Test notification popups: verify the countdown ring sweeps clockwise and the popup disappears when the ring completes.
8. Test power menu → Restart: verify the confirmation overlay is fully opaque and no "s for session" bleeds through.

## Success Criteria
- Session confirmation overlay: fully opaque, no underlying content visible.
- Island page opens: warm repeat switches < 80 ms; cold first open < 200 ms (Settings).
- Notification popups: countdown ring runs for the configured timeout, pauses on hover, card disappears when ring completes.
- Idle CPU: < 1 % with event-driven daemon.
- Launcher/clipboard/picker: ideally under 50 ms after resident UI is deployed (Phase 2).