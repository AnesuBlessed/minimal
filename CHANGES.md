# Changes made during this conversation

This records the repository changes made after the initial review of commit
`30184c332c0a3a8b5badc99370ce081bac3eab15`. The review itself changed no files.


## Drip-inspired Zenith notifications

- Studied [Drip](https://github.com/jrnxf/drip) at commit
  `32d5aaf30222791ab73645b4c9fd41c588c79362` (MIT). Its macOS notch cards,
  bounded visible stack, waiting overflow, lock/hover pause and deliberate
  action presses informed this work. Zenith keeps its own Linux D-Bus server,
  Island and Rust presentation engine; no Drip source or macOS dependencies
  were imported, and Drip's scripting/agent hooks are not implemented.
- `native/src/notify.rs`, `services/NotificationBridge.qml`,
  `island/NotifyStack.qml`, `island/Island.qml` and
  `island/IslandController.qml`: FIFO visible stack, overflow waits instead of
  expiring unseen, clickable waiting badge, independent named pause reasons,
  no competing Island timeout, pause when obscured, in-place application
  replacement updates, coalesced bridge sync,
  retries and daemon-session resynchronization. Expirations are retained until
  acknowledged. A restarted engine checks Zenith's lock-wrapper flock.
- `native/zenith-notifyctl.c`: notification payloads can use stdin, avoiding
  per-argument limits; bounded daemon reads with an overall deadline and
  client socket timeouts.
  `scripts/lock.sh` holds/releases the lock reason synchronously.
- `services/NotificationService.qml` and the notification cards: blocking
  initial history load, persistent per-entry unread state, no replay of DND
  suppressed or restored history, expiry rather than dismiss close reason,
  bounded plain text, three action buttons in history and a short action safety
  gate during card motion/replacement. Existing settings, D-Bus actions and
  verified window focus remain in place.
- Added Rust queue/pause/expiry tests, QML-method and stdin transport tests, an
  optional socket/lock integration test and a CI invocation using the built
  daemon. These are not a live compositor, real-app or visual test. The lock
  recovery applies to Zenith's own `lock.sh`/flock path, not every external
  locker. Media/image-rich notifications, inline replies and agent approvals
  are not implemented; live behavior, competing notification servers and
  multiple monitors still need validation.

## Original launcher restored and picker smoothing

- Removed the previously added resident launcher and Super+Shift+A fallback;
  Super+A again toggles the original dual-pane Rofi launcher. Managed generated
  configs migrate back while disabled bindings and user-owned configs are kept.
  The earlier managed marker and disabled-unbind fixes remain.
- Disabled Rofi's stale desktop-entry cache and skipped extra Rofi config
  parsing for the launcher/window views. App freshness takes priority over a
  potentially faster stale cache; there is no measured speedup yet.
- Grid and coverflow thumbnails now use antialiased rounded masks and visible
  border overlays; coverflow uses mipmaps for transformed cards. Floating masks
  are antialiased and both background buffers are decode-size bounded.
- Restored Rofi dispatch in the latency benchmark and updated regression tests.
  Picker edges and runtime speed still require real desktop validation. The
  resident implementation and its wallpaper barrier were removed; independent
  wallpaper publications still cannot be globally atomic across processes.

## Launcher performance study

- `PERFORMANCE.md`: documented the existing dual-pane launch path, candidate
  approaches, resident-shell tradeoffs, compatibility risks and measurement
  gates. This study makes no launcher performance change.

## Window styling, cursor and installer consolidation

- `hypr/looknfeel.lua`: one-pixel borders, 4px inner and 8px outer gaps;
  retains the existing palette-driven borders and window rounding.
- `hypr/hardware.lua`, `hypr/autostart.lua` and `install.sh`: install and select
  Bibata Modern Ice XCursor at 24px, with Hyprland XCursor mode and GTK
  GSettings synchronization. Sandboxed clients may require additional access;
  desktop cursor rendering still needs a live-session check.
- `install.sh`: moved the installer presentation into the main installer and
  removed `scripts/install-ui.sh`. Updated the existing pseudo-terminal tests to
  extract that presentation without running installation.

## Installer presentation

- `install.sh`: added an original Zenith pixel
  wordmark and an interactive terminal presentation with seven real stages,
  spinner, optional recent output and a private full log. Consent and initial
  sudo authentication remain outside the full-screen view. When it is active,
  sudo uses cached, noninteractive authorization (also for nested commands
  that resolve sudo on PATH)
  and expiration fails rather than waiting for a hidden password prompt.
- `--plain`, `--yes` and non-TTY use retain the ordinary installer output;
  full-screen mode restores terminal settings and shows the log and backup
  paths on success, failure or interruption. Failure does not imply rollback.
- `tools/installer-ui-tests.py`: pseudo-terminal tests exercise log toggling,
  output sanitization, private logs, sudo shim, failure, interruption, compact
  terminals and the non-TTY fallback using mocks. No system install is run.

## Island media visual update

- `island/IslandMedia.qml`: refreshed the compact media presentation with a
  tonal wash, framed artwork and fallback, playback-state badge, clearer track
  hierarchy, player name and a timed progress row. Artwork decoding is bounded
  and the source is released after the presentation fades out.
- `island/IslandHoverItem.qml`: matched the artwork fallback and playback-state
  treatment in the hover view without changing its configurable geometry.
- The updated QML has been syntax-parsed, but its final appearance and behaviour
  still need checking on a live Hyprland/Quickshell desktop.

## Island, usability and recovery follow-up

- `island/IslandDormant.qml`: applies the resting item editor's order and visibility,
  removes empty spacing and centers the actual content cluster.
- `island/IslandExpanded.qml` and `panels/InsightCenter.qml`: show a loading/error
  message during asynchronous page creation, open a directly selected insight
  without also building Weather, keep visited pages warm for 60 seconds after
  closing, and remove noisy load logging. Island navigation and insight tabs gain
  keyboard activation and accessible names; the System image edit action now
  opens its picker.
- `services/SystemService.qml`: tracks visible metric consumers per Island rather
  than allowing the last monitor to overwrite a shared visibility binding.
- `components/MediaTransport.qml`, `panels/DashboardMediaCard.qml`, and
  `panels/DashboardQuickStrip.qml`: visible media controls, keyboard activation,
  focus feedback and accessible labels; larger, elided quick-status values.
  Shared choice, toggle and text-button focus rings stay visible when decorative
  borders are disabled.
- `island/NotifyCard.qml`: preserves action indices even when labels are repeated,
  presents up to three actions, constrains long labels and removes the inaccurate
  locally simulated countdown. `panels/ClipboardPage.qml` places the delete hit
  target above the copy target.
- `scripts/capturectl.sh`: active-window capture uses the focused window geometry
  rather than the entire monitor, and copy-only requests fail if the clipboard
  operation fails. Shell regression tests cover both cases.
- `native/src/wallpaper.rs`: for the first wallpaper selection, attempts to journal
  a known static wallpaper from the daemon when all affected outputs agree, with
  conservative checks for unavailable files and video. Unknown states and distinct
  per-output states remain limitations; this does not create global atomicity.
  Parser and mock-renderer rollback tests cover the supported case.
- Qt's QML formatter parsed the modified QML files; an optional offscreen binding
  test is provided in `tools/qml-island-tests.py` (requires PySide6 and system Qt
  runtime dependencies). The offscreen test and live desktop interactions could
  not be run in the sandbox because graphics runtime libraries are absent.

## Safety and installation

- `install.sh`: requires explicit confirmation (or `--yes`), backs up existing
  user configuration, SDDM theme/config/shared assets, and records systemd
  service/default-target state before installation. It refuses key directory
  symlinks instead of modifying their targets, replaces destination links safely,
  preserves an existing palette, uses the locked Rust build, and stops if final
  verification fails. It also checks the actual `Hyprland` executable name.
- `scripts/check.sh`: missing required commands or native binaries now produce
  a nonzero exit status instead of an unconditional success message.
- `README.md`: explains installer effects, backups, recovery, the retained
  checkout requirement, build/test commands, and wallpaper recovery limits.

## Wallpaper and theme updates

- `native/src/transaction.rs`: stages generated files, preflights destination
  writes, preserves old files/symlinks and modes in a durable undo journal,
  serializes publication through the existing mutation lock, rolls back failed
  or interrupted publication, and refuses to overwrite unrelated external edits
  during recovery. Per-file renames are atomic; this is **not** an atomic
  multi-file/compositor switch.
- `native/src/wallpaper.rs`, `wallpaper_align.rs`, `palette.rs`, `theme.rs`,
  `main.rs` and `config.rs`: stage wallpaper stills, crops, palettes, consumer
  configs, shared greeter assets and state before changing the renderer. Failed
  changes restore files and attempt to restore the recorded previous wallpaper;
  the next mutation or `wallpaper recover` retries interrupted recovery. Theme
  and alignment changes use the same journal. Video startup is checked and the
  all-output argument uses mpvpaper's `ALL` form.
- Important limits: independent readers can observe intermediate file versions;
  the compositor cannot join the filesystem transaction; renderer recovery
  requires the old file and a working compositor. There is no guaranteed
  previous display on a first selection, and the single saved wallpaper cannot
  restore distinct prior wallpapers for multiple outputs. A conflicting external
  edit requires manual resolution; do not delete the pending journal blindly.
- `native/src/config.rs` and `wallpaper.rs`: wallpaper discovery no longer
  follows directory-symlink cycles, and `file://` decoding preserves UTF-8 and
  percent-encoded bytes.
- `hypr/paths.lua`: reads the installer root file from `XDG_CONFIG_HOME` when set.

## Desktop behavior

- `native/src/notify.rs`, `native/zenith-notifyctl.c`, and
  `services/NotificationBridge.qml`: publish a new revision for changed
  animation snapshots, distinguish restarted daemon sessions, bound socket read
  waits, and use a private, ownership-checked notification directory instead of
  a shared `/tmp/zenith` fallback. The QML bridge also resolves the shell root
  correctly when `ZENITH_ROOT` is absent.
- `scripts/sessionctl.sh`: uses logind's `CanSuspend`/`CanHibernate` responses
  instead of unsupported `systemctl` verbs, including authorization challenges.
- `scripts/capturectl.sh` and `services/CaptureService.qml`: atomically reserve
  unique screenshot and recording filenames, reject invalid screenshot output
  modes, and tell `wf-recorder` to use its reserved recording path without an
  overwrite prompt.
- `services/WeatherService.qml` and `scripts/lock-status.sh`: store and check
  the weather temperature unit and display cached Fahrenheit values as °F.

## Developer experience and tests

- `.gitignore`, `native/Cargo.toml`, and `native/Cargo.lock`: track locked Rust
  application dependencies and declare Rust 1.88 as the minimum version.
- `.github/workflows/checks.yml`: runs locked Rust tests, shell syntax and
  regression tests, and compiles the C clients on pushes and pull requests.
- `tests/shell-tests.sh`: tests logind probing, capture name uniqueness, weather
  units, and verification failure using isolated directories and mock commands.
- Rust unit tests cover notification revisions and hover expiry, private runtime
  directory handling, wallpaper URL decoding, symlink-cycle discovery, journal
  rollback and recovery conflicts. `native/tests/wallpaper_transaction.rs` tests
  renderer failure and preflight failure using a mock daemon and isolated XDG
  and greeter directories, with the real image crate when run through Cargo.

## Validation performed here

Shell regression and syntax checks, and strict C client compilation, were run
in the sandbox. Rust unit tests and the wallpaper integration test also passed
in an isolated harness using the actual project sources, real serde dependencies,
and a **stubbed image crate** because the sandbox cannot download crates.io
archives. The complete locked Rust suite with the real image crate and live
Hyprland, SDDM, hardware and compositor tests still need to run in CI or on a
supported Linux machine.

### Liquid notification presentation and silent wallpaper success

- Replaced the shared rectangular popup background and slide/fade cards with an
  Island head, bead-to-pill growth, a narrowing curved liquid neck, pinch-off,
  and reverse retraction on timeout or the card close button. New cards feed
  from the preceding visible surface; queued cards wait for a visible slot.
- The small circular ring reads the native engine's remaining visible lifetime,
  not an independent QML timer. The countdown begins after entrance; hover,
  lock, and other Island surfaces pause it. Expiry is acknowledged to the
  existing service after retraction; normal history and actions remain there.
  Reduced motion shortens the morphs. External application withdrawal or
  action invocation may still remove a popup without a retraction.
- Removed the routine successful wallpaper `notify-send` while retaining the
  command's status output and existing UI/error paths. A mocked notifier test
  checks that a successful transaction does not notify.
- Native clock/queue/replacement tests, mocked wallpaper transactions, shell
  and QML parser checks run without a desktop; they cannot establish how the
  liquid shape or pointer interaction looks and behaves on Hyprland/Quickshell.
  Real-compositor testing remains necessary.

### Saved Wi-Fi, circular system gauges and terminal glass

- Corrected the Wi-Fi row to connect a remembered NetworkManager profile first,
  rather than automatically opening a password input for all secured networks.
  `NoSecrets` opens the PSK input for supported Wi-Fi types; other failure and
  timeout reasons are reported without pretending a password is always needed.
  A saved profile can exist without saved credentials. Removed the previous
  implicit secret clearing, profile deletion and autoconnect modification on
  failed/cancelled password attempts. Quickshell/NetworkManager still controls
  storage of a newly submitted password and an already-started connection.
- Reworked the existing System insight page into six circular gauges for CPU,
  memory, storage used, CPU temperature, GPU load and GPU temperature, with
  explicit unavailable states. Temperature arcs are a visual 0–100°C scale,
  not a reading of hardware thermal limits. Existing sampling and detailed
  device information are retained; CPU/memory availability is tracked.
- Set Foot background alpha to 0.78 in the main config, after the generated
  palette include, so wallpaper palette regeneration does not reset opacity.
  Existing Hyprland window blur handles the translucent area when enabled;
  other windows, rather than wallpaper, will show through when behind Foot.
- Added mock-driven tests of the actual QML JavaScript Wi-Fi paths and metric
  parsers, and configuration checks for Foot alpha. These are not live
  NetworkManager, Foot, Hyprland, rendering or GPU-performance tests.

### Island interaction and notification refinements

- Replaced the notification overlay's single rectangular input region with
  separate head, settled-card and overflow hit rectangles. Transparent gaps
  and sides no longer deliberately intercept pointer input, and notification
  geometry stops resizing through the drip entrance so it is not clipped while
  the surface expands. The head now opens notification history. The hit regions
  are rectangular approximations, not per-pixel liquid-shape masks.
- Routed popup-body activation through the existing settled-action gate and
  limited it to the icon/text areas, preventing a body action from competing
  with a close or named-action button. A body with no default action now uses
  the native dismissal path, preserving the retract animation. The countdown
  ring indicates a paused stack and exposes its state to accessibility tools.
- Added keyboard focus, focus outlines, Enter/Space activation and accessible
  names to dashboard cards including media. The dashboard's CPU/RAM summary
  shows unavailable rather than a misleading initial zero; notification age
  now updates with the existing shared clock instead of staying stale.
- Added isolated tests for popup hit-region geometry, the action gate and
  relative dashboard times. QML parsing and shell tests do not verify rendering,
  actual Wayland input regions, event arbitration, screen readers or live
  desktop interaction; those require a real Hyprland/Quickshell session.

### Lock-screen and corner styling

- Refined hyprlock with a compact, bordered authentication panel, a subtly
  rounded avatar and password field, a separator, an Enter hint, and clearer
  checking/failure feedback. Retained the wallpaper background, weather,
  notification hold and existing power actions. Hyprlock/PAM still owns the
  actual authentication; the arrow is an indicator, not a submit control.
- The lock clock now reads the shell's 12/24-hour preference. Corrected power
  hover hitbox calculations for scaled and rotated monitors and preserve the
  locker's exit status after cleanup. Avatar override conversion explicitly
  writes PNG and publishes the SDDM copy by atomic rename using private temp
  files. These operations remain best-effort and do not block locking.
- Reduced shared shell surface radii and aligned the standalone picker, Rofi,
  Hyprland window corners, and Zenith SDDM/hyprlock defaults. The picker reads
  the shell Corner character setting; separate external configs remain fixed,
  and third-party application interiors are not controlled by Zenith. Circular
  indicators, controls and the growing notification bead remain circular.
- Added isolated tests for clock preference, mock scaled/rotated monitor
  geometry, avatar publication, lock failure cleanup, picker settings and the
  corner tokens. Real hyprlock authentication, compositor scaling, SDDM, Rofi
  and the final appearance still require live desktop testing.

### Display overview (first display-management step)

- Added a Station-inspired, Zenith-native read-only monitor map and selectable
  output list under Settings → Displays. It uses Hyprland's live snapshot to
  show physical mode, scaled/rotated logical layout, orientation, position,
  and, when reported, mirror source. The selected output can be made the
  existing Zenith Island primary, or automatic routing can be restored.
- The view refreshes on entry, topology/configuration events, or request; failed
  refreshes mark prior results stale and block selecting them as primary. No
  monitor rules or display modes are written. No Omarchy plugin is installed.
- Added isolated JavaScript coverage for scale, rotation, negative coordinates,
  mirroring, malformed data, and selection on refresh/hotplug. Rendering, input,
  and actual multi-monitor behavior still require a live Hyprland session.

### Display scale preview

- The Settings display view now offers session-only scale changes for the
  selected active output. Confirmation is explicit; an independent 20-second
  watchdog is armed before applying the change and can restore it if the shell
  closes. Keep verifies the live output and never writes user configuration.
- Inputs, current mode and geometry are validated; 10-bit output depth is
  preserved when reported. Mirroring, fractional logical pixels, overlap and
  disconnected adjoining outputs are refused instead of silently rearranging
  monitors. A changed external topology is not overwritten by rollback.
- Added Hyprland-double tests for confirmation, expiry, detached recovery,
  rejection, hotplug conflicts, multiple displays and invalid input. These
  tests do not establish real compositor behavior; live verification of
  scaling, recovery and application interactions is still required.

### Display mode preview

- Added a keyboard-selectable, scrollable list of the active display's reported
  resolution/refresh modes. Selection is staged before preview; the shared
  session-only Keep/Revert workflow now handles mode and scale changes. Its
  confirmation remains visible while navigating other Settings sections.
- The helper independently verifies that a mode is advertised, validates its
  geometry, preserves existing independent watchdog and stale-topology guards,
  and requires a reported 8-bit format for mode edits. Old in-flight scale
  previews remain recoverable across an update. No monitor config is written.
- Extended compositor-double and model tests; live mode switches, focus and
  rollback remain unverified on physical Hyprland outputs.

### Display orientation preview

- Added 0, 90, 180 and 270 degree orientation previews to the selected display.
  Existing output flips are preserved rather than toggled. The shared session-
  only confirmation banner and independent watchdog cover orientation changes.
- Reuse the layout checks for scaled/rotated geometry, refusing changes that
  introduce overlaps, break existing output adjacency, or involve mirroring.
  No persistent monitor settings are written. Simulated tests cover normal
  and flipped displays, confirmation, recovery, and geometry conflicts; live
  compositor behavior and physical monitor rotation remain unverified.

### Display arrangement preview

- Added centered left/right/above/below placement relative to another active
  display in Settings. The selected output alone moves in logical coordinates;
  Keep/Revert and the independent session-only watchdog remain in control.
- The helper validates connector names, scale and rotation, bounding positions,
  and every active output; it rejects overlap, disconnected graphs, mirrored
  outputs and layouts with more than 16 active outputs. It does not rewrite
  personal monitor configuration or move other outputs.
- Added isolated placement tests for negative coordinates, scaling, rotation,
  hotplug/conflicts, timeout rollback, three-output connectivity and invalid
  input. Drag-and-drop, persistence and live hardware testing remain open.
- Added ROADMAP.md to track completed, pending and hardware-deferred work.

### Manually restorable display presets

- Added one private, versioned preset per output under Zenith's state directory.
  Save the current output after confirming it, then explicitly preview the
  preset later with the same independent Keep/Revert watchdog. Presets do not
  auto-apply and do not modify personal Hyprland monitor files.
- Version checks, private permissions, connector/mode/geometry validation,
  output identity comparison, profile locking, atomic replacement and
  compare-before-replace guard the data; stale UI confirmations cannot replace
  or remove a changed preset. Existing unknown or symlinked files
  are refused. Position changes validate the whole connected layout. If the
  compositor reports no make/model/serial, connector matching cannot prove the
  physical monitor is unchanged.
- Added isolated tests for save, replacement, removal, invalid data, concurrent
  writers, profile-lock release, identity mismatch and safe preview/revert.
  Actual persistence and recovery on Hyprland hardware remain unverified.

### Display edge alignment

- Added keyboard-accessible start, center and end alignment for relative display
  placement; the existing direction buttons still start guarded previews. Start
  and end mean top/bottom for side-by-side or left/right for stacked displays.
- The whole-layout check now uses the proposed dimensions, scale and rotation
  as well as the proposed position, including when restoring a saved preset.
- Mock tests cover directions, unequal sizes, rotated/scaled logical dimensions,
  unsafe input, overlap and recovery. Live multi-monitor testing remains open.

### Checkout update tool

- Added `scripts/update.sh --check`, `--apply` and `--rebuild`: fetch/inspect
  the current branch's upstream, reject dirty or diverged checkouts, build the
  target commit before fast-forwarding, and retain a backup of existing native
  binaries and commit IDs. Rebuild uses the current commit without fetching Git
  upstream; Cargo may still need to download dependencies.
- Updates do not rerun the installer, install packages or replace personal and
  system configuration. Copied configuration is not automatically deployed.
  Individual binaries are replaced atomically, not as one global transaction.
- Local Git repository tests use fake compilers to exercise confirmation, clean
  tree and fast-forward requirements, failed builds, symlink refusal, backups,
  publication and rebuild without a reachable Git remote. Real native builds and desktop upgrades have
  not been verified by these tests.

### User configuration backup and restore

- Added a private selective snapshot, list, preview and one-item restore tool.
  Explicit replacement keeps the prior item in a sibling recovery directory.
  Existing installer backups can also restore user config items. Symlinks are
  copied as links, destinations are staged locally and no sudo/system files or
  packages are touched. Snapshots are not a transactional view of running apps;
  replacements are not an atomic multi-item operation.
- Added isolated tests for previews, missing items, confirmations, preservation,
  symlinks, installer backups and unsafe paths. Live usage is still unverified.

### Settings navigation

- The section sidebar now scrolls in shorter layouts and follows keyboard focus.
  Sections have accessible names, selected-state descriptions and a focus border
  even when decorative item borders are disabled. Other small-screen and full
  desktop accessibility work remains pending.

### Display map placement and expanded Island fit

- Dragging an active display tile suggests the nearest supported edge and
  alignment. Preview is explicit and uses the same validation, Keep/Revert and
  recovery watchdog as the accessible direction buttons. No rule is applied
  merely by dragging; changing topology clears the suggestion.
- Expanded Island pages reduce their presentation scale only as needed to fit
  the current screen's logical dimensions and top margin, including live-edit
  offset. User scale remains the maximum. Very small displays can produce small
  text; resting, notification and lock surfaces still need responsive work.
- Pure geometry and snapping tests, shell regressions and QML syntax checks do
  not replace live pointer, screen-scaling and multi-monitor validation.

### Accessible shared controls

- Added screen-reader names, roles, state descriptions and actions to shared
  settings controls and connectivity rows. Labeled Settings sliders, toggles
  and stepper buttons, ensured focused controls remain visibly outlined when
  decorative borders are disabled, and made connectivity details keyboard
  reachable. Insight page transitions now follow reduced-motion and motion-speed
  preferences. Keyboard and assistive-technology behavior needs live validation.

### Responsive Zenith lock layout and accessibility

- At lock time, derive a scale from all active logical monitor sizes. A temporary
  private copy of the marked Zenith Hyprlock layout scales its numeric widget
  geometry and disables animations when reduced motion is selected. Unsupported
  config syntax, missing marker or unavailable monitor data fall back to normal
  Hyprlock; the personal config and authentication commands are not rewritten.
  Power-hover hitboxes use the same scale. Existing deployments must manually
  review and install the marked layout to activate this feature.
- Added isolated tests for mixed/rotated outputs, temporary config cleanup,
  reduced motion, fallback, hitboxes, and preservation of authentication and
  power commands. Real lock authentication and hardware behavior remain untested.
- Made media seeking, media player selection and weather refresh/retry available
  to keyboard and assistive-technology users. A full visual and accessibility
  audit still requires a live session.

### Guarded mirror/disable and optional automatic display restore

- Added two-output mirror and disable previews, timed rollback and restoration
  of Zenith-owned session changes. External topology changes block stale replay;
  workspace/window placement is not restored. Existing externally disabled or
  mirrored outputs are not managed and multi-output automatic restore is pending.
- Added opt-in single-output automatic persistence using validated private JSON,
  stable make/model/serial matching, advertised modes, and a guarded startup
  preview. Kept changes update the saved state; personal monitor files are not
  rewritten. Zenith's shell initiates restoration once per session.
- Simulated display transactions and syntax tests pass; real compositor, QML,
  hardware, hotplug and recovery behavior remain unverified.

### Multi-display restoration and expanded output controls

- Added identity-matched automatic layouts for multiple displays, including
  mirrored and disabled outputs, startup and debounced hotplug restoration,
  migration of single-display preferences and retention of dock layouts.
  Restoration uses individually guarded previews and stops on unsafe/stale
  changes; it may stop partway rather than force an unsafe intermediate layout.
- Expanded mirror/disable previews to multiple outputs, protected mirror sources
  and connected layout geometry, and added guarded enable/extend fallback for
  outputs previously managed elsewhere. Added exact logical coordinates to the
  arrangement controls. Personal Hyprland configuration remains untouched.
- Automated Hyprland doubles and QML syntax checks do not replace live desktop,
  display, hotplug, accessibility and workspace-movement testing.

### Display review and recovery hardening

- Keep and Revert from Settings now carry the displayed transaction token;
  confirmation is journaled before updating recovery records or automatic
  profiles, allowing interrupted commits to be retried instead of rolled back.
- Startup failures remain retryable, hotplug events queue behind in-flight
  restoration, and saved multi-output settings are retained for mirrored and
  disabled displays. Stale records, inactive mirror sources, dock migration,
  saved-state size limits and exact-position refresh are handled more safely.
- Tightened backup-store permissions, added the missing accessible press
  actions, and expanded mocked interruption, identity, migration, startup,
  placement, and permission tests. Qt's target-null DragHandler source uses
  scene-space deltas; its existing canvas conversion was retained.
- Automated and syntax checks are not live compositor, screen-reader, or
  hardware validation.
