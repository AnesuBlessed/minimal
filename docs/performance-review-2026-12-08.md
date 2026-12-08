# Follow-up performance and correctness review — 2026-12-08

Repo: `AnesuBlessed/minimal`, base `273dc39`. Target machine: Celeron N4000 (2 cores),
3.6 GiB RAM, Intel UHD 600, 1366x768, CachyOS, Hyprland 0.57.2 (Lua config),
Quickshell 0.3.2, awww 0.12.1, hyprlock 0.9.7.

This is a written record of five topic branches (PRs #68–#72). Nothing was
merged into `main`. Every option/API claim below was checked against the
v0.57.2 / v0.9.7 sources, not wiki examples.

## Verification method

- CPU: `/proc/<pid>/stat` utime+stime deltas, 1 s idle and 200 ms interaction sampling.
- PSS: `/proc/<pid>/smaps_rollup`.
- GPU: i915 RC6 residency delta (`/sys/class/drm/card1/gt/gt0/rc6_residency_ms`).
- Lock: `hyprctl locked` (Hyprland v0.57.2 `src/protocols/SessionLock.cpp:208` sets
  `m_locked` when the client calls `lock`) plus a screenshot-fingerprint detector
  for the first visible frame.
- Source checks: Hyprland `src/config/lua/LuaEventHandler.cpp:251-295` (`hl.on`
  events), `LuaBindingsToplevel.cpp:321-323` (`hl.clear_crashed_lockscreen`);
  hyprlock `src/renderer/widgets/Label.cpp:50-60` (`update:0` = static),
  `src/renderer/AsyncResourceManager.cpp:256-257` and hyprgraphics
  `AsyncResourceGatherer.cpp:42-69` (all text commands share ONE worker thread,
  processed sequentially).

## 1. Lock latency — PR #68 (`review/lock-latency`)

**Problem.** ~604 ms median from lock request to visible; budget 500 ms.
Instrumenting `scripts/lock.sh` over three cycles gave pre-hyprlock setup of
112 / 147 / 120 ms, of which `lock-layout.sh env` (foreground `hyprctl -j
monitors all` + `jq`) was 53 / 77 / 64 ms.

**Cause.** The layout env is recomputed on every lock even though settings,
palette and monitor layout almost never change. `scripts/lock.sh:153` also
started `lock-hover.sh watch` with fd 9 (the `flock` guard) open, so an orphan
watcher could hold the guard and make the next Super+L exit immediately.

**Fix.** Cache the single-pass env in `$XDG_RUNTIME_DIR/minimal-lock-env-cache`,
keyed by nanosecond mtimes of `settings.json`, `palette.json`, `monitors.lua` and
a stamp file; write atomically with `mktemp`+`mv`. `hypr/hyprland.lua` touches
the stamp on `monitor.added`, `monitor.removed`, `monitor.layout_changed` and
`config.reloaded`. The hover watcher now gets `9>&-`. Added `tools/lock-bench.sh`:
N cycles, `hyprctl locked` timestamp plus first-visible-frame timestamp from a
cheap screenshot fingerprint; it never signals hyprlock.

**Risk.** Cache can be stale if monitors change outside Hyprland; mitigated by
the `monitors.lua` mtime. `MOCK_MONITORS` bypasses the cache in the layout test
harness. The visual detector adds ~30–80 ms of capture overhead, so
`first_frame_ms` is an upper bound and `lock_request_ms` is the precise number.
SIGUSR1 to hyprlock attempts a PAM unlock with no password and counts as a
failed login (it tripped a 5-minute account lockout during my probes); the
benchmark therefore leaves unlocking to the operator. SIGUSR2 is unsafe on 0.9.

**Test.** `LC_ALL=C.UTF-8 bash scripts/test.sh --quick`: new `lock-runtime`
suite (single-instance guard, no fd leak, blank weather labels with no curl,
benchmark safety) plus a shell test that asserts the cache is reused,
invalidated by settings and by the stamp, and exported to hyprlock.

**Measure.** fish: `env RUNS=5 bash tools/lock-bench.sh`.
`lock_request_ms` median: 604 ms before; projected 520–560 ms after. The
projection is not an end-to-end A/B: repeated automated unlock probes hit the
PAM lockout described above.

## 2. Notification CPU — PR #69 (`review/notify-cpu`)

**Problem.** One settled card costs 8.4 % quickshell CPU (hover 7.8 %); target
3–4 %.

**Cause (verified, not assumed).** Native `notify.rs` publishes nothing while
settled: `changed_snapshot` removes `remaining` from the signature
(`native/src/notify.rs:519-537`) and the 8 ms tick is gated by `settled`
(`:894-923`). There are no `layer.enabled` / ShaderEffect / DropShadow items in
`island/*`, no Repeater rebuild and no >4 Hz timer. The only repeating work is
the intentional 4 Hz ring timer (`island/NotifyCard.qml:131-139`) and the
accessibility name bound to the same fraction (`:389-391`), which pushed four
property changes per second to AT clients.

**Fix.** Quantize `Accessible.name` to whole seconds using
`announcedSeconds = Math.ceil(fraction * timeoutMs / 1000)`. The ring still
paints at 4 Hz; appearance and behaviour are unchanged.

**Risk.** Screen readers announce "5s/4s/…" instead of a percentage and get
one update per second, not four.

**Test.** `LC_ALL=C.UTF-8 bash scripts/test.sh qml` — asserts the a11y name is
derived from quantized seconds, not the raw 4 Hz fraction.

**Measure.** fish: `notify-send -a Audit -t 5000 "probe" "x"; set p (pgrep -x
quickshell); while true; cat /proc/$p/stat | awk '{print $14+$15}'; sleep 1;
end`. This change **alone does not reach 3–4 %**. The remaining cost is the
deliberate Canvas ring on the large blurred island surface; eliminating it
requires moving the ring into a small unblurred overlay surface, which changes
surface structure and needs a visual A/B on the real machine. I did not land
that.

## 3. Bugs and races — PR #70 (`review/races`)

1. **`native/src/palette.rs:15-23`** — `parse_hex` checks byte length then
   slices `&t[0..2]`. `#aécde` is six bytes but splits a code point; with
   `panic=abort` this kills minimal-native on user input.
   Fix: bytes + `is_ascii_hexdigit` + `str::from_utf8` chunks.
2. **`native/src/wallpaper.rs:177-180`** — `daemon_running()` runs `awww query`
   via `Command::output()` with no deadline. A live-but-wedged awww blocks all
   wallpaper operations and the crash watcher forever (awww aborted 3 times on
   this machine). Fix: spawn with null stdio and bound with the existing
   `config::wait_with_timeout` (2 s), killing the child on timeout.
3. **`scripts/minimal-update.sh:76-77`** — only uncommitted work is stashed;
   `git reset --hard origin/main` deletes a local commit on main, contradicting
   the "never lost" promise. Fix: refuse when `HEAD` is not an ancestor of
   `origin/main`.

**Risk.** Invalid hex now returns `None` (callers handle it); a >2 s awww is
treated as dead and restarted; a diverged branch must be resolved manually.

**Test.** `cargo test --locked --manifest-path native/Cargo.toml`,
`cargo fmt --check`, `cargo clippy --all-targets -- -D warnings`,
`LC_ALL=C.UTF-8 bash scripts/test.sh update`. New tests: non-ASCII hex never
panics; a `sleep 60` stub `awww` is killed in ~2 s; a local commit blocks the
update and survives.

**Measure.** fish: `build/minimal-native theme color '#aécde'; echo $status`
→ before abort (134), after clean error. Hanging `awww` stub → before hangs,
after ≤2 s.

## 4. Memory — PR #71 (`review/memory`)

**Problem/cause.** `picker/layouts/shell-grid-view.qml:178-193,483-489` feeds
original wallpapers to panel-sized preview Images with no `sourceSize`; a
3840x2160 RGBA decode is ~33 MB and Qt retains it in the pixmap cache after
close.

**Fix.** Use the existing thumbnail (`.hq.jpg` for video) for `backdrop` and
both crossfade previews; keep `currentImagePath` at full quality for
`Zn.apply()`; add `sourceSize` to all three Images.

**Risk.** Slightly softer previews on a very large dock; blank preview if the
thumbnail index is missing (the picker already depends on `thumbs generate`).

**Test.** `LC_ALL=C.UTF-8 bash scripts/test.sh qml` — asserts thumbnail sources,
three `sourceSize` bindings and that the apply path is untouched.

**Measure.** fish: `bash tools/picker-memory.sh` with `shell-grid-view.qml` and
a 4K wallpaper. Expect the 8-cycle PSS plateau to drop ~20–60 MB versus before;
the accepted ~25 MB one-time plateau is not claimed to disappear.

## 5. Test gaps — PR #72 (`review/test-gaps`)

- Added `overflow_badge_counts_down_as_waiting_cards_expire` in
  `native/src/notify.rs`: six cards with three distinct timeouts assert the
  badge steps 3→2→1→0 and waiters land in history with `reason == "expired"`.
- Added `tests/picker-protocol-tests.sh`: compiles `minimal-ctl`, binds a fake
  shell socket, asserts the exact bytes `picker toggle`, and statically checks
  the `picker open`/`picker close` handlers and `SplitParser` trimming in
  `core/ShellActions.qml:238-264`. Called from `tests/native-client-tests.sh`.

**Risk.** None in production code (tests only). The badge test advances in
2 s chunks, matching the engine's `MAX_CATCH_UP_S` bound.

**Test.** `LC_ALL=C.UTF-8 bash scripts/test.sh native-clients` and
`cargo test --locked --manifest-path native/Cargo.toml overflow_badge`.

## Verification status of the PR branches

`LC_ALL=C.UTF-8 bash scripts/test.sh --quick` passed all suites on every branch
except the pre-existing flaky `terminal` suite (fish PTY prompt; it also fails
intermittently on untouched `273dc39`). Optional skips: shellcheck, PySide6,
Node. `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings` and
`cargo test` passed on the Rust branches.

## Looked at and decided NOT to change

- **Blur passes** — measured and rejected; `xray` and `new_optimizations` are already on.
- **Notification burst semantics** — waiter timer starts on arrival, expired waiter goes straight to history, critical always waits, badge counts down: all intentional; only added coverage.
- **`notify.rs` tick/snapshot cadence and `NotifyStack` Repeater indexing** — already inactive or intentional while a card is settled.
- **Picker-inside-shell architecture and its one-time ~25 MB plateau** — required behaviour / not a leak (8-cycle check).
- **`hyprlock.conf` `powericon` `update:0` hover-accent bug** — real, but raising four labels to 250 ms adds 4 Hz label commands on the 2-core lock path; needs a separate CPU A/B.
- **`daemon_watch.rs` newest-PID heuristic and `manage-theme-integration.sh`'s predictable `.tmp` path** — real risks, but need a runtime repro before changing.
- **SIGUSR2 to hyprlock**, `hypr/legacy/`, `fastfetch/legacy/` — explicitly unsafe or forbidden.
- **Rewriting `lock.sh` in Rust** — larger behavioural surface than the measured cache win justifies.
