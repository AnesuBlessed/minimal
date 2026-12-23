# Contributing to Minimal

Thanks for helping. This page covers the repository layout, the tools you
need, how to run the tests and the rules a change has to follow. User
documentation is in the [README](README.md). Implementation notes and the
live-hardware test checklist are in [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).

## Repository layout

| Path | What lives there |
| --- | --- |
| `shell.qml`, `island/`, `panels/`, `components/`, `services/`, `core/` | The Quickshell shell: the Island, its pages, shared controls, services and settings (`core/SettingsStore.qml`) |
| `picker/` | Minimal's wallpaper picker (`Super + W`) |
| `hypr/` | Hyprland configuration in Lua, plus Hyprlock and Hypridle |
| `native/src/` | `minimal-native`, the Rust engine for wallpapers, palettes, thumbnails, the clipboard view and the notification daemon |
| `native/*.c` | Small C helpers: `minimal-native ctl` (toggles Rofi and the picker), `minimal-native notifyctl` (notification client) and `minimal-native bench` |
| `scripts/` | Shell helpers used at runtime (displays, lock, capture, backup, update, ...) and `test.sh` / `check.sh` |
| `rofi/`, `foot/`, `fastfetch/` | App configuration that the palette engine themes |
| `sddm/silent/` | The vendored SDDM greeter theme |
| `tests/` | Shell test suites; `tests/lib.sh` holds the shared helpers |
| `tools/` | Developer-only Python tests (installer UI, QML, terminal prompt) and `requirements-dev.txt` |
| `docs/` | Implementation notes, benchmarking instructions and screenshots |
| `install.sh` | The installer |

## Tools

To run the full test suite you need:

- **Rust 1.88 or newer** (`rustup`, or the `rust` package), for `native/`
- **gcc**, **bash**, **jq**, **git**, **flock** (util-linux)
- **Python 3**, for `tools/` and several mocks in the shell tests
- **Node.js**, for the QML JavaScript model tests
- **Lua 5.4**, for the Hyprland configuration syntax check
- **shellcheck**, **PySide6** and **ruff**: `pip install -r tools/requirements-dev.txt`
  (or the system packages of the same name). PySide6 provides
  `pyside6-qmlformat` for the QML syntax check. The Island tests also need the
  system GL/EGL libraries (`mesa` on Arch, `libgl1 libegl1` on Debian/Ubuntu).
  ruff lints `tools/`; the runtime itself stays Python-free.

Missing optional tools make their checks print `SKIP:` locally. They are never
silently passed over.

## Running the tests

```bash
./scripts/test.sh             # everything (about 4 minutes)
./scripts/test.sh --quick     # everything except the slow display suite
./scripts/test.sh qml rust    # chosen suites; --list shows the names
```

The script runs every suite even after a failure, then prints a summary with
skipped and failed checks. CI runs exactly this script with
`MINIMAL_TEST_STRICT=1`, which turns every skip into a failure, plus:

```bash
cargo fmt --manifest-path native/Cargo.toml --check
cargo clippy --locked --manifest-path native/Cargo.toml --all-targets -- -D warnings
```

Run both before pushing Rust changes. Use `MINIMAL_TEST_VERBOSE=1` to print
each section name as a suite runs.

