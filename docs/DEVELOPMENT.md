# Minimal — development and testing notes

User documentation is in the [README](../README.md); contributor workflow is in
[CONTRIBUTING.md](../CONTRIBUTING.md). This document records what was implemented, what was actually checked, and what should still be verified on a real Linux desktop. Do not treat simulated tests, syntax parsing, or historical measurements as proof of live desktop behavior.

## Project and constraints

Minimal is an Arch/Hyprland desktop built around a Quickshell Dynamic Island, Hyprland Lua configuration, a Rust native wallpaper/theme/notification engine, small C dispatchers, shell helpers, Rofi, foot, Hyprlock and an SDDM theme. The application has no Python runtime dependency; Python in `tools/` is for developer tests.

Minimal aims for a distinct, usable implementation. **Do not install the Omarchy plugin or replace the original Rofi launcher with a resident launcher.** Super+A is the original dual-pane Rofi launcher; the earlier extra Super+Shift+A launcher binding was rejected. Use subtle rounded rectangles, not predominantly pill-shaped surfaces. The shell follows the "Quiet" direction: near-monochrome, font-led, thin Lucide icons from the bundled `assets/fonts/lucide.ttf` (via `core/Icons.qml`), and the wallpaper colour only as a small accent. The resting Island is the clock, one automatic slot (screenshot countdown → recording → critical battery → media title → charging notice → low battery → weather or "Rain 16:00") and a dim tray for muted, Do Not Disturb and keep awake. Usage rings (`components/UsageRing.qml`) are 270° dials that warn at 75% and turn red at 90%. Preserve personal configuration and back up existing files before redeploying or replacing them.

The physical desktop test runs on real hardware; performance measurements and follow-up fixes build on its results. Keep reporting actual limitations instead of presenting an untested feature as verified.

## What was implemented

- **Display settings:** `panels/DisplayOverview.qml`, `DisplayScaleControl.qml`, `DisplaySpecialControl.qml`, `DisplayAutoControl.qml`, `DisplayProfileControl.qml`, `DisplayModel.js` and `scripts/displayctl.sh` implement monitor overview and selection; scale, mode/refresh and rotation previews; relative placement with start/center/end alignment; map drag-to-suggest; exact logical X/Y placement; manual per-output presets; mirroring; enable/disable; and opt-in automatic saved layouts at startup and after hotplug. The implementation is Minimal-native, not a Station or Omarchy plugin.
- **Display recovery:** previews arm an independent 20-second watchdog before changes; Keep uses a matching transaction token and a recoverable commit phase. Topology, identity, supported mode and geometry are checked. Stale/external changes are not blindly overwritten. The last active display and active mirror sources are protected. Enabling an externally disabled or mirrored output uses a guarded fallback placement. Multi-step automatic restoration is best effort and can stop partway; it is not globally atomic. Automatic layouts require reported make, model and serial, with an exact connected-topology match. Geometry is limited to 16 outputs, and mode previews require a reported 8-bit format. Workspace/window moves caused by disabling or mirroring are not automatically reversed. Monitor configuration files are not overwritten.
- **Island and notifications:** refined notification stack/queue, overflow, action handling, history/unread state, pause while hovered/obscured or locked, and native bridge/transport; improved dashboard, media and control interactions, accessible names/focus, dynamic data, and expanded Island fitting. Lock-screen notification cards themselves are not rendered by Hyprlock; Minimal holds and replays notifications through its own lock wrapper.
- **Lock screen and appearance:** shared controls use small rounded rectangular corners (balanced defaults 6/8/10 px); picker follows shell preference, while Hyprland/Rofi/SDDM/Hyprlock use matching fixed defaults. Minimal's marked Hyprlock config is copied to a private temporary scaled layout using the smallest active logical monitor, with reduced-motion handling and matching power-hover hitboxes. Unrecognized or unsafe configs fall back to the original. Authentication stays with Hyprlock. Existing installations need to review and redeploy the marked config for this feature.
- **System and connectivity:** circular system metric gauges, improved saved-Wi-Fi selection/fallback, and a translucent foot background that uses existing compositor blur if enabled. Media seek/player selection, weather refresh and many Settings/shared controls received keyboard and accessible actions.
- **Installer and update:** `install.sh` contains an interactive terminal presentation with private logs, a plain/non-TTY fallback and mock-tested failure/interruption behavior. `scripts/update.sh` previews or fast-forwards the current branch after building the fetched commit in isolation, retaining previous binaries and commit identifiers. It does not rerun the installer or overwrite copied personal/system configuration.
- **Backup:** `scripts/backup.sh` creates private, selective user-configuration snapshots, previews them and restores one item at a time. It supports selected Minimal state including display profiles and automatic layouts. Replacement preserves the previous item in a sibling recovery directory. It is not a package, service, system, whole-home or transactional filesystem backup.
- **Wallpaper, picker and launcher:** Rust owns the wallpaper/palette transaction and thumbnail handling; the picker uses bounded image sizes, smoother rounded imagery and the native backend. The picker is hosted by the desktop shell (`picker/PickerHost.qml`, built only while open). `minimal-native ctl toggle picker` writes `picker toggle` to the shell's control socket, `$XDG_RUNTIME_DIR/minimal-shell.sock`. It starts the standalone `picker/shell.qml` only when the shell does not answer, or when `MINIMAL_PICKER_STANDALONE=1` is set. The original launcher keeps Rofi's desktop-entry cache enabled; a shell-owned inotify watcher reconciles it at startup and marks changes off the Super+A launch path, so `minimal-native ctl` only stats the cache and dirty stamp before opening Rofi. Wallpaper publication across independent processes/outputs is not globally atomic.
- **Benchmark audit:** `scripts/bench.sh` now uses `getconf CLK_TCK` for CPU percentages and labels the measured voluntary context-switch count `vol_cs`, not wakeups. `tests/bench-tests.sh` covers the arithmetic with a non-100-Hz mock clock.
- **Review hardening:** addressed applicable Sourcery findings around stale confirmation tokens, interrupted Keep/recovery, saved-layout migration and size limits, startup/hotplug retry, stale display records, accessibility actions, backup permissions and test coverage. The existing connectivity row already had keyboard handlers; Qt source shows a target-null `DragHandler` reports scene-space deltas, so the existing scene-to-canvas conversion was retained.

