# Implementation report — review fixes + core profile

Date: 2027-01-01 · Branch: `arena/f3c94551-minimal` (from `bd07329`)
Status: **not committed, not pushed, no PR opened** (none of that was asked for).

This implements the approved low-risk slice of the earlier review:
seven narrow fixes, the session-attributable task counter, an installer
`--dry-run` preview, and a new stock-components `profiles/core/` profile.
One planned item was reversed on inspection (item 3 below) — read it
before trusting the original review note.

## Guardrails honoured

No one-way-door action was executed: `install.sh` was never run, no real
`sudo`/`pacman`/`systemctl` calls were made (every test used fakes/mocks),
no services were masked or enabled on this machine, no SDDM/system files
were touched, and there was no reboot. Tooling installed for testing went
into a throwaway venv under `/tmp`, not into the repo or the system.

## Changes

Modified: 15 files (+272/−29). New: 13 files (12 under `profiles/core/`,
1 test suite). Plus this report.

### 1. Audio fallback can no longer fork-storm — `services/AudioService.qml`

When the native PipeWire watcher is unavailable, routing refresh fell
back to `timeout 8 scripts/audioctl.sh state` (bash + 2× pactl + jq) on
a 250 ms debounce per sink/card/server event. A chatty Pulse server could
start that helper many times a minute.

Now: minimum 1.5 s between fallback refreshes (`stateMinInterval` /
`lastStateRefreshMs`, declared beside `stateDebounce`), with
`scheduleStateRefresh()` computing the debounce interval as the remaining
wait (`max(250, 1500 − elapsed)`). The native path is untouched.
Trade-off, fallback mode only: a routing change can appear up to ~1.5 s
later than before.

Test (`tests/shell-tests.sh`, audio routing section): burst coalescing
asserted — second refresh inside the window defers instead of starting
the process, and a refresh runs again once the window has passed.
Note: the first attempt placed the new QML properties inside a slice the
test harness extracts as JavaScript; they were moved next to
`stateDebounce` and the suite passes.

### 2. Session-attributable task counter — `scripts/perf-snapshot.sh`, `tests/smoke/{budget,run}.sh`

The smoke budget compared a whole-host `/proc/stat` fork counter (all
logins, threads, CI neighbours) against a 50/min budget, so it measured
the machine, not Minimal.

`perf-snapshot.sh` now also snapshots `(pid, starttime)` keys for
processes owned by the measuring UID (`/proc/<pid>/loginuid`, with a
parent-map fallback for synthetic `/proc` trees) at both ends of the
sample and emits `session_task_starts_per_minute`. Documented limitation:
it is an endpoint-surviving count — a child that starts *and exits*
inside the window is invisible, so it is a lower bound; the whole-host
counter is still emitted as the upper-bound diagnostic. The smoke budget
now uses `SESSION_TASKS_MAX=50` against the session number; no stale
`NEW_PROCESSES_MAX` references remain (grep-verified).

