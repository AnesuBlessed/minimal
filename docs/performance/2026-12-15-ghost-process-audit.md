# Minimal — ghost processes, leaks and resource audit (15 December 2026)

**Scope.** A source-level audit of this checkout (`042c1a9`, the tree merged with PR #133), done by reading every service, panel loader, script, native daemon and hot-path helper that can start a process or keep a timer/file alive. No measurements were taken on hardware in this pass; numbers quoted from the December 2026 desktop audit
([`2026-12-desktop-audit.md`](2026-12-desktop-audit.md)) are marked *prior* and are not re-verified here. Where a statement is a reading of the code (e.g. "no unbounded list exists"), it cites the file and function. Anything that could only be confirmed on a running session is listed under *Unverified* rather than claimed.

Method: four passes, each with an explicit acceptance question.

1. **Ghost processes** — can any helper outlive its owner or duplicate itself?
2. **Leaks** — is any list, file, log, temp file, fd, inotify watch, animation or timer unbounded?
3. **Performance weaknesses** — what wakes up, forks or scans while idle?
4. **Verdict vs the prior audit** — which prior FAILs/offenders still have a plausible cause in the current code?

---

## 1. Pass 1 — Ghost processes

**Question:** after a helper, shell restart, lock, logout or update, can a process survive that nobody will stop, or can two copies run?

### What is already sound (verified in code)

| Area | Mechanism | Where |
|---|---|---|
| Shell ownership of its watchers | `wallpaper watch`, `wallpaper library-watch`, `rofi cache-watch`, `notify daemon`/`notifyctl` all end with the shell: `PR_SET_PDEATHSIG` + `flock` + parent-PID check (`PARENT_CHECK = 1 s` reading `/proc/self/stat`) + `session_gone` marker | `native/src/daemon_watch.rs`, `library_watch.rs`, `rofi_cache_watch.rs`, `notify.rs` |
| Single `awww-daemon` | `wallpaper.watch` holds `wallpaper-watch.lock` (`flock`), restarts ≤ 5 / 600 s, then waits 10 min; log rotated at 256 KB; exits without restart when `minimal-session-ending` names this Hyprland instance | `native/src/daemon_watch.rs`, `scripts/sessionctl.sh stop_wallpaper_daemon` |
| Notification daemon | `notify.lock` `LOCK_NB`; socket `$XDG_RUNTIME_DIR/minimal/notify.sock` mode 0600; QML restarts with 2 s → 60 s backoff capped at 6; `notifyctl --stream` is one persistent client, restarted 1 s → 60 s | `native/src/notify.rs`, `services/NotificationBridge.qml` |
| Toggle targets | PID file stores `pid starttime`; signal only after `/proc/<pid>/comm` + cmdline match; `O_NOFOLLOW`/`O_CLOEXEC`; private runtime dir checked for ownership/symlink | `native/minimal-ctl.c` |
| Locks | `lock.sh`: `flock -n` on `$XDG_RUNTIME_DIR/minimal-lock-$uid.lock`, all children started with `9>&-` so an orphan cannot hold the guard; hover watcher killed and waited on exit; temp layout removed by `EXIT` trap | `scripts/lock.sh`, `lock-hover.sh` |
| Session helpers | systemd user services (`minimal-polkit/usbd/clipboard-text/clipboard-image/hypridle`), `Restart=on-failure`, `StartLimitBurst=5/120 s`, all `PartOf=minimal-session.target`; `sessionctl.sh` logout/reboot/shutdown stops the target | `scripts/session-services.sh`, `scripts/sessionctl.sh` |
| Polkit / usbd | One agent per session (existing D-Bus name → exit 0); `SIGCHLD` ignored so helper/rofi children are reaped by the kernel; each `Session` kills its helper and rofi on release | `native/minimal-polkit.c`, `minimal-usbd.c` |
| Display previews | Watchdog `nohup setsid … 9>&-` detached before any compositor change, acks via `ready.$token`, reverts after 20 s unless committed; at most 3 revert attempts | `scripts/displayctl.sh` |
| Shell restarts | Clean/TERM/INT/HUP exit is left alone; non-zero restarts after 1 s unless Hyprland is gone; 3 failures/120 s → rollback or safe mode; safe mode capped at 3; confirmation timer's `sleep` is killed with its subshell | `scripts/shell-run.sh` |
| Capture | Recording runs under one shell wrapper (`scanout on; exec wf-recorder …`) so `scanout off` always runs on exit; `busyGuard` (1 s) marks a helper stale after 2 checks and stops it past `helperTimeout` | `services/CaptureService.qml` |

### Finding 1.1 — `start_direct` helpers have no owner and are never stopped (real, narrow)

`scripts/session-services.sh` starts five helpers with `setsid -f "$0" run-…` when there is no systemd user manager or the unit files are missing (`start_direct`, lines 137–143). Nothing records their PIDs. `stop_services` (line 167) returns immediately when `user_manager` fails, and `sessionctl.sh` only stops `minimal-session.target`. The `awayctl.sh`, `idlectl.sh` and `lock.sh` paths all rely on `minimal-hypridle`/`hypridle` being stopped at logout.

In practice the direct helpers are mostly taken down by the session ending (Hyprland closes the Wayland socket → `wl-paste` exits; `sessionctl.sh` stops `minimal-session.target` and `pkill -TERM -u "$uid" -x 'awww-daemon|swww-daemon|hypridle'` on logout/reboot/shutdown). The one with no Wayland dependency is **`minimal-usbd`** (D-Bus only): after a logout without a user manager nothing signals it, so it lives until the user bus dies at session end. `stop_services` returning early when `user_manager` fails is the concrete gap: `session-services.sh stop` cannot stop what `start_direct` started. **Severity: low** (only on systems where the systemd user manager is absent or the units were never installed), **but the asymmetry is real**. Fix: write a PID file per direct helper in `$XDG_RUNTIME_DIR/minimal/` and signal it from `stop_services`, or fall back to a `pkill -u "$UID" -f "$0 run-(polkit|usbd|clipboard|hypridle)"` sweep there.

### Finding 1.2 — `idlectl.sh restart_idle` direct fallback can double hypridle (real, narrow)

Same file, line 41–44: when `minimal-hypridle.service` is not active, `pkill -x hypridle` is issued and then `setsid hypridle` without waiting for the old process to exit (the wait loop only runs in the systemd branch above). A second `hypridle` started in the same millisecond as the pkill results in two daemons → two lock/suspend listeners. The window is milliseconds and the next `restart_idle` collapses it, but the systemd branch explicitly waits 20 × 50 ms for this reason; the fallback should do the same. **Severity: low**, single-user machine, but it is the one duplicated-locker path I found.

### Finding 1.3 — `shell.qml` starts `minimal-native notify daemon` and `notifyctl` as direct children of Quickshell; a shell crash leaves them to `PARENT_CHECK` (by design, bounded)

Worth stating because it is the most common "is this a ghost?" question. `notify.rs` checks its original parent PID every second; if the shell dies, the daemon exits on its next tick (≤ 1 s later, or ≤ 100 ms+). `notifyctl --stream` has no PDEATHSIG itself — it is closed by the daemon's socket EOF when the daemon exits, or by Quickshell killing its children at process exit. Neither can persist after the shell session. No action.

### Finding 1.4 — `lock-status.sh snapshot` and `lock-avatar.sh` are fire-and-forget from `lock.sh` (bounded)

`lock.sh` launches both with `&` and `9>&-`; `snapshot` writes `/var/lib/minimal/lock-status.qml` via a `mktemp` + `mv`; `lock-avatar.sh` resizes with `magick` under `nice -n 15`. They cannot hold the lock (fd closed), finish in milliseconds-to-seconds, and have no loop. The `lock.sh` hover watcher does loop but checks `pgrep -x hyprlock` at a decreasing rate (4 Hz for 2 s → 0.5 Hz → 1.5 s) and exits when hyprlock is gone; it is also killed and waited on by `lock.sh` when hyprlock returns. No action.

### Finding 1.5 — `displayctl.sh` watchdog: bounded and deliberate

One watchdog per preview, `sleep 20`, at most 3 revert attempts, removes `ready.$token`, exits. The only leak-shaped thing is a stale `ready.$token` if the watchdog is `SIGKILL`ed before line 716; it is in `$XDG_RUNTIME_DIR/minimal-display-<sig>` which disappears at logout. No action.

### Pass 1 verdict

**No unbounded ghost processes.** Two narrow duplication/supervision gaps exist only without a systemd user manager (1.1, 1.2). Every long-lived helper has either PDEATHSIG, a lock file, a session-ending marker, or a systemd unit that stops it. Prior audit's "no children spawned during lock, no curl children" remains consistent with the code (weather is cache-only in `lock-status.sh`).

---

## 2. Pass 2 — Leaks

**Question:** is anything unbounded in count, size, time or file descriptors?

### Counted and bounded

- **Notification state** — `notify.rs` engine cards exit/expire; expired list is cleared on the next `sync` with no cards; `NotificationBridge.pending` dedupes `sync`/`hold`/`release` and `commandFailed` collapses to the newest state. No unbounded queue.
- **Settings writes** — coalesced by 250 ms `saveTimer`; `FileView` ignores the echo of `lastWrittenText`; unreadable JSON is quarantined once (`cp -p`), saves blocked until then.
- **Inotify watches** — wallpaper watcher caps at 512 folders (per-user budget shared), re-walks after each settle. It never removes watches for deleted folders until exit, so the count is bounded by `MAX_WATCHES`, not by history.
- **Thumbs** — written atomically (temp + rename), failures remove temp; picker index symlinks reconciled and stale entries deleted; clipboard thumbs pruned to live cliphist ids with `.tmp` sweeping.
- **Lock date images** — `lock_date.rs` prunes old sets, keeping the current one (`prune`), temp dirs removed on error.
- **State files** — `shell-run.sh` log trimmed at 400 lines → last 200; daemon watch log rotated at 256 KB; notifications snapshot written only when changed.
- **Queues in QML** — `NotificationBridge` coalesces; `AudioService` profile/state use one Process + busy flag; `IdleService`, `KeybindService`, `AvatarService`, `LoginVideoService` all collapse concurrent requests into one in-flight + pending flag.
- **Fds** — `displayctl` closes profile lock `exec 8>&-` after use; `lock.sh` closes fd 9 for every child; `polkit`/`usbd` close on every helper/session teardown; notification daemon socket 0600 and `flock` released on exit.
- **Temp files** — `export-theme.sh` `write_atomic` removes temp on failure; `capturectl` uses `mktemp -d` with `trap rm -rf`; `update.sh` has `EXIT` trap.

### Finding 2.1 — `thumbs.rs` temp-file name is shared per process, not per call (minor)

`thumbnail()` writes `.{name}.tmp-{pid}`. Two thumbnail generations in the same process cannot overlap (single-threaded loop), but the **library watcher and a manual `wallpaper thumbs` are two processes**, so the pid suffix is enough. The only leak is a leftover `.tmp-<pid>` if the process is `SIGKILL`ed mid-encode; nothing sweeps `thumbs/` temp files on start (unlike clipboard thumbs, which prune `.tmp`). One stale file per kill, at most, in `~/.cache/minimal/thumbs`. **Severity: trivial.**

### Finding 2.2 — `picker/layouts/shell-floating.qml` reveal fallback timer is a non-issue (checked, so it is not re-reported)

`revealFallback` (`interval: 700`, `running: true`, `repeat` default false) calls `main.reveal()`; `reveal()` sets `contentRevealed = true` and stops the timer, and the `Backdrop.onReadyChanged` path calls the same `reveal()` first if the image is ready sooner. The `if (contentRevealed) return` guard can only be reached on a second call after the first one already stopped the timer. Result: at most one 700 ms wakeup per picker open. No action.

### Finding 2.2b — the `Zn` picker singleton outlives the picker inside the shell process (small, permanent)

`picker/theme/Zn.qml` is registered as a QML singleton (`picker/theme/qmldir`: `singleton Zn 1.0 Zn.qml`). `PickerHost` only touches it when `open` becomes true (`target: root.open ? Zn : null`), so it is created on the **first** picker open — and QML singletons live for the engine's lifetime, so it is never destroyed when the picker closes. What stays resident after the first Super+W: three `FontLoader`s (Bebas Neue, Montserrat, Jost), two `FolderListModel`s on `~/.cache/minimal/picker` (they stat/re-scan when that directory changes — i.e. on every `wallpaper set`/library watcher refresh), two `FileView`s with `watchChanges: true` (palette.json and settings.json — these also keep an inotify watch and re-read on every theme/settings write), and the `thumbsProcess` `Process` object (idle once its one run finishes). Its timers are one-shot (`thumbsDelay`) or per-item (`retryTimer`) and do not run while closed. Small, bounded, ~a few hundred KB of QML objects and a handful of inotify watches; noted because it is the only "stays after close" object I found in the shell, and because the two `FolderListModel`s will re-scan the picker index whenever the library watcher refreshes it, even with the picker closed. No action needed unless memory headroom gets tight.

### Finding 2.3 — `AudioService.routingWatcher` restarts are capped at 5 but the counter resets only on a line of output (bounded, by design)

`watcherRestarts` resets to 0 on any `pactl subscribe` line. A `pactl` that starts and immediately dies without output will retry 5 times then stop — correct. A healthy one that restarts after pipewire restarts gets a fresh budget if it printed any line — fine. Not a leak.

### Finding 2.4 — `scripts/resident-apps.sh` rewrites its state file every minute; the file itself is bounded by the number of grouped apps

State is `key<TAB>since` per group, rewritten atomically via temp+mv. No accumulation. `load_desktop_index` allocates associative arrays per run and exits; nothing persists except the state file. **No leak.**

### Finding 2.5 — `native/src/notify.rs` tick rate is correct by construction (checked because it looks like a spin loop)

The daemon's loop (`notify::daemon()`, loop at lines ~857–970) waits via `clients.recv_timeout(wait)` and sleeps `TICK_MS = 8` only when `!settled` (`settled = resting() || !moving()`). `moving()` is narrow on purpose: a card is moving only while `entrance_ms < DROP_IN_MS` (650 ms), while exiting, or while its stack offset has not settled. A **steady countdown is not movement** — the loop wakes at `countdown_publish_interval()` (250 ms normal, 1000 ms reduced motion, `COUNTDOWN_PUBLISH_MS`/`REDUCED_COUNTDOWN_PUBLISH_MS`) or at the next expiry, whichever is sooner. At rest (`resting()`: no cards, or a non-hover hold such as the lock), the wait is the remaining time to the 1 s parent/lock check. So: 125 Hz for up to ~0.65 s per card entrance/exit burst, 4 Hz for a live countdown, 1 Hz at rest and locked. This matches the prior audit's "burst settles ≤ 1 % after ~48 s". No action; recorded so the `TICK_MS = 8` constant is not mistaken for a spin loop in a later review.

### Pass 2 verdict

**No unbounded memory, list, fd or disk growth found.** Temp-file leftovers: one stale thumbnail per hard kill (2.1).

---

## 3. Pass 3 — Performance weaknesses (idle cost and fork storms)

**Question:** with no window open and no input, what does Minimal still do?

### Always-on work found in the shell process

| Source | Rate | Cost note |
|---|---|---|
| `SystemService.metricsTimer` | 2 s visible / **10 s hidden** (`backgroundHistory: true`, `historyHiddenFactor: 5`, `triggeredOnStart`) | Each tick reloads `cpuStats` + `networkStats` FileViews (`/proc/stat`, `/proc/net/dev`). Small, but permanent even with the Island closed. |
| `NotificationBridge` daemon + notifyctl | event-driven: `recv_timeout` to the next 1 s parent check at rest; 250 ms countdown publishes; 8 ms only while a card animates in/out (≤ 0.65 s) | QML side has no polling timer. |
| `AppLifecycleService.autoTimer` | 60 s | One `resident-apps.sh` run: **full `/proc` scan with per-process forks** (`readlink exe`, `tr` on cmdline, `cat` on cgroup — 3 forks per PID; `stat`/`comm`/`statm` are builtin reads) **plus reading every `.desktop` file in every XDG dir every time** (`load_desktop_index`), plus `hyprctl clients -j` + `jq`. Prior audit: idle quickshell 0.193 % CPU mean; this is the largest single contributor to that spike every minute. |
| `AlertService.diskFirstCheck` → `diskTimer` | first at 120 s, then 900 s | `df` child every 15 min. |
| `HealthSettle` (BatteryService) | 60 s one-shot after health file changes | none at rest. |
| `healthTick` | 30 min | tiny. |
| `historySampler` | 60 s while Battery page wanted | `battery-history.sh`. |
| `MediaService.availabilityPoll` | if no player: fires once (`!eventsEnabled`) then stops. With an idle player present: 5 s. | `resolveActivePlayer` runs in-process (MPRIS) — no fork. |
| `WeatherService.refreshTimer` | 20 min (`refreshInterval: 1200000`) while configured | `curl` once per 20 min. |
| `BrightnessService.startupGuard` | one 900 ms timer at start | none. |
| `PolkitService.reconnect` | repeats 2 s → 30 s **only while not connected** | stops when connected. |
| `AudioSpectrum.spectrumTimer` | 50 ms **only while `MediaService.playing` and a user is watching** (`wanted: users > 0 && playing`) | bounded. |
| `WallpaperService.healthTimer` | 20 s **only while backend not ready** | bounded. |
| `CaptureService` timers | all gated by `busy`/`recording`/`stopping` | bounded. |
| `picker/layouts/shell-floating.qml:163` | one 700 ms one-shot at picker open | none after. |
| `shell.qml:174` | one 4 s one-shot at shell start → three `Process`es (`app-theme.sh apply`, `wallpaper library`, `loginVideoLibrary`) | each exits; `app-theme.sh apply` runs `gsettings`/config writes every login. |
| `safe/shell.qml:68`, `sddm/.../LockScreen.qml:43`, `LoginScreen.qml:171` | 1 s clock tickers | safe mode and greeter only. |

### Fork sources on idle / interaction

- **`audioctl.sh state`** — `AudioService` calls it on a 250 ms debounce after a `pactl subscribe` event; each call is `pactl -f json list` **twice** plus `jq` (lines in `audioctl.sh`), wrapped in `timeout 8`. With pipewire-volume-key spam this is the hottest path the shell has (prior audit launcher/clipboard numbers are unrelated). It is debounced and single-flight, so it is a cost, not a leak.
- **`ThemeExportService.refreshTimer`** — connected to `SettingsStore.valuesChanged` (the auto-generated change signal of `property var values`, so **any** settings change: every slider step, every Island layout click) and `Theme.colorsChanged`; 150 ms debounce then `export-theme.sh` (bash + jq ×~8 + `manage-theme-integration.sh`). A drag that ends in one value change costs one export; coalesced correctly by `refreshPending`.
- **`resident-apps.sh`** — see table; biggest always-on child.
- **`lock-hover.sh` + `lock-status.sh powerhint`** — during lock: 4 Hz `hyprctl cursorpos` for 2 s, then 2 Hz, then 0.67 Hz; each `powerhint` tick is a shell + `lock-status.sh` child (builtins only on the resting path — by design, comment at line 375). Prior audit measured hyprlock's own CPU at 9 % mean and CPU busy 35 % during lock; the shell helpers are a small slice of that but are part of the 657 ms lock-open latency budget only at start-up, not during idle lock.
- **`lock.sh` start-up path** — before hyprlock: `awayctl lock-prep` (background), `lock-avatar.sh` (background, `nice -n 15`, runs `magick` every lock if an avatar override exists), `lock-status.sh snapshot` (background, `nice -n 15`; runs `weather` + `wifi` → **`nmcli` ×2 + `awk` ×2**, plus `battery` and `media` subshells and a `jq` pass), `lock-day.sh fresh/link` (foreground, up to 0.5 s timeout), `lock-layout env` cache miss (foreground), `notifyctl hold` (background), `sound.sh lock` (background). On the **critical path** are: `stat` ×1, `lock-day.sh link`, `notifyctl hold` start (no wait), and `hyprlock` itself. The prior 657 ms median is consistent with hyprlock init dominating. `snapshot` is already niced and backgrounded, so its direct effect on the lock is limited to CPU/IO contention on a 2-core machine during the same ~100 ms window; it is only needed by the SDDM greeter (`/var/lib/minimal/lock-status.qml`), not by the lock, so deferring the `nmcli` part (or the whole snapshot) until after hyprlock is painted is still the cleanest micro-win (Improvement 3.2).

### Finding 3.1 — Resident-app reaper is the single biggest idle fork source

Every 60 s, `resident-apps.sh` (bash, ~550 lines) does:
`for dir in /proc/[0-9]*` → per PID: `<stat` (builtin), `read comm` (builtin), **`readlink exe` (fork)**, **`tr '\0' ' ' < cmdline` (fork)**, `statm` (builtin), **`cat cgroup` (fork)**; then `load_desktop_index` reads every `.desktop` file in `~/.local/share/applications` + each `XDG_DATA_DIRS/applications` (pure bash, but on a cold page cache it is disk I/O); then `hyprctl clients -j` (fork) + `jq` (fork). On a 100-process desktop that is ~300–400 forks every minute even when **there is nothing to reap** — `autoTimer` is gated on `root.started && root.enabled` (`Config.apps.closeUnused`), which defaults to **true**, so the scan runs on every out-of-the-box desktop. The reaper also *forks itself* via `Process` (Quickshell spawns bash), so the count is real.

This is the largest avoidable steady-state cost in the repo for the "ghost/leak/performance" brief. Options (in order of effort): skip the scan entirely if the last scan found no groups younger than `MIN_AGE` (cache the candidate set from `hyprctl clients -j` `pid` list first: only PIDs not owning a window need `exe`/`cmdline`/`cgroup`); replace the per-PID forks with a small Rust subcommand (`minimal-native apps scan`) that reads `/proc` directly and prints the same JSON; or at minimum `cat /proc/<pid>/cgroup` → `$(< ...)` builtin (it already does that for stat/statm but not cgroup/cmdline).

### Finding 3.2 — Lock start-up path: snapshot overlaps hyprlock's first frame (small)

`lock-status.sh snapshot` runs backgrounded under `nice -n 15` (`lock.sh:41`), but still in the same ~100 ms window as hyprlock's first frame: `weather` (cache read + `jq`), `wifi` (`nmcli` ×2, each with a pipe to `awk`), `battery` (two `cat`s), `media` (subshell) and one `jq` pass on `weather.json`. On a 2-core Celeron that competes for CPU with hyprlock's start-up, which is exactly what the 657 ms lock budget measures. The snapshot is written only for the SDDM greeter (`/var/lib/minimal/lock-status.qml`); the lock screen itself does not read it. Cheap win: start the snapshot after hyprlock is running (background `hyprlock`, then snapshot, then `wait`), or drop the `wifi`/`battery` fields (the greeter can call `lock-status.sh` itself) and keep the snapshot to the cached `jq` pass.

### Finding 3.3 — Blur-off marker lived in `/tmp` when `XDG_RUNTIME_DIR` is unset

`shell.qml:28`: `(Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/minimal-blur-off"`. Any other `XDG_RUNTIME_DIR`-less caller (a test harness, a shell started outside a session) writes a world-readable marker in `/tmp`. This is a correctness/security nit rather than a perf leak (`minimal-ctl.c blur_is_off` requires `XDG_RUNTIME_DIR` and returns 0 otherwise, so the marker is ignored in that case anyway) but it is sloppy: a stale `/tmp/minimal-blur-off` can never be honoured, yet is created. Use `cache` fallback (`~/.cache/minimal/`) like every other service.

### Finding 3.4 — Notify daemon tick rate: bounded, no change recommended

See Finding 2.5. `TICK_MS = 8` applies only while a card animates in or out (≤ 650 ms each); a steady countdown wakes 4×/s and a resting or locked daemon 1×/s. The prior audit's burst settling curve is consistent with this. No action.

### Finding 3.5 — Historical/known, unchanged

- Prior audit's three FAILs (lock 657 ms, picker 476.7 ms, launcher 126.3 ms / clipboard 121.6 ms) are not caused by any leak or ghost found here. Picker's 60.9 % CPU in the first 700 ms is the thumbnail native process competing with Quickshell start-up; nothing in this pass changes that picture.
- `awww-daemon` SIGABRT ×3: the session-ending marker and the watcher's restart (`daemon_watch.rs`) are the mitigation; the crashes themselves are upstream awww. No new evidence either way in this read-only pass.

---

## 4. Pass 4 — Verdict vs the prior audit

| Prior finding | Still supported by current code? | Note |
|---|---|---|
| Lock 657 ms FAIL | Yes, mechanism unchanged; snapshot (`nmcli` ×2) still overlaps hyprlock start (3.2) | `lock-day.sh` cache miss path guarded by 0.5/3 s timeouts |
| Picker 476.7 ms FAIL | Yes | no change on the open path; 700 ms reveal/thumbs delay still present and correct |
| Launcher 126.3 / clipboard 121.6 ms FAIL | Yes | `minimal-ctl.c` fast path is direct `execvp`; cost is rofi + Hyprland mapping |
| Wallpaper 830 ms PASS | Yes | `daemon_watch` and transaction unchanged in principle |
| Idle quickshell 0.193 % / 164.6 MB PASS | Yes, with one caveat | 60 s resident-app scan (3.1) is the spikiest recurring wakeup; `SystemService.metricsTimer` at 10 s hidden is the other constant |
| Notification burst ≤ 1 % after 48 s | Consistent | `TICK_MS` 8 ms is entrance/exit only (≤ 650 ms/card), 4 Hz countdown, 1 Hz at rest — see 2.5 |
| Idle total PSS 294.8 MB | Not re-measured | no code change suggests a regression; `gc()` reclaim timer in IslandExpanded and prewarm pages are bounded |
| awww-daemon SIGABRT ×3 | Unchanged | mitigated by watcher + session-ending marker |
| Blur GPU 54.64 % vs 46.44 % | Unchanged | `shell.qml` blur saver only toggles when `blurOffOnBattery` is on and on battery |

### Top five actions (ranked by expected return per effort)

1. **Make `resident-apps.sh` cheap when there is nothing to reap** (3.1): `hyprctl clients -j` first, then only inspect PIDs not in `WINDOW_SET`; convert `cat cgroup` and `tr cmdline` to builtins; skip `load_desktop_index` if no candidate PIDs. Expected: most of the once-a-minute fork burst gone.
2. **Move `lock-status.sh snapshot` off the lock's first-frame window** (3.2): run it after hyprlock starts, or drop its two `nmcli` calls and keep the cached `jq` pass.
3. **Direct-mode session helpers** (1.1, 1.2): PID files or a pkill sweep in `stop_services`; add the 20 × 50 ms wait in `idlectl.sh restart_idle` fallback.
4. **Cleanups**: `/tmp/minimal-blur-off` fallback (3.3), sweep `thumbs/.*.tmp-*` on `wallpaper thumbs` (2.1), and decide whether the `Zn` singleton (2.2b) is worth tearing down on picker close.
5. **Re-measure** with `perf-snapshot.sh --kv` before and after 1 and 2 to confirm the fork-count and lock-latency deltas (see §5).

None of items 1–4 is a memory leak or a ghost process in the strict sense; the only true correctness gaps are 1.1/1.2 under a no-systemd session.

---

## 5. Unverified (needs a live session)

- Actual fork counts per minute with the reaper active vs paused (`perf-snapshot.sh --kv` has `new_processes_per_minute`).
- Whether any direct-started helper survives logout without systemd (1.1) on this machine — `sessionctl.sh` and logind normally take the session down.
- `smaps_rollup` PSS drift over hours with notifications arriving (prior audit showed flat 140.5 → 144.7 MB during burst).
- Whether `nmcli` inside `lock-status.sh snapshot` measurably affects the 657 ms lock figure (needs the bench from the prior audit re-run with snapshot disabled).

## 6. Files read for this audit

`services/*.qml` (all 29), `core/*.qml` (Config, SettingsStore, ShellState, ShellActions, SafePanel, Theme, Icons), `shell.qml`, `safe/shell.qml`, `island/IslandHost.qml`, `IslandController.qml`, `IslandExpanded.qml`, `IslandDormant.qml`, `NotifyCard.qml`, `panels/*Control.qml` (Display*), `ControlCenter.qml` (timers), `picker/PickerHost.qml`, `picker/layouts/shell-floating.qml`, `picker/theme/Zn.qml`, `sddm/silent/components/{Lock,Login}Screen.qml`, `hypr/autostart.lua`, `hypr/hyprlock.conf`, `scripts/*.sh` (all that start processes or timers), `native/src/{main,daemon_watch,library_watch,rofi_cache_watch,notify,config,transaction,wallpaper,thumbs,clipboard,sensors,lock_date}.rs`, `native/{minimal-ctl,minimal-polkit,minimal-usbd,minimal-bench}.c`, `tests/` listing and `docs/DEVELOPMENT.md`.

---

## 7. Follow-up: fixes landed for findings 1.1, 1.2, 2.1, 3.1, 3.2, 3.3

These are the code changes made in response to the audit, with what was actually verified locally (bash test suites and synthetic `/proc` runs in the sandbox — **not** on the Celeron laptop hardware, so §5's live measurements are still open).

- **1.1 direct-mode helpers** — `scripts/session-services.sh`: each `run-*` records `pid starttime` (from `/proc/<pid>/stat`, field 22) in `$XDG_RUNTIME_DIR/minimal/session-helper-<name>.pid` (0600, user cache fallback, never `/tmp`); `stop_services` now stops units when a user manager exists **and** always calls `stop_direct`, which verifies the recorded start time, signals the helper's own process group when it is a session leader (`setsid`), waits up to 1 s and escalates to `KILL`. `sessionctl.sh` logout/reboot/shutdown also calls `session-services.sh stop-direct`, so the `minimal-usbd` case (no Wayland dependency) is covered. Unit launches are skipped via `INVOCATION_ID`. Verified with fake helpers: 5 direct helpers started, `stop` and `logout` leave none behind and remove the pid files; `tests/session-tests.sh` and `tests/shell-tests.sh` pass.
- **1.2 `idlectl.sh` fallback wait** — the non-systemd branch now waits `20 × 50 ms` for `pgrep -x hypridle` to clear after `pkill`, exactly like the systemd branch, before `setsid hypridle`. `tests/idle-tests.sh` passes.
- **2.1 `thumbs.rs` temp sweep** — `generate_reporting` calls `sweep_temps()` before generating: removes `.<name>.tmp-<pid>` leftovers only when they are regular files (not symlinks) and `/proc/<pid>` no longer exists. New unit test `stale_temp_files_are_swept` added. **Not compiled here** (no cargo in this sandbox); CI runs `cargo test`.
- **3.1 resident-apps.sh cost** — per PID the scan now forks zero external commands: `readlink exe` → first path line of `/proc/<pid>/maps` (readlink(1) kept only as fallback), `tr cmdline` → `mapfile -d ''` + `${args[*]}`, `cat cgroup` → `IFS= read -r -d ''` on an fd, and `SELF_CGROUP`, `/proc/uptime`, `date` use builtins/`$EPOCHSECONDS`. `hyprctl`+`jq` is one jq pass instead of two, `printf | jq` pipelines are here-strings, and the three output jq calls are one. State file is not rewritten when unchanged. Measured locally with 12 sleeper processes: old 0.287 s → new 0.072 s (~4× faster; user+sys CPU 0.293 s → 0.072 s). `tests/app-reaper-tests.sh` passes.
- **3.2 lock snapshot timing** — `scripts/lock.sh` no longer starts `lock-status.sh snapshot` before hyprlock. It is started as `( sleep 0.5; exec $LOW lock-status.sh snapshot ) 9>&- &` right before hyprlock, so the two `nmcli` calls no longer overlap the first frame and the guard fd stays closed. `tests/lock-runtime-tests.sh`, `tests/lock-layout-tests.sh`, `tests/shell-tests.sh` pass. The lock-latency delta itself still needs `tools/lock-bench.sh` on the laptop.
- **3.3 `/tmp/minimal-blur-off` fallback** — `shell.qml:syncBlurMarker()` returns early when `XDG_RUNTIME_DIR` is unset instead of creating `/tmp/minimal-blur-off` (which `minimal-ctl.c blur_is_off()` would ignore anyway).

All 25 runnable suites in `scripts/test.sh --quick` passed locally (11 skips: no shellcheck/ruff/cargo/PySide6/qmlformat/fish/ffmpeg/lua/libsystemd in this sandbox).

---

## 8. Follow-up: Zn singleton (2.2b) and the lock snapshot (3.2, second pass)

The earlier follow-up (§7) deferred 2.2b and handled 3.2 by moving the snapshot after hyprlock started. This pass closes both properly. Only the changes are described; nothing here needs a new measurement on this sandbox (see §5 for the laptop-only numbers).

### 2.2b — `Zn` now sleeps with the picker

`picker/theme/Zn.qml` is a QML singleton (`picker/theme/qmldir`), so the object itself still lives for the engine's lifetime (destroying a singleton is not supported and would break the `Connections { target: root.open ? Zn : null }` binding in `PickerHost`). What changed is that it no longer *does* anything while the picker is closed:

- New `active` flag with `activate()` / `deactivate()`. `PickerHost.onOpenChanged` calls `Zn.activate()` on open and `Zn.deactivate()` on close, before the existing `root.closed()` + `Qt.callLater(gc)`.
- `pictureCounter` / `videoCounter`: were `FolderListModel`s alive from first open; now `Loader { active: root.active; sourceComponent: … }` over a `Component` holding the model. The folder worker thread and its inotify watch exist only while open — the index is no longer re-scanned on every `wallpaper set`/library refresh with the picker closed. `pictureCount` / `videoCount` read `item ? item.count : 0`.
- `numeralLoader` / `headingLoader` / `softLoader`: the three `FontLoader`s moved into `Component`s behind `Loader { active: root.active }`, with the same `"Bebas Neue"` / `"Montserrat"` / `"Jost"` fallbacks when `item` is null. Qt caches application fonts by URL inside `QFontDatabase`, so the ttf files are still decoded once per session; only the QML objects are sheddable. (`FontLoader.source` is never cleared to `""` — the Qt source shows an empty URL takes the network-download branch and logs `Protocol "" is unknown`.)
- `paletteFile` / `settingsFile`: `path: root.active ? root.palettePath : ""` (an empty `FileView.path` clears the data and disconnects/deletes its `QFileSystemWatcher` in Quickshell's `fileview.cpp`, so no inotify watch and no reload while closed), and `onLoaded` is gated on `root.active`.
- Thumbnails: `generateThumbs()` now sets `thumbsPending` and only starts the 700 ms `thumbsDelay` when active. `onActiveChanged` starts the delayed scan when a request is pending, and on close clears pending, stops the timer and terminates a running `thumbsProcess`. This is needed because the host's `onOpenChanged` handler and the layout Loader's `Component.onCompleted` (which calls `Zn.generateThumbs()`) are independent bindings on `open`; the handler can run first, so a request made while `active` has not flipped yet must be remembered. Verified in a PySide6 probe of the same pattern: the singleton's handler did run before the sibling loader's `Component.onCompleted`.
- Unchanged: `shownKind`, `shownFilters`, `toggleKind()`, `mediaKind`, `close()`, the layout's own `FolderListModel` and its `Zn.generateThumbs()` call, `KindSwitch`'s `objectName`, and every QML test invariant.

**Not verified live**: there is no Quickshell/Wayland in this sandbox. What was verified: `python tools/qml-load-tests.py` → "All 38 core/services singletons load and 129 QML files compile."; `bash tests/qml-tests.sh` → "QML tests passed."; all other QML and shell suites below. On the laptop, open the picker once, close it, and confirm `[ -e /proc/$(pgrep -f quickshell)/fd/* ] | grep -c inotify`-style watch counts for the picker cache drop (or `ls /proc/<pid>/task | wc -l` for the folder worker thread), and watch `smaps_rollup` PSS stay flat across several closed-picker `wallpaper set` runs.

### 3.2 — `lock-status.sh snapshot` only writes what the greeter reads

`sddm/silent/components/Minimal.qml` reads exactly five properties from `/var/lib/minimal/lock-status.qml` via `statusValue()` / `statusValues`: `weatherUpdated`, `weatherIcon`, `weatherTemperature`, `weatherCondition`, `weatherDetail`. The `weather`, `wifi`, `battery` and `media` string properties that `snapshot)` computed are read by nothing in `sddm/` (`LockScreen.qml:11` still has only a TODO). The earlier pass kept those probes and merely delayed the snapshot; this pass deletes them:

- `snapshot)` no longer calls `"$0" weather|wifi|battery|media` (which ran `nmcli` twice + `awk` twice, `iwgetid`, `cat` on sysfs battery files, and `playerctl` three times) and no longer emits the four string properties. It keeps the single `jq` pass over `$STATE/minimal/weather.json` and always writes a valid `import QtQml` / `QtObject { … }` file (an empty object when `weather.json` is missing or has no temperature).
- `SNAPSHOT_FILE` is now `${MINIMAL_LOCK_STATUS_FILE:-/var/lib/minimal/lock-status.qml}` so the suite can exercise the branch without root.
- `qml_escape()` in `scripts/lib-common.sh` was only ever used by the deleted string properties; it is removed (the remaining snapshot output uses `@json`, and the `weather*)`/`wifi)`/`battery)`/`media)` subcommands are kept — they are still the legacy `hyprlock-v1`/`condition` labels' contract and the usage line still lists them).
- Header comment in `scripts/lock-status.sh` updated; comment block in `scripts/lock.sh` above the delayed launch updated (the launch itself stays: the one jq pass and the mv still should not overlap hyprlock's first frame); header comment in `Minimal.qml` notes the file now holds only the weather block.
- New regression check in `tests/shell-tests.sh` (§ "lock clock"): fake `nmcli`/`playerctl` touch a flag file and the test fails if the snapshot runs them; the written file must contain `import QtQml`, a `QtObject {`, all five `weather*` properties with `"23°C"` / `"High 27° · Low 15° · Harare"`, none of the four dead `property string …` lines, and an empty object when `weather.json` is absent; a source-level grep rejects `"$0" weather|wifi|battery|media` and `qml_escape` inside the `snapshot)` branch.

**Measured in the sandbox** (75-process synthetic desktop with 50 same-UID sleepers; fake `hyprctl clients -j` → `[]`; `MINIMAL_APP_MIN_AGE=0`; `list --grace 10`; 5 runs):

| | forks per run | wall time per run |
|---|---|---|
| `resident-apps.sh` `f96a80f` (pre-fix, 3.1) | 344 | 0.44 s |
| `resident-apps.sh` `c47ae93` (current) | 13 | 0.09 s |
| `lock-status.sh snapshot` `c47ae93` (kept the 4 probes) | 45 | 0.27 s |
| `lock-status.sh snapshot` now | 6 | 0.03 s |

(Reaper numbers re-run this pass on the same 75-process set; earlier pass measured 0.072 s on 13 processes. The snapshot numbers use fake `nmcli`/`playerctl` that sleep 40 ms each, with `weather.json` present and matching; the old code forks 8 external tools plus subshells and the new code forks only `jq`. The reaper's synthetic set is not a real desktop, so absolute CPU figures are indicative only.)

### Suites run after these edits (all pass)

`tools/qml-load-tests.py` (38 singletons, 129 QML files), `tests/qml-tests.sh`, `tests/shell-tests.sh`, `tests/lock-runtime-tests.sh`, `tests/picker-protocol-tests.sh`, `tests/app-reaper-tests.sh`, `tests/idle-tests.sh`, `tests/session-tests.sh`, `tests/lock-layout-tests.sh`; `shellcheck -S warning` on `scripts/lock-status.sh scripts/lib-common.sh scripts/lock.sh tests/shell-tests.sh tests/picker-protocol-tests.sh`; `ruff check tools/`. `scripts/test.sh --quick` in this environment skips the PySide6/qmlformat/cargo/fish/ffmpeg/lua/systemd checks as before.

### Still laptop-only (from §5)

```sh
# fork count and lock latency with/without the delayed, now probe-free snapshot
LOCK_BENCH_VISUAL=1 tools/lock-bench.sh                 # RUNS, MONITOR, OUT env as before
scripts/perf-snapshot.sh --kv                          # shell_running=, new_processes_per_minute=, load=
# PSS drift and thread/watch counts around a picker open/close:
grep -E 'VmRSS|Pss' /proc/$(pgrep -f 'quickshell|qs -c minimal')/smaps_rollup
# in the sandbox there is no quickshell/hyprlock/Wayland, so none of these ran here.
```