## Background work and memory

- The supervisor starts each shell in its own process group. Keep detached user applications outside that group so they survive a shell restart.
- One `minimal-native watch` process handles daemon recovery and runs independent library and Rofi inotify loops. A failed worker retries in 60 seconds. Library changes still emit `LIBRARY=changed`.
- Clipboard confirmations use the shell control socket and fall back to `notify-send` when delivery fails. A cached thumbnail is optional.
- The weather clock sleeps while hidden or unavailable. The scale preview updates once per second while its independent watchdog owns the deadline. Audio bars animate at 20 Hz.
- The greeter ships the Minimal preset and uses its installed fonts. Keep the repository license and `sddm/silent/fonts/OFL.txt`.
- Large RGB and RGBA wallpapers downsample from the centred viewport without allocating a full crop. The avatar PNG is encoded once for both destinations. Standalone video palette extraction scales the frame to 192 × 192 before the 48 × 48 seed calculation. This can slightly change sampled colours.

## Important paths and ownership

| Area | Main files |
| --- | --- |
| Shell and Island | `shell.qml`, `island/`, `panels/`, `components/`, `services/`, `core/` |
| Hyprland and lock | `hypr/`, `scripts/lock.sh`, `scripts/lock-layout.sh`, `scripts/lock-hover.sh`, `scripts/lock-confirm.sh`, `scripts/lock-status.sh` |
| Displays | `scripts/displayctl.sh`, `scripts/display-autostart.sh`, `panels/Display*.qml`, `panels/DisplayModel.js`, `services/HyprlandService.qml` |
| Wallpaper, palette and notifications | `native/src/wallpaper.rs`, `palette.rs`, `theme.rs`, `notify.rs`, `thumbs.rs`, `transaction.rs` |
| Dispatch and picker | `native/minimal-ctl.c`, `native/minimal-notifyctl.c`, `picker/`, `rofi/` |
| User config operations | `scripts/update.sh`, `scripts/backup.sh`, `install.sh` |
| Verification and measurement | `tests/`, `tools/`, `scripts/check.sh`, `scripts/bench.sh`, `native/minimal-bench.c` |