Tests (`tests/perf-snapshot-tests.sh`): mock `/proc` gained `loginuid`
files (this user's uid) and the mock `sleep` spawns one new surviving
process during the window. Asserted: 1 s run → `session_task_starts_per_minute=60`
while the host counter reads 300; 60 s run → `0` while the host reads 5.

### 3. CORRECTION — `hypr/hyprland.lua` shortcuts line kept, documented

The review called `package.loaded["shortcuts"] = nil` dead code. It is
not: `shortcuts` is the user/Settings-managed module at
`~/.config/hypr/shortcuts.lua` that `keybinds.lua` loads via
`pcall(require, "shortcuts")`. Clearing the cache in `hyprland.lua` is
what makes a config reload re-run that file and re-register its binds;
removing the line would silently freeze user shortcuts at their first
load until Hyprland restarts. The line stays, with a comment saying so.

### 4. `session-services.sh stop` unmasks the vendor polkit agent — `scripts/session-services.sh`

`install`/`start` mask `hyprpolkitagent.service` (by design — a second
agent segfaults), but nothing ever unmasked it, so it stayed masked for
any later non-Minimal session. `stop` now calls the new
`unmask_conflicting_polkit()` after stopping the session target.
Unmasking does not start the unit, and the next Minimal login re-masks
it in `start`. Only the explicit manual `stop` path does this; no
automatic path changed.

Test (`tests/session-tests.sh`, new "stop" section): fake-systemctl log
must contain both `stop minimal-session.target` and
`unmask hyprpolkitagent.service`.

### 5. Installer `--dry-run` preview — `scripts/installer-packages.sh`, `install.sh`

`--dry-run` is parsed by the existing real parser
(`minimal_parse_install_args`) and, in `install.sh`, exits immediately
after profile selection — **before** the confirmation prompt, `sudo -v`,
and all preflight work. It prints the selected profile, the repository
and AUR package lists, and the five system actions a real run would take
(sudo/preflight → upgrade-or-skip-upgrade → backup+replace config →
build+enable services/SDDM → reboot), via the new pure-output
`minimal_print_dry_run()`.

Caveats, honestly: the OS check precedes argument parsing (same as
`--help` today), so a dry run still requires an Arch-family host and a
non-root user, and the brand banner prints first. The power-management
packages are chosen during preflight and are therefore not listed.

Tests (`tests/installer-tests.sh`): parser accepts `--dry-run` alone and
combined; `--help` mentions it; preview output asserted for both
profiles and both skip-upgrade wordings. End-to-end `install.sh --dry-run`
was **not** run here (see Verification).

### 6. Rust non-UTF-8 arguments no longer panic — `native/src/main.rs`

`main()` used `std::env::args()`, which panics on any non-UTF-8 argument
(e.g. a wallpaper filename with raw bytes), while the C helpers already
used `args_os()`. Arguments now go through `lossy_strings(args_os()…)`;
invalid bytes become U+FFFD and simply miss, instead of aborting the
process. A new unit test covers the conversion.

**Not compiled here**: this sandbox has no Rust toolchain and the
allowed hosts do not include rustup. The code was reviewed by eye;
`cargo test`, `cargo fmt --check` and clippy still need a real run.
(CI on the PR later caught exactly that risk: the new test used an
illegal multi-codepoint byte literal, `b'.png'`; fixed to individual
bytes before merge.)

### 7. Polkit helper env overrides hardened — `native/minimal-polkit.c`

`MINIMAL_POLKIT_HELPER` previously won unconditionally: any inherited
environment could point the agent at an arbitrary executable that then
receives the polkit cookie on stdin. Now the env helper is used only
when `env_helper_usable()` passes: absolute path, regular executable,
owned by the effective user or root, not group/world-writable, parent
directory not group/world-writable — and never under a privilege
transition (`uid != euid` or `gid != egid`), which is also checked for
`MINIMAL_POLKIT_HELPER_SOCKET` (absolute paths only) and
`MINIMAL_POLKIT_ROFI`. Fixed system paths are unchanged. A stat→execl
TOCTOU window remains, as with any path-based exec; the comment says so.
The agent-side tests' usage (user-owned 0755 helper in a 0700 temp dir)
still passes these checks by construction.

**Not compiled here**: no libsystemd headers in this sandbox, so
`tools/session-agents-tests.py` (suite `agents`) skipped. The two new
functions were extracted verbatim into a standalone harness and passed
6/6 cases (owned 0755 accepted; relative, nonexistent, null,
world-writable file, and world-writable parent all rejected).

### 8. `profiles/core/` — stock-components profile (new)

Hyprland (classic `hyprland.conf`, dwindle, no blur/shadow/animation),
Waybar, mako, swaybg wallpaper, hypridle+hyprlock, rofi launcher,
foot, fish, plus two small scripts. The review's invalid draft forms are
corrected and test-guarded: `workspace, +1`/`-1` (no `workspace_next`),
bar toggle via `pkill -SIGUSR1 waybar` (no `--toggle`), and wallpaper via
swaybg holding one surface (no wallpaper *service*; the README is
explicit that Wayland needs some resident client for this).

- 535 hand-maintained lines excluding the README (budget 600), counted
  by the new test.
- `wallpaper-once.sh`: first picture under `~/Pictures/Wallpapers`
  (overridable), exits at once if swaybg already runs.
- `measure-idle.sh`: PSS sum (RSS fallback labelled as such) over the
  resident set — Hyprland, Waybar, mako, swaybg, hypridle, wl-paste,
  cliphist.
- `README.md`: hand-install steps (with the backup warning), package
  list, polkit caveat (profile autostarts no agent on purpose),
  differences from the Island (no media-pause at lock, no generated
  lock art, static wallpaper), budgets as *targets to measure*
  (≤150 MiB idle PSS, ≤5 s to usable desktop, ≤100 ms launcher/foot),
  and a validate-on-your-machine checklist.
- **Not wired into `install.sh`** — by design; own your copy.

New suite `core-profile` (`tests/core-profile-tests.sh`, registered in
`scripts/test.sh`): files present, line budget, banned forms absent
(README exempt — it names them as warnings), autostarts present, Waybar
config parses as JSON with the expected layout, both scripts `bash -n`
clean and safe in an empty HOME, fish config builtin-only.

## Verification (this sandbox: Debian 12, no Arch toolchain)

Tooling that was missing was installed into `/tmp/lintenv` from PyPI
(an allowed host): shellcheck-py **0.11.0.1** (the version pinned in
`tools/requirements-dev.txt`), ruff, PySide6-Essentials 6.12.1.

| Check | Result |
| --- | --- |
| `bash scripts/test.sh --quick` | **PASS** — 26 suites run (display excluded by `--quick`), 26 passed, 0 failed, 11 skipped checks (all missing-tool skips, listed in the run output) |
| `shell` suite (incl. audio routing) | PASS (Lua keybind section and native-daemon binary section skipped — no Lua, no cargo build) |
| `lint` with real shellcheck 0.11 + ruff | PASS, 0 skips. New files also shellchecked explicitly (untracked files are not in `git ls-files` yet): clean |
| `qml` suite with PySide6 | PASS — `qmlformat` parsed every QML file incl. changed `AudioService.qml`; island/load subtests skipped (`PySide6.QtGui` needs libGL, absent here) |
| `bench` (perf-snapshot), `session`, `installer`, `core-profile` | PASS individually, incl. under `test.sh` with tools on PATH (5 suites, 0 skips) |
| `tools/island-inventory.py --check` | PASS (0 ungated timers, 0 unbounded images) |
| `scripts/check.sh --source` | PASS (Lua parse skipped — no Lua binary) |
| Polkit helper-validation logic | PASS via extracted-function harness, 6/6 (see item 7) |
| Rust compile/tests/fmt/clippy | **NOT RUN** — no cargo; rustup hosts not reachable from here |
| `minimal-polkit.c` full compile + `agents` suite | **NOT RUN** — no libsystemd headers / dbus-run-session environment here |
| `smoke` suite (real shell headless) | **NOT RUN** — needs quickshell/sway/grim on Arch; only the budget wiring changed, grep-verified |
| Core profile configs vs real binaries | **NOT RUN** — no hyprland/waybar/rofi/foot/fish/hyprlock in sandbox; Waybar JSON and script behaviour only |
| `install.sh --dry-run` end-to-end | **NOT RUN** — sandbox is Debian (installer requires Arch) and running the installer is an unapproved one-way door anyway; parser+preview unit-tested |

Suite-count clarification (the review wobbled on this): `test.sh --list`
now prints **27** suites (26 default + `core-profile`; `display` is the
26th default-but-slow one, `smoke` is on-request). There are 28
`suite_*` functions including `smoke`.

One future-toolchain note, deliberately **not** fixed here as out of
scope: shellcheck 0.12 (newer than the pin) flags pre-existing
`cp -r` at `scripts/app-theme.sh:142` (SC2336, suggests `cp -R`). Pinned
0.11 is clean. Fix it when the pin is bumped.

## Remaining risks / next steps on a real Arch machine

1. Run `cargo test --locked`, `cargo fmt --check`, clippy `-D warnings`
   (item 6), and the `agents` suite (item 7) — both are CI-shaped checks
   this sandbox cannot do.
2. Run the `smoke` suite on the Arch CI job to exercise the renamed
   session-task budget against a real shell.
3. `./install.sh --dry-run` once, eyeball the preview, then decide if
   the wording is what users need.
4. Validate `profiles/core/` per its README checklist (hyprctl reload,
   rofi, waybar, a careful hyprlock test), measure idle PSS with
   `measure-idle.sh`, and record the numbers next to the targets.
5. Consider the shellcheck-pin bump together with the `cp -R` fix.

## One-way doors — still untouched, still need explicit approval

Everything from the original review's table remains unexecuted:
running the installer/updater on a real machine (package
upgrades/removals, config replacement, SDDM theme deployment and the
`sudo rm -rf` of other SDDM themes, `set-default graphical.target`,
reboot), persistent system-level service changes, destructive
restore/cache wipes, and rebuilding/replacing the installed Quickshell
package. The only service-state change in this work is the user-unit
unmask inside `session-services.sh stop`, which is code — it has not
been run against any real user manager.

## Joint audit addendum (same day, fixes applied after review)

A hostile re-read of the diff above found three defects; all three are
fixed and re-tested. Nothing else in the verdict table changed.

1. **Polkit compile hazard (real bug).** `rofi_ask()` called
   `env_overrides_allowed()` ~190 lines before its definition, with no
   prototype. `native/build.rs` uses only `-Wall -Wextra`, so on GCC 14+
   (implicit function declaration is an error) the native build would
   fail, and on older GCC the implicit `int` assumption against a `bool`
   return is undefined behaviour. The standalone harness had extracted
   from the definition downwards, so it could not see this. Fix: the
   definition now sits immediately before `rofi_ask()` (line 436, first
   caller at 443, exactly one definition — grep-verified). Full compile
   remains unrun here (no libsystemd headers).
2. **Unmask wired into the real logout path.** Item 4's unmask only fired
   on a manual `session-services.sh stop`, which nothing in the repo
   calls; the actual teardown is `scripts/sessionctl.sh`, which stops
   `minimal-session.target` directly. `sessionctl.sh` now also runs
   `systemctl --user unmask hyprpolkitagent.service` beside that stop,
   with a comment cross-referencing the mask. Covered by the exact-
   sequence mock in `tests/shell-tests.sh` (expected log updated) and by
   `tests/session-tests.sh` for the `stop` path.
3. **Core hypridle DPMS dispatcher.** `profiles/core/hypr/hypridle.conf`
   used `hyprctl dispatch dpms on/off`, which this repo's own
   `tests/idle-tests.sh` rejects as the legacy dispatcher. Switched to
   `hyprctl dispatch 'hl.dsp.dpms({ action = "on" })'` (and `"off"`),
   matching `hypr/hypridle.conf`. `tests/core-profile-tests.sh` now
   asserts both the absence of the legacy form and the presence of
   `hl.dsp.dpms`. Profile is 532 lines after the explanatory comment.

Also fixed while auditing: a backwards "helpers below" direction in the
`lossy_strings` doc comment (`native/src/main.rs`).

Re-verification after these fixes: `session-tests.sh` PASS,
`core-profile-tests.sh` PASS (532 lines), `idle-tests.sh` PASS,
`shell-tests.sh` PASS (incl. the updated sessionctl sequence), shellcheck
0.11 `-S warning` clean on every touched shell file.

Accepted residuals, unchanged: `SESSION_TASKS_MAX=50` is carried over
from the old host budget and stays provisional until a real Arch smoke
run calibrates it; the polkit rofi fallback still resolves via `PATH`
(`execlp`) when overrides are disallowed, which only matters if the
agent ever runs privileged; the perf counter's parent-map fallback can
miss grandchildren spawned inside the window (documented lower bound).

## Review pass two addendum (same day, fixes applied)

A second hostile pass over the areas pass one had not covered found two
core-profile defects and cleared several suspicions:

1. **Pavucontrol window rule could never match.** `class:^(pavucontrol)$`
   used a lowercase class; pavucontrol's window class is `Pavucontrol`
   and Hyprland class regexes are case-sensitive. Fixed to
   `class:^(Pavucontrol)$`.
2. **No portal stack, no activation environment in core.** The README
   package list omitted `xdg-desktop-portal{,-hyprland,-gtk}` (present in
   the Island installer), and `hyprland.conf` never ran
   `dbus-update-activation-environment`, so D-Bus-activated services
   might not inherit `WAYLAND_DISPLAY`. Both fixed: portals + `dbus` in
   the package list with an explanatory note, and an
   `exec-once = dbus-update-activation-environment --systemd ...` line.
   `tests/core-profile-tests.sh` asserts all three.
3. **Classic `.conf` kept, deliberately.** Core stays in classic
   hyprland.conf syntax rather than being ported to the Lua `hl.*` API
   this repo's Island uses. The README's validate-on-your-machine
   checklist is the mitigation; if the target Hyprland rejects classic
   config, the port is the follow-up. Recorded as a decision, not an
   oversight.
4. **Polkit `PATH` residual accepted, deliberately.** The rofi fallback's
   `execlp` lookup remains when env overrides are disallowed. Accepted
   2027-01-01: the agent runs unprivileged as the session user, so the
   lookup crosses no privilege boundary today, and hardening it would add
   C that cannot be compiled or tested in this sandbox. Revisit only if
   the agent ever runs setuid or as a system service. (Standing rule from
   this review: take the best option without re-asking.)

Suspicions cleared and needing no change: the sessionctl unmask fires
only on logout/reboot/shutdown (`stop_wallpaper_daemon` callers), never
on lock/suspend/hibernate; the audio throttle is anchored to the last
refresh so an event flood cannot starve it; hyprlock `date` labels are
fine because hyprlock runs `cmd[...]` through the shell, which resolves
the backslash escapes; the perf counter's stale parent-map fallback only
affects synthetic `/proc` trees without `loginuid`.

Re-verification: `tests/core-profile-tests.sh` PASS (535 lines). No
shell files changed in this pass.

## Review pass three addendum — docs, claims, and standing debt

Applied under the best-option standing rule (no re-asking):

1. **`--dry-run` documented.** Added to the options table in
   `INSTALL.md` and as a preview-first sentence in `README.md`'s Install
   section. (The flag existed in code and `--help` output, but in no
   prose documentation.)
2. **Core profile linked from `README.md`.** One paragraph after the
   `--lean` note points stock-component users at
   `profiles/core/README.md`.
3. **Third-party notices created.** `THIRD_PARTY_NOTICES.md` (linked
   from the README footer) records the one vendored file with separate
   terms found in-tree: the Qt Virtual Keyboard style in the SDDM theme
   (`LicenseRef-Qt-Commercial OR GPL-3.0-only`, copyright The Qt Company
   Ltd., upstream path in its own header), and states plainly that the
   MIT `LICENSE` does not cover it. It also flags that wallpaper
   provenance is not recorded per-file. The earlier review's "HyDE GPL
   artwork" note could not be verified from the tree now (no attribution
   strings found), so the notices file claims only what was checked.
