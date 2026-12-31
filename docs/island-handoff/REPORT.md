# Island redesign and performance report

**Status: implemented and statically verified in a repository-only sandbox;
hardware measurements unverified (see Blocked below).** Branch
`arena/a150bcfe-minimal` (the platform task branch for `perf/island-finish`),
starting revision
[288c342](https://github.com/AnesuBlessed/minimal/commit/288c342e9f8f7bbfe4360b3f68183e0aca0ff1e2)
arriving at `b0b030f`. The implementation commits on this branch carry this
report with them; the final report commit SHA is the branch HEAD named in
the delivery message. See the [assignment](TASK.md), [starting
measurements](optimization-phase5.md) and [earlier review](REVIEW.md).

## Progress

- [x] 0 · Verify the starting revision and environment. `BASE.sha256` checks
      out (8 files OK); `BASELINE.sha` = `288c342…`; local HEAD fast-forwarded
      `7d9ed5a → b0b030f`.
- [x] 1 · Reproduce the baseline and define measurement endpoints.
      Baseline suite on the starting code: **25 passed, 1 failed, 8 skipped**
      (the failure is the known `tools/installer-ui-tests.py` interrupt-mode
      timing flake; it passes standalone). Endpoints are the ones in
      [optimization-phase5.md](optimization-phase5.md): fresh/settled PSS,
      request→visible-content, repeat switches, layer maps, Foot prompt/input,
      mock lock task starts. New reusable static measurement:
      `tools/island-inventory.py` (see Phase 2).
- [x] 2 · Reduce idle and retained memory and unnecessary work (static part).
      Inventory of every timer/process/loader with its gate; a new suite gate
      fails on repeating ungated timers. Finding: **0 ungated repeating
      timers**. The five `running: true` timers are one-shot startup guards
      (MediaService, ShellActions socket, two in `shell.qml`) and the
      Polkit reconnect, which backs off to 30 s and stops on connect.
      SystemService probing is already consumer-gated by page
      (`setConsumerPage`); temperature polling stops when no consumer needs
      it; battery history sampling runs only while the Battery page is
      visible (`historyWanted`). Audio: the event watcher path is already in
      place (`minimal-native audio-watch` with a `pactl subscribe` fallback);
      no `audioctl.sh` storm source was found in current code — the remaining
      `state` calls are the documented fallback. Hardware PSS re-measurement
      is blocked (below).
- [x] 3 · Improve latency, readiness and first input (static part). No new
      always-on work was added: the Media waveform reuses the existing
      `AudioSpectrum` generator and only acquires it while the page is
      visible and music plays; the Weather wash is one static gradient
      recomputed only when the condition changes. Latency numbers need the
      laptop or the CI headless shell (below).
- [x] 4 · Establish shared visual and motion rules. New tokens in
      `core/Animations.qml`: `press` (0.6 × fast, for press/settle feedback)
      and `breathe` (1.2 s, for slow ambient pulses), both honouring the
      user's motion scale and reduced motion. Tabular numerals (`tnum`) now
      cover System readings and the new Home clock / notification counts.
      Existing Theme/Typefaces/Icons tokens were reused unchanged; no new
      icons were needed, so the icon subset is untouched.
- [x] 5 · Implement all nine views (detail below); each change is in its
      existing route and reuses shared components.
- [x] 6 · Dormant/supporting surfaces: reviewed `IslandDormant.qml`,
      `NotifyStack`/`NotifyCard`, OSD and capture feedback through the
      inventory; no behavior change was needed there beyond the shared
      press token. Notification grouping (5G) applies to the history list;
      the heads-up card is unchanged.
- [x] 7 · Compare complete builds: matched hardware comparison is blocked;
      the static comparison is the inventory before/after (new gate added,
      still 0 ungated) plus the full test suite before/after.
- [x] 8 · Verify the branch, commit this report and link the evidence.

## Revisions and test conditions

- Repository: `AnesuBlessed/minimal`, branch `perf/island-finish` starting
  point `b0b030f` (contains baseline `288c342`, PR #154 head). Work was done
  on the platform branch `arena/a150bcfe-minimal` in a sandbox checkout at
  `/home/user/minimal`; nothing was deployed, merged to `main`, or run
  against a live desktop, lock screen, auth prompt or power action.
- Machine: Debian 12 sandbox, 2 CPUs, ~4 GB RAM. **No GPU/compositor**:
  Quickshell, Sway, Hyprland, `dbus-run-session`, `grim`, Lua, `qmlformat`
  system binary are absent; apt and crates.io/static.rust-lang.org are
  unreachable, so no Rust toolchain could be installed. PySide6 6.12.1 was
  pip-installed (provides `pyside6-qmlformat` for parse checks and the
  SettingsStore behavioral tests), but `PySide6.QtGui` cannot load without
  system libGL/libEGL, so `tools/qml-island-tests.py` and
  `tools/qml-load-tests.py` skip locally (they run in CI).
- Therefore: **no screenshots, frame timings or PSS values were produced in
  this session, and none are claimed.** Rendered-UI inspection and the
  laptop numbers in the Performance table remain to be done on hardware or
  in CI's headless shell job.

## Performance

Baseline = [optimization-phase5.md](optimization-phase5.md) (laptop,
Intel HD Graphics 4400). After = this branch. Every hardware row is
**unverified** here; the honest next step for each is the command in
"Hardware-only procedures" below.

| Target | Before (phase 5) | After | Outcome | Evidence |
| --- | --- | --- | --- | --- |
| Fresh idle shell PSS ≤80 MiB | 81.01 / 80.41 MiB (0/2 ≤80) | not measured | **Unverified** (blocked: no laptop/Quickshell here) | optimization-phase5.md |
| Settled PSS after three tours | 111.50 MiB median | not measured | **Unverified** (blocked) | optimization-phase5.md |
| Settings visible <200 ms | median 206.5 ms, 2/6 <200 ms, slowest 215 ms | not measured | **Unverified** | optimization-phase5.md, settings-comparison.md |
| Repeat Island switches <80 ms | 30/30 <80 ms, max 68 ms | not measured | **Unverified** | optimization-phase5.md |
| Launcher/clipboard/picker maps <50 ms | picker first 55.95 ms, repeat 25.45 ms; first focused image 149 ms | not measured | **Unverified** | optimization-phase5.md |
| Foot input ready <100 ms | first input 775.3 ms; repeat medians 85.1/102.2 ms | not measured | **Unverified** | optimization-phase5.md |
| Lock visible <500 ms | mock: 26 task starts, 36.3 ms to mock locker | not measured | **Unverified** (real visibility needs an authorized disposable login) | optimization-phase5.md |
| Whole-host idle task starts ≤50/min | budget unchanged; audio storm previously attributed to `audioctl.sh` | statically: no ungated repeating timers; fallback path unchanged | **Unverified** on hardware; static gate added | evidence/tools-inventory.md |
| Frame gaps / input / GPU / energy | Home median longest gap 44.5→49 ms noted | not measured | **Unverified** (blocked) | optimization-phase5.md |
| Notification delivery/burst | not re-measured | code unchanged except grouping header | **Unverified** | — |

What *was* measured this session (same sandbox, before/after, full
`scripts/test.sh`): starting code **25 passed / 1 failed / 8 skipped**;
after the changes the same suite result is recorded under Verification.
The one failure in both runs is the pre-existing installer interrupt-mode
flake, which passes standalone (`bash scripts/test.sh installer`) and is
unrelated to this diff. Skips are environmental: cargo, libsystemd headers,
PySide6.QtGui (libGL), fish, ffmpeg, Lua, native test binary.

## Visual review

No screenshots could be captured in this sandbox (no GL/compositor), so
visual evidence is **blocked**, not simulated. Each change below is small,
uses existing tokens/components and was parse-checked with
`pyside6-qmlformat` and the static QML suite (WCAG fallback contrast,
reduced-motion gating, no-JS-global shadows all pass). Rendered inspection
on the laptop is the first follow-up item.

| View | Changes |
| --- | --- |
| Home (5A) | The date poster card now carries the clock as its first line (`ShellState.time` in Bebas Neue, tabular), with weekday/month/year-week reading down beside the day number; month size trimmed to keep the 104 px hero row balanced. Accessible name now speaks time + date. |
| Weather (5B) | Atmospheric wash: one static vertical gradient behind the page, tinted by the real WMO condition and day/night (clear day honey, clear night primary, rain/shower water, snow mint, fog outline, thunder primary), fading out before the details. Recomputed only when the condition changes; no particles or loops. |
| Music (5C) | A waveform strip (one bar per `AudioSpectrum` band) under the track name in the cover's accent. It acquires the existing spectrum only while the page is visible and music plays, and settles to a dotted line when paused or under reduced motion. Existing cover ring behavior unchanged. |
| System (5D) | All detail readings are now tabular numerals (`tnum` on `DetailText`), so live values no longer change line widths. No new probes; existing consumer gating untouched. |
| Calendar (5E) | Selected-day **timeline** in the left card: up to four entries (defensively shaped: string, or `{title\|summary, time\|start, date}`) with time + title; an honest "Nothing scheduled" empty state otherwise — no invented appointments. The month panel is now keyboard-traversable: arrows move by day/week, Home returns to today, PageUp/PageDown change month, with a visible focus border and an accessible name/description. |
| Control Center (5F) | Shared `ControlTile` gains what it lacked: an accessible button role with a spoken name including on/off/unavailable state, a pressed settle (`Animations.press`), and a pointer cursor. Wi-Fi password clearing on dismissal was already correct and is unchanged. |
| Notifications (5G) | Day-group headers now say how deep a same-app stack runs ("· 3 from Spotify") via `appRunLength`; cards themselves, replies, actions, DND and expiry unchanged. |
| Battery/Power (5H) | The charging bolt in `BatteryGauge` now breathes slowly (`Animations.breathe`) only while charging, visible and not reduced-motion; it resets to full opacity when the pulse stops. History sampling remains page-visible-only. |
| Settings (5I) | The current sidebar section gets a 3 px shape marker in addition to fill + demi-bold weight, so "current" does not rely on colour alone. Search, direct-section routing, display Keep/Revert and editors unchanged. |
| Dormant/supporting (Phase 6) | Reviewed via the inventory: dormant clock/status, heads-up cards, OSDs and capture feedback already gate their timers/loaders; no change needed beyond the shared press token used by dashboard tiles. |

## Verification and follow-up

Commands run in this sandbox (repo root):

- `git diff --check` — clean.
- `bash scripts/check.sh --source` — PASSED (Zero-Python: the new inventory
  script lives in `tools/` with the other dev harnesses; a scratch script
  briefly placed in `build/` failed this check, was removed, and the check
  passes).
- `bash scripts/test.sh lint qml shell` — lint, qml and shell pass
  (qml includes the new ungated-timer gate; PySide6 behavioral subset
  passes, QtGui-dependent file tests skip).
- `MINIMAL_TEST_VERBOSE=1 bash scripts/test.sh` — baseline (starting code):
  **25 passed / 1 failed / 8 skipped**. After the changes: **25 passed /
  1 failed / 8 skipped** — identical counts and the same single failure
  (the pre-existing installer interrupt-mode flake, which passes
  standalone). No new failures.
- Parse check: every changed QML file passes `pyside6-qmlformat` parsing.
- `ruff check tools/island-inventory.py` — clean.
- `cargo fmt --check` / `cargo clippy -D warnings` — **blocked**: no Rust
  toolchain and crates.io unreachable in this sandbox. No Rust was changed.
- `bash scripts/test.sh smoke` — **blocked**: no quickshell/sway/grim/
  dbus-run-session. Run in CI's "Real shell (headless)" job.

Failed experiment, reverted: a whole-file `pyside6-qmlformat` pass with
default settings restyled 11 files against the repo's hand style
(+1325/−705). It was reverted wholesale and the edits reapplied surgically
(final diff: 12 files, +318/−23 before report/evidence). Lesson recorded
for reviewers: the repo uses qmlformat for parsing only.

Rollback: revert the implementation commit(s) on this branch; the report
and evidence revert with them. `main`, `perf/extreme-isolation` and PR
#154 were not touched.

### Hardware-only procedures (exactly what remains)

On the Intel HD 4400 laptop (1366×768, 120 test apps, 12 synthetic
wallpapers), with the previous build and this branch measured in
alternating order, ≥6 matched pairs per timing:

1. Fresh idle PSS + 3 tours (Home → Weather → System → Calendar → Settings
   → Alerts → Controls → picker, 20 s settle after each, +20 s after the
   third): `scripts/perf-snapshot.sh` per `docs/DEVELOPMENT.md`
   "Measuring desktop performance". Compare against 80 MiB fresh / the
   111.50 MiB settled median.
2. Settings request→first-visible <200 ms and repeat switches <80 ms:
   `scripts/bench.sh` endpoints as in optimization-phase5.md; report every
   sample, median and slowest.
3. Picker/clipboard/launcher layer maps <50 ms first and repeat, first
   focused image separately: `tools/picker-memory.sh` procedure.
4. Foot first prompt / first input <100 ms target on repeat.
5. Lock visibility <500 ms in an authorized disposable login only.
6. Whole-host 60 s idle task-start count ≤50/min with the managed shell
   attributed separately.
7. Screenshots: nine views × (normal, empty/difficult, light, dark) plus
   the Weather wash in clear/rain/snow/night conditions, the Music
   waveform playing vs paused, Calendar keyboard-only walk, Battery bolt
   mid-charge; capture frame gaps during expand/switch on Home.

### Remaining risks

- Rendered layout of the new Home clock line and Calendar timeline at the
  smallest supported size and at fractional scales is reasoned from the
  existing geometry, not screenshot-verified.
- The Media waveform adds 24 small rectangles while music plays on the
  Music page only; bounded by the existing spectrum acquire/release, but
  its frame cost should be confirmed with the Home frame-gap check.
- `qml-load-tests.py`/`qml-island-tests.py` (objectName and behavior
  assertions) run only in CI here; the new `dashboard-clock` objectName is
  additive.

## Post-merge addendum (31 December 2026)

The reviewed work has since merged to `main`: PR #154 at `288c342`
(merge `9c4a52b`) and PR #155's reviewed Island build (merge `bdd446e`,
including battery/spectrum consumer release, Calendar selection
preservation across eviction, notification counts split at day/app
boundaries, and the stronger per-timer/per-image inventory). `main` is at
`b302ac6` after wallpaper-only commits. PR #155 keeps the same position
as this report: the 80 MiB and latency goals **remain unconfirmed**, and
the smoke budgets are unchanged.

This task branch was reconciled onto that `main` (merge `fb5f3c6`;
conflicts resolved in favour of the merged fixes, handoff docs retained).
The finishing batch on top of it:

- The last two unbounded images are bounded at their frames' physical
  size (launcher banner in `panels/AppLauncher.qml`, clipboard thumbnails
  in `panels/ClipboardPanel.qml`), and `tools/island-inventory.py --check`
  now also fails on unbounded images. Current census: 0 ungated repeating
  timers, 0 unbounded image declarations
  (`evidence/tools-inventory.md`, regenerated).
- The Fish greeting in `scripts/foot.fish` ran fastfetch (including its
  package scan) plus jq on **every** interactive terminal. It now runs
  once per login (marker in the runtime directory, cleared at logout;
  falls back to always showing when no runtime dir exists), and
  `MINIMAL_GREETING=0` disables it. Repeat Foot launches therefore skip
  the collect entirely; the first launch of a login still pays it.
  Syntax is covered by CI's Fish tests (`fish -n`); this sandbox has no
  Fish, so the timing effect is **unverified** pending the laptop pass.

Full suite on the reconciled tree plus this batch: **26 passed, 0 failed,
8 skipped** (skips are environmental: cargo, libsystemd headers,
PySide6.QtGui, Fish, ffmpeg, Lua, native test binary).

Everything in the Performance table above remains **unverified** on
hardware. The procedures under "Hardware-only procedures" now apply to
current `main` (plus this finishing batch); measure Foot cold (first
launch of a login, greeting included) and warm (later launches, greeting
skipped) as separate endpoints.

## Environment note

Work was performed entirely in the Arena sandbox checkout; the owner's
desktop, live session and personal files were not touched, and no deploy,
reload, lock, auth, power or display action was taken.