Typical state locations: `$XDG_CONFIG_HOME/minimal/settings.json`; `$XDG_STATE_HOME/minimal/display-profiles.json` and `display-auto.json`; `$XDG_STATE_HOME/minimal-backups/`; `$XDG_RUNTIME_DIR/minimal-display-$HYPRLAND_INSTANCE_SIGNATURE/` for session transactions. Defaults use `~/.config` and `~/.local/state` when XDG variables are unset. Do not execute saved JSON as code.

## Known implementation limits and follow-up context

- Multi-display restore proceeds one guarded output at a time. Layouts that require an unsafe intermediate state may not complete, and a failed restore may leave earlier safe steps applied. Restoration requires complete physical identity fields and an exact topology match; unavailable modes are rejected. Recovery must not overwrite external changes.
- The responsive lock renderer applies only to Minimal's marked, parseable configuration, and the updater intentionally does not migrate copied user/system configuration. Backup/restore is selective, not a complete system recovery mechanism.
- Notification inline replies and content-image previews are implemented for live notifications; sender-specific agent-approval flows are not. Lock-screen cards are held for replay, not drawn by Hyprlock. Generated and fallback palettes are tested to WCAG AA for text pairs, and shell animations honor the reduced-motion setting, but a complete screen-reader review and further adaptation of resting/notification surfaces on very small displays remain unverified.
- Independent wallpaper/palette outputs cannot be published globally atomically. The SDDM theme contains existing TODOs for additional translations/layout handling and initialization performance; investigate before promising those are complete.
- Performance proposals are hypotheses until measured. Existing Island page-loading and service-timer behavior should be inspected before changing it; preserve the original Rofi launcher and avoid introducing a resident replacement.

## Quickshell upgrades

Quickshell links Qt at build time, and its QML API can change between
releases. `scripts/quickshellctl.sh status --check` compares the Qt version
embedded in the binary with the installed `qt6-base`. When they differ,
`rebuild` fetches the official Arch PKGBUILD for the installed quickshell
version, builds it against the current Qt, and installs it with a local
package release that sorts above the distribution build; the next real
distribution rebuild replaces it normally. `install.sh` and
`minimal-update` run the same check and rebuild instead of leaving a shell
that quickshell itself says may crash.

The weekly **Quickshell next** workflow builds upstream git HEAD and runs the
real headless shell suite against it, so an upstream API change is visible
before the distribution package ships it. A failure there is advisory.

## Automated verification

`./scripts/test.sh` runs every suite; GitHub Actions runs the same script with
`MINIMAL_TEST_STRICT=1`, so any check that cannot run fails instead of being
skipped. CI also runs `cargo fmt --check` and `cargo clippy -D warnings`.

What the suites cover, and what they do not:

- **Rust:** unit tests in `native/src` and the wallpaper transaction tests in
  `native/tests/` (mock `hyprctl` and `awww`).
- **Shell:** isolated behavior tests for every helper in `scripts/`, with mock
  `hyprctl`, `systemctl`, `pacman` and similar tools. `tests/lib.sh` names the
  failing section and line.
- **Installer:** the package and service helpers (`tests/installer-tests.sh`)
  and the terminal presentation (`tools/installer-ui-tests.py`) run against
  mocks. A real install has not been run in CI.
- **Native clients:** `minimal-native ctl` and `minimal-native notifyctl` run against a fake
  rofi and a fake daemon (`tests/native-client-tests.sh`).
- **QML:** qmldir registration, a `qmlformat` parse of every QML file, and
  offscreen PySide6 tests for `SettingsStore` and the Island state
  (`tests/qml-tests.sh`). These check syntax and bindings, not Quickshell
  imports, rendering, input or assistive technology.

None of this proves live desktop behavior. Use the checklist below on real
hardware.

## Live desktop test checklist

Back up the configuration first. Avoid changing personal/system files or invoking suspend, reboot, shutdown, SDDM or display-disabling operations without consent and a recovery route. Perform tests on the actual installed versions and record hardware, software versions, setup, commands, results and any errors.