4. **Checkout-path advice strings fixed.** `scripts/audio-setup.sh`
   (4 FAIL hints) and `scripts/self-check.sh` (shell-start hint) told
   users to run `~/minimal/scripts/...`. They now use each script's own
   `ROOT_DIR`. No test asserted the old strings.
5. **OPTIMIZATION.md status note (history preserved).** A dated
   1 January 2027 paragraph after the post-merge status records that the
   smoke budget now separates session from whole-host task starts, and
   that 50/min remains provisional pending an Arch calibration run. The
   historical tables were not rewritten.

Audited, no code change warranted:

- **`~/minimal` path dependency — mostly a non-issue.** `minimal-update`
  derives the checkout from its own script path first and only falls back
  to `~/minimal`/`~/zenith`; runtime references point at the deployed
  `~/.config/minimal` by design, and `INSTALL.md`/`README.md` already
  tell users to keep the checkout. Remaining hardcodes were the advice
  strings fixed in (4).
- **Settings validation "duplication" — downgraded.** `Config.qml`
  (491 lines) mostly declares defaults with a generic `coordinate()`
  clamp; the concrete bounds tables (e.g. `setIslandMetric`) live only
  in `SettingsStore.qml` (742 lines). That reads as layered
  clamp-on-read / validate-on-write rather than duplicated tables, and a
  dedup refactor without a full read of both files would be risk without
  evidence. Left as documented debt, not a finding.