None of these tests needs Hyprland, Quickshell or a display: helpers run
against mocks in temporary directories. They do not replace testing on a real
desktop; [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md#live-desktop-test-checklist)
has the checklist.

### Writing tests

- Shell suites start with `set -euo pipefail` and then source `tests/lib.sh`.
  Call `section "name"` before each group of assertions and `fail "message"`
  for explicit failures. A failing command reports its file, line and section.
- Use `skip "reason"` when a check cannot run here. Never let a check pass
  silently because a tool is missing.
- New suites go in `tests/<name>-tests.sh` and get an entry in
  `scripts/test.sh`.
- Keep tests isolated: use `mktemp -d`, point `HOME` and `XDG_*` at it, and put
  mock commands first in `PATH`. Never touch the real configuration or system.
- Rust tests go next to the code (`#[cfg(test)] mod tests`). Tests that run the
  binary go in `native/tests/`.

## Checking an installed desktop

These checks leave the desktop configuration alone. A warning can mean
that the user customized a file.

| Script | Answers |
| --- | --- |
| `./scripts/check.sh` | Is the installed desktop complete? Required and optional commands, build artefacts, the SDDM theme, and differences in deployed configuration. Only a missing *required* command or artefact fails it. |
| `./scripts/check-deployment.sh` | What differs between this checkout and what is deployed? A single comparison with no verdict. |
| `./scripts/self-check.sh --passive` | Is the running session healthy? Checks the wallpaper daemon, crash reports, notification service and other session helpers. |
| `./scripts/check.sh --source` | Is the checkout structurally intact? No runtime commands; CI runs this. |

The [full self-check](INSTALL.md#troubleshooting) also captures the screen
and system audio, sends a notification and opens desktop surfaces.

## Rules for changes

- **No Python at runtime.** Python is only for `tools/` and test mocks.
  `scripts/check.sh` enforces this.
- **Register every QML file** in its directory's `qmldir`, as a `singleton`
  if it has `pragma Singleton`. An unregistered file is "not a type" and stops
  the whole shell from loading. `tests/qml-tests.sh` checks this.
- **Never lose user data.** Back up before replacing configuration, write files
  atomically (temporary file plus rename), and do not overwrite a file you
  could not read.
- **The installer must be safe to re-run** and must ask before removing
  packages, replacing a display manager or changing networking.
  Non-interactive runs (`--yes`) never remove packages unless told to.
- **Do not replace the Rofi launcher** with a resident launcher, and do not
  add clipboard or wallpaper pages to the Island.
- **Visual language ("Quiet"):** subtle rounded rectangles rather than pills;
  near-monochrome surfaces built from the `Theme` tokens (`fillSubtle`,
  `fillHover`, `fillSelected`, `hairline`, `track`), with the wallpaper accent
  (`Theme.primary`) kept for one small signal per view (today, an active
  toggle, unread). Red/amber only for real warnings. Text uses
  `Config.appearance.fontFamily` (Inter, installed by `install.sh` as
  `inter-font`) with tabular numbers (`font.features:
  { "tnum": 1 }`) for changing figures and sentence-case labels, not
  spaced-out capitals.
- **Icons:** use the bundled Lucide font through the `Icons` singleton
  (`text: Icons.wifi`, `font.family: Icons.family`). Do not paste raw
  Nerd Font glyphs into shell QML; add a named entry to `core/Icons.qml`
  (codepoints from lucide-static `font/codepoints.json`) instead, then run
  `scripts/subset-icons.sh` (needs fontTools) to rebuild
  `assets/fonts/lucide-shell.ttf`. The shell loads that small subset, not
  the full `lucide.ttf`; the tests fail if an icon is missing from it.
- Shell scripts must pass `shellcheck -S warning`. Rust must pass `cargo fmt`
  and clippy with no warnings (`rust-toolchain.toml` pins the compiler, so
  rustfmt and clippy results do not drift between machines). Python in
  `tools/` must pass `ruff check tools/`.

## Pull requests

Open pull requests against `main`. Describe what changed and how you tested
it. Say which parts you tested on a real Hyprland desktop and which only
against mocks. CI must pass before merging.

## Measuring the live desktop

Run `python3 tools/session-profile.py` during a quiet minute, then repeat
under the same workload after a change. The default 65 seconds includes a
normal one-minute app scan. Use `--seconds 185` to cover the longest empty
scan interval on battery. Use `--all-user` to include unrelated applications.
The tool samples twice and exits. It does not install a monitor.

PSS divides shared pages between processes. CPU and child CPU are milliseconds
during the sample. Child CPU includes children collected during the interval.
Voluntary context switches help locate periodic activity, but do not measure
hardware wakeups or battery drain. Quickshell hosts multiple QML services in
one process. Compare equivalent displays, playback state and open pages.