1. **Install and update:** test fresh install, existing customized install, terminal UI/plain modes and failure handling. Verify the installed Hyprland modules, shell, scripts, SDDM, foot, cursor and native binaries. Run `./scripts/check.sh` after installation. Test `./scripts/update.sh --check`, a safe fast-forward update, binary rebuild, interrupted publication recovery and deliberate refusal of dirty/diverged checkouts. Copied configs and SDDM are not automatically upgraded: review and deploy them separately.
2. **Displays:** with a recovery route, exercise 1–3+ monitors, differing resolutions/scales/orientations, fractional logical sizes, hotplug, mirror/disable/enable, external monitor rules, free coordinates, drag suggestions, mode/color formats and saved presets. Confirm Keep/Revert, timeout when the shell exits, interrupted confirmation, external topology changes, startup/hotplug restoration and stale/replacement identities. Check windows/workspaces, cursor and Island routing after changes. Reload personal Hyprland configuration if recovery is needed.
3. **Lock and greeter:** check small and mixed-scale screens, rotated monitors, marked vs custom/unmarked configs, 12/24-hour clocks, reduced motion, hover/power hitboxes, lock/unlock PAM authentication, notification hold/replay, suspend/resume and actual SDDM login. Test with a safe recovery path; do not assume an unmarked config is rewritten. Hotplug while locked is unverified.
4. **Interaction and accessibility:** test Island resting/notification/expanded surfaces on small and scaled screens; keyboard, focus, screen-reader actions, contrast, light/dark consistency and reduced motion throughout. Exercise media, notifications (replacements, actions, expiry, DND, lock/unlock, multiple apps/displays), connectivity, Bluetooth, audio, battery, brightness, capture, clipboard, weather and power controls with real services.
5. **Backup and restore:** test preview and a one-item restore with expendable data, `--replace` recovery, symlinks, copied installer config backups, interrupted operations and app restart. Snapshot creation is not atomic with a running compositor/shell; packages, services, SDDM and full-home recovery are outside its scope.
6. **Wallpaper, picker and styling:** verify multi-output wallpaper/palette consistency, first selection and failure recovery, video/static transitions, thumbnail caching, picker scrolling/rounded masks, launcher app freshness, cursor consistency, transparency and compositor blur. Cross-process and cross-output wallpaper publication is not globally atomic.

## Measuring desktop performance

See the [optimization tracker](../OPTIMIZATION.md) for current targets, paired
measurements, unresolved checks and small independent tasks.

Use a low-end machine as the baseline for the default desktop. Keep the same
code paths across CPU and GPU models. Test at native resolution with normal
motion enabled. Check input response and frame pacing during playback, panel
transitions and scrolling separately from idle CPU and memory. Repeat at a
higher refresh rate when available. Keep interactive transitions responsive
to the display refresh rate.

The greeter starts a silent media player only for a video background. Test
the poster with a missing video and a slow decoder. The first usable video
frame releases the poster. A transition between two screens using the same
video should keep playing from the current position. Check a still image
and a solid colour on either side of a transition as well. Enable the
optional lock screen in a disposable theme copy and check that it receives
the first key before the login form takes focus.

The desktop shell requests Qt Quick's basic render loop through Quickshell's
`DefaultEnv` pragma. It keeps GPU rendering and avoids starting a rendering
thread for each short-lived window. A pre-existing `QSG_RENDER_LOOP` wins.
Compare with `QSG_RENDER_LOOP=threaded` on a fresh test shell. Check repeated
opens, scrolling, mixed-scale displays and multi-screen motion. Leave the
render loop out of the session environment so launched apps keep their own
defaults.

The Island keeps the same width, input mask rules and reserved workspace
while switching between two backing heights. The small one fits all compact
states. The tall one accommodates expanding pages, the settings preview and
notifications until dismissal finishes. Record graphics buffer residency
separately from PSS. A transparent part of a layer still occupies buffer space.

The hosted launcher batches desktop entry discovery once per event-loop
turn. Its list starts when the viewport has positive dimensions. Resolve
theme icons on the image worker. Checking for their existence before
requesting the image stalls the UI while Qt reads a cold theme. Rows show
the initial until a valid icon arrives. Include a missing theme icon and
an absolute filename containing spaces, `#` and `%` in tests.

In a private Wayland session with test entries, check the first open, type to filter,
use the arrow keys, launch a harmless entry and verify the recent order.
Check that installing, renaming and removing entries updates an open search.
Once artwork and icons settle, a stationary launcher should stop submitting
frames. Measure the first buffer separately from the last icon. Alternate
the two builds and compare first opens separately from repeated opens.