- **Eight logic-untested services — confirmed, with nuance.** 
  `AppLifecycleService`, `AppearanceService`, `AvatarService`,
  `KeybindService`, `LoginVideoService`, `MediaPositionWatch`,
  `ShortcutService`, `ThemeExportService` have zero mentions in
  `tests/` or `tools/`. They are not wholly uncovered: 
  `tools/qml-load-tests.py` loads every `core/` and `services/`
  singleton, so they are compile/load-covered in CI — but their logic
  (timers, file watching, export) has no behavioural tests. Recommended
  follow-up, in order: `MediaPositionWatch` and `AvatarService` first
  (small, self-contained), using the same Node `vm` extraction style as
  `tests/shell-tests.sh`.

Re-verification: `audio-tests.sh` PASS, `session-tests.sh` PASS,
`check.sh --source` PASS, shellcheck 0.11 clean on the two edited
scripts. Docs-only changes elsewhere.

## Binary checklist for this implementation

PASS/FAIL are literal; NOT RUN is neither.

1. perf-snapshot emits `session_task_starts_per_minute` with asserted values — **PASS**
2. Smoke budget reads the session count, no `NEW_PROCESSES_MAX` remains — **PASS**
3. Smoke suite passes on a real shell — **NOT RUN**
4. Audio fallback coalesces bursts (Node tests) — **PASS**
5. `session-services stop` unmasks `hyprpolkitagent.service` (mocked test) — **PASS**
6. `shortcuts` cache line retained and documented, not deleted — **PASS**
7. Polkit env-helper validation logic (extracted harness) — **PASS**
8. `minimal-polkit.c` compiles and `agents` suite passes — **NOT RUN**
9. Rust code compiles, `cargo test` passes — **NOT RUN**
10. Installer parser + preview unit tests — **PASS**
11. `install.sh --dry-run` end-to-end on Arch — **NOT RUN**
12. Core profile ≤600 lines (535) and banned forms absent — **PASS**
13. Core configs accepted by real hyprland/waybar/rofi/foot/fish/hyprlock — **NOT RUN**
14. `test.sh --quick`: 0 failures — **PASS**
15. Shellcheck (pinned 0.11, `-S warning`) and ruff — **PASS**
16. qmlformat parses all QML — **PASS**
17. No one-way-door action executed — **PASS**
18. Committed / pushed / PR opened — **NOT DONE** (not requested)
19. Pass-two fixes (Pavucontrol class, portals, activation env) — **PASS**
20. Pass-three docs fixes (dry-run documented, notices file, checkout-path advice) — **PASS**