The picker, clipboard, power menu and hosted launcher share a Qt Quick
image provider. It reads generated images on demand. The picker writes JPEG
cards even when a filename ends in `.png`. Clipboard previews and the launcher
crop use PNG. Giving the worker these formats directly avoids enumerating
every installed image decoder. Keep the shared QML module under `picker/`
so the standalone picker can also import it. The power menu uses a fixed
provider name for the still published in `current_wallpaper_image`. The
worker reads the path from that marker and only opens regular files.
Try switching between a JPEG, a PNG video frame and a WebP while the
menu stays open. Replacing the frame at the same path should refresh it.
Other user files continue through Qt's ordinary image loader.

Run `bash scripts/build-native.sh "$PWD" "$PWD/build"` to build both
`minimal-native` and `libminimalquick.so`. The provider needs a C++17 compiler,
pkg-config, Qt 6 Quick headers and moc (`qt6-declarative` and `qt6-base` on
Arch). An older updater may have installed only the executable. In that
case the shell uses file URLs until the next full native build. Test both
paths with a replacement at the same filename, encoded punctuation and
portrait and landscape cards. Compare the shell's PSS and mapped image
plugins before opening any panels and again after closing them.

When pkg-config finds libudev, the same extension listens for device events
using Qt socket notifiers. Listen for kernel backlight changes only on
machines with a brightness device. Listen for processed USB device events
only after startup settles and while device sounds are enabled. Check that a
multi-interface device produces one sound and that a remove/add burst stays
silent. Each listener independently falls back to its original `udevadm`
monitor if its subscription fails or the backend is missing. Test both
listeners through enable, disable and re-enable.

Audio routing uses one `minimal-native audio-watch` connection while PipeWire
is ready. It subscribes to sink, card and server changes and sends complete
snapshots in the same format as `scripts/audioctl.sh state`. A volume change
that leaves the routes untouched needs no UI update. An explicit request
on stdin forces a snapshot when a delayed PipeWire node appears. Test an
unchanged jack with a new node as well as unplugging headphones. After two
consecutive failures the shell switches back to `pactl subscribe` and the
state helper. Profile changes still use `audioctl.sh profile`.

Arch's `libpulse` package supplies the Pulse headers (`libpulse-dev` on
Ubuntu). The native stream needs version 14 or later. Builds without those
headers use the existing `pactl` backend. Only the audio watcher loads Pulse.
Keep this separation when benchmarking short commands such as `ctl`.

The three decorative resting playback bars share one 50 ms timer. Each
samples its own rise and fall curve from elapsed time. With the Island
hidden, disabled or parked, or with reduced motion enabled, the timer stops.
The hover strip fetches album art when it opens. It keeps the current cover
across brief visits and drops it if the track changes while collapsed. Check
the disabled Settings preview as well as a track change during hover.
Plain covers need no blur effect. An active backdrop needs one after loading
and may need two during crossfade. Offscreen transform counts measure QML
updates only. Check the visible result and compositor frame times live.

Use `./scripts/perf-snapshot.sh 20` to inspect the running shell and managed
session. RSS includes shared pages at full size. PSS divides shared pages
among their users. The snapshot separates anonymous, file-backed and swap
PSS and counts any RSS fallbacks in the session total. A second Qt desktop
can reduce the file-backed share without freeing any anonymous memory.
Keep other applications consistent between runs and watch swap PSS too.

The headless smoke test saves `startup.pss` before opening panels and
`settled.pss` after the idle minute when the kernel exposes `smaps_rollup`.
These contain the shell's raw KiB values. Compare like stages and renderers.
The software renderer in CI and the desktop GPU have different costs.

For a retention check, take a baseline after startup. Open Home, Weather,
System, Calendar, Settings, Alerts, Controls and the wallpaper picker, close
them, then wait 20 seconds before each sample. Repeat three times with the
same display resolution and library. Compare at-rest samples separately from
peaks while the picker is open.

The Island keeps hover ready. The first expansion loads the navigation and
the requested page during the opening animation. Subsequent visits reuse
the navigation and release idle pages after 15 seconds. With reduced motion
the presentation screen keeps Home ready because the panel appears immediately.
Check both paths, opening a specific Settings section first, Escape during
expansion and switching back to Home after eviction. The track-change card
loads during its fade and releases the cover and position watcher after it
fades out. Test consecutive tracks and a notification interrupting a track.

The optional quick controls only load when enabled. Changing a level should
leave keyboard focus on its tile.

Settings, Weather and Controls compile asynchronously on first use. Only
the selected detail tab loads. Settings opens directly to the requested
section. Check that sidebar navigation followed by another IPC request
changes the section, including after page eviction. Advanced rows first load
on expansion or search. In Island → Content, check that Hover still lets
you remove and restore a slot. Displays keeps its controller during a
pending change so Keep and Revert work from another section.

Home needs disk usage but no sensor scan. System requests both, and the
desktop Power page requests temperatures without disk usage. Check these
pages on separate outputs, closing one while the other stays open.
Controls builds the device list when opened and releases it after the
closing animation. Check the Wi-Fi password field gains focus on the
selected row and clears on dismissal.

Weather and
Alerts share an attached Qt Quick Templates scrollbar with the Island's
own appearance. Test wheel scrolling and dragging with overflowing content.

The power menu creates the action row while its window is visible. Reopening
during the exit fade must disarm any previous confirmation. The area selector
creates one overlay per screen during the existing capture delay. Check
Escape and repeated selections, including cancellation on a second monitor.

The supervisor sets a jemalloc policy for Quickshell and its child processes.
It uses one arena, limits thread caching to allocations up to 4 KiB,
avoids transparent huge pages for allocator mappings
and uses one background worker to return freed memory during idle periods.
Builds using other allocators may see no benefit. An existing `MALLOC_CONF`
takes precedence, including an empty value for allocator defaults.

The picker shares its picture and video indexes across monitors while open.
It resolves the active file before creating the first card set. Try an active
file outside the first seven entries, a missing selection, a videos-only
library and a manual step during startup. The first visible selection should
stay in place unless the user moves it or the library changes.
Each monitor reuses at most seven card delegates, including the two neighbours
just outside the viewport. The closed shell retains a preview revision counter
and leaves the library on disk. To check this, compare the same session with a
small and a large library, including a replacement under the same filename.

Each card and reflection sample a single mipmapped image. The fragment
shader rounds the corners and mirrors and fades the reflection without
allocating separate offscreen masks. Check square, wide and tall pictures
as well as the plain image fallback under `QT_QUICK_BACKEND=software`.
The shader source and its portable Qt 6 bundle live together in the tree.
Only shader edits need Qt Shader Tools. Rebuild from the repository root
and commit the source and bundle together.

```sh
/usr/lib/qt6/bin/qsb --qt6 --qsbversion 64 -o picker/layouts/card.frag.qsb picker/layouts/card.frag
```

The watcher ignores unrelated file changes. A scan keeps one JPEG preview per
indexed wallpaper, bounded to 900 × 500 pixels. It invalidates replaced files
and removes previews when their entries leave the index. A video uses a frame
at two seconds or the first frame for shorter clips.

The hosted picker delays thumbnail maintenance until after opening and skips
repeat scans for a minute after a successful run with a populated index.
The library watcher still handles new files. Standalone picker sessions
and empty indexes bypass this cooldown.

Clipboard history checks the newest 24 image entries for cached previews.
After 45 ms of list processing it stops starting new decodes. A decode in
progress can take longer. The image decoder has a 64 MiB allocation budget
for previews. Large entries can still be copied at their original size.
Test both cold and warm caches with disposable clipboard content.

For a playback check, start a track, open Home with
`scripts/qs-ipc.sh call insights dashboard`, then close it with
`scripts/qs-ipc.sh call insights close`. The resting title and bars should
remain visible. The dashboard ring and hidden graphs should stop animating
once the page finishes fading out. Sample the same track with the dashboard
open and closed, using the same motion settings.

To check wallpaper memory use, run `build/minimal-native align` in an
isolated home with a private `MINIMAL_SHARED_DIR`, a mock `hyprctl` reporting
the target monitor and a test image named by the `current_wallpaper` state
file. Alternate builds and compare elapsed time, CPU time and peak RSS for
portrait, panorama, high-DPI, rotated and monitor-sized images. Measure
`theme refresh` separately. Alignment measures the work to finish the
derived files. The renderer shows the new picture earlier during a selection.
For `wallpaper set --preview-palette`, record the renderer request,
`PREVIEW` line and `COMMITTED` line separately. The renderer request
alone cannot tell when an actual compositor displayed the image.

The daemon query and ffmpeg wait for an exit notification using the same
Linux pidfd support as the daemon watcher. The build uses the target's
system headers. Keep the timeout, child reaping and bounded polling
fallback working on kernels that lack or deny pidfds.

The lock screen and launcher use the centred visible region. The clipboard
tile includes the entire original image. For 8-bit images the Lanczos
viewport and avatar filters and the triangle palette filter work on a
borrowed rectangle, with one floating-point row between passes. Large
reductions still average blocks at twice the output resolution. Only the
twelve thumbnail lines the filter can revisit stay in memory. Check the
results pixel for pixel against `image` when changing filters or dependencies.
Higher bit depths keep the library's full-precision path.

Compare the bytes of the launcher, tile, avatar, lock image and palette
across builds. The lock encoder writes into private transaction staging.
Only staged files may share an inode. The published login and lock images
must have identical bytes and independent files, including after recovery.

The renderer still receives every login and repaint request. For all
outputs, the same monitor query supplies the output names and the focused
screen geometry. A targeted request or a video can query geometry separately.

The disposable `wall-crops.json` record lets unchanged stills reuse their
published images. It covers the source and custom avatar, screen dimensions
and scale, and each private and shared output. Only record a successful
publication. A missing or changed file must cause a rebuild. Bump
`CROP_VERSION` when changing the image generation rules. The `align`
command always regenerates the files.

Time a second `wallpaper ensure` with a warm thumbnail index. Check that
a palette change still takes effect, the renderer receives the image and
the crop files keep their inodes. Repeat with `wallpaper repaint`, then
change the focused display scale, rotate it or remove a greeter copy.

The palette keeps a single disposable `image-seed.json` entry for stills.
It stores the sampled colour before any custom colour override. Its key
includes file identity, size, modification time and change time. Bump
`STAMP_VERSION` if the sampling algorithm changes. Test two successive theme
refreshes, a replacement at the same path, an in-place edit, and a switch
from a custom colour back to the image. Video frame extraction stays separate.

The 38 built-in date masks under `assets/lock-date` use plain 8-bit
grayscale PNGs. The lock date renderer reuses the compressed scanlines
with a colour table whose index supplies opacity. When regenerating masks,
check the decoded RGBA values of every pixel, including transparent edges.

Run on the target desktop only, with anyone using the machine aware that the latency test opens and closes matching surfaces:

```bash
RUNS=10 ./scripts/bench.sh latency
IDLE=30 ./scripts/bench.sh idle
# or RUNS=10 IDLE=30 ./scripts/bench.sh
```

The latency helper measures **dispatcher execution to Hyprland's layer-map event**, not physical keypress, first rendered frame or input readiness. Rofi's generic namespace can match another Rofi surface. Idle output samples only the first matching process per name, reports PSS where accessible, CPU as a percentage of one core, and `vol_cs` as a count of voluntary context switches during the sample—not actual wakeups. Measure actual elapsed time, frame latency/jank, GPU use, power and wakeups with suitable external tools if those are required. Close animated terminals/TUIs before idle measurements.


## Useful commands

```bash
# Every isolated test suite; no desktop needed (see CONTRIBUTING.md)
./scripts/test.sh
./scripts/test.sh --quick          # without the slow display suite
./scripts/check.sh --source        # repository structure only
./scripts/check.sh                 # an installed desktop

# Opt-in maintenance; inspect and back up before applying
./scripts/backup.sh create
./scripts/backup.sh list
./scripts/backup.sh preview SNAPSHOT-NAME
./scripts/backup.sh restore SNAPSHOT-NAME config/hypr
./scripts/update.sh --check
./scripts/update.sh --apply

# Quickshell and Qt (run after a distribution Qt upgrade).
# A successful rebuild keeps the package and log. makepkg cleans up its
# working files, including precompiled headers and object files.
./scripts/quickshellctl.sh status
./scripts/quickshellctl.sh rebuild
./scripts/quickshellctl.sh verify   # real shell, headless, when sway is installed
```

Restore is per item; `--replace` preserves the old destination in a recovery directory and `--yes` skips confirmation. The update tool requires a clean checkout and configured upstream; `--rebuild` rebuilds the current commit without fetching. Both have limits described above. The repository `LICENSE` and `sddm/silent/fonts/OFL.txt` are licensing files and must be retained.
