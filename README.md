# 🌌 Project Zenith

> **The Zero-Bloat, Event-Driven, Hardware-Aware Hyprland Desktop Environment**
> Quickshell Dynamic Island · native Rust wallpaper/theme/notification engine · C fast-path dispatchers · standalone QML wallpaper picker · Zero Python.

---

See [ROADMAP.md](ROADMAP.md) for the current feature-by-feature progress and
remaining work.

## ⚡ Core Philosophy

1. **One implementation per action.** Wallpaper changes, palette generation, launcher crops and theme consumers are owned by `zenith-native` (Rust). QML never shells out to ad-hoc helpers for theming.
2. **Sub-millisecond hot paths.** `zenith-ctl` (C) toggles rofi and the picker by PID, without bash/pgrep cascades.
3. **Measured idle cost, not a slogan.** Nothing polls on a fixed short cadence: service timers are gated on the panels that consume them, the clock wakes once a minute, and the NetworkManager owner is re-checked every 30 s instead of every 3 s. `./scripts/bench.sh` reports the real latency and idle figures on your hardware instead of asking you to believe a number here.
4. **Universal portability.** Arch Linux, EndeavourOS, CachyOS, Manjaro, Garuda, ArcoLinux.
5. **Strict Zero-Python standard.** Compiled C + Rust + POSIX shell + QML only.
6. **One lock-screen contract.** hyprlock and the SDDM greeter consume the same generated background, palette, avatar and status snapshot; SDDM runs as a Qt6 theme with the real greeter proxy API and a Silent-inspired card rendered in Noto Sans.

---

## ⌨️ Keybindings (defaults)

| Keys | Action |
| :--- | :--- |
| `SUPER + T` | Terminal (`foot`) |
| `SUPER + A` | Dual-pane Rofi application launcher |
| `SUPER + Tab` | Window switcher (rofi) |
| `SUPER + V` | Clipboard history (rofi) |
| `SUPER + SHIFT + C` | Wipe clipboard history |
| `SUPER + W` | Wallpaper picker (standalone Quickshell) |
| `SUPER + SHIFT + W` | Random wallpaper |
| `SUPER + N` | Island control center |
| `SUPER + SHIFT + N` | Notifications |
| `SUPER + Space` | Island control center (alias) |
| `SUPER + ,` | Zenith settings |
| `SUPER + E` / `B` / `O` | Thunar / Firefox / Codium |
| `SUPER + Q` | Close window |
| `SUPER + M` | Fullscreen toggle |
| `SUPER + SHIFT + F` | Floating toggle |
| `SUPER + [1-9]` | Workspaces 1–9 |
| `SUPER + BackSpace` | Scratchpad workspace |
| `SUPER + L` / `SUPER + ALT + L` | Lock (`hyprlock`) |
| `SUPER + Escape` | Session overlay |
| `SUPER + SHIFT + S` | Region screenshot (Island flow) |
| `SUPER + SHIFT + R` | Region recording (`wf-recorder`) |
| `Print` | Region screenshot → clipboard |
| `SHIFT + Print` | Region screenshot → `swappy` |
| `SUPER + SHIFT + O` | Region OCR → clipboard |

Shortcuts marked "managed" in **Settings → Shortcuts** are written to
`~/.config/hypr/shortcuts.lua`, which `keybinds.lua` loads with `pcall(require, "shortcuts")`.

---

## 🔒 Lock screen

`SUPER + L` (or `SUPER + ALT + L`, or closing the lid) runs `scripts/lock.sh`,
which takes an atomic `flock` guard, refreshes the shared status snapshot, then
launches `hyprlock` without inheriting the guard. The surface is palette-driven:
two-tone clock, date, softly rounded avatar and authentication panel, a weather
cluster and a four-button power tab. The clock follows the Island's 12/24-hour
setting. Authentication still belongs to hyprlock; the arrow is a visual hint,
not a clickable unlock button.

The background is the current wallpaper, not a solid colour or stock image. The
native transaction cover-crops it to the monitor (no stretching), blurs it
softly, multiplies it by `0.66, 0.66, 0.70` (a touch cool) and applies a radial
vignette from 1.0 at the centre to 0.60 at the corners, then writes
`~/.cache/zenith/wall.lock.png`. hyprlock draws that file with
`blur_passes = 0`: a second blur pass on top of an already blurred image turned
the wallpaper into black fog. The greeter reads the same bytes from
`/var/lib/zenith/lock-bg.png`, so both screens show the same softened rice.

For the marked Zenith lock layout, `lock.sh` fits a temporary copy to the
smallest connected logical screen and respects Zenith's reduced-motion setting.
The installed `hyprlock.conf` is never rewritten. If display detection fails,
the config is unmarked or includes another config, or its geometry cannot be
safely parsed, the launcher falls back to the normal Hyprlock configuration.
The same scale adjusts the power-tab hover hitboxes. Very small screens may
have small text; layout, authentication and power actions still need testing on
your hardware. Existing installations need the marked lock configuration
redeployed (after backing up customizations) to use this behavior.

Weather widgets read
one Open-Meteo snapshot (wttr.in is the fallback), so the icon, temperature,
condition and hi/lo always agree. The avatar is a square centre-crop of the
wallpaper unless `~/.config/zenith/avatar.png` exists; both the native
transaction and `lock-avatar.sh` honour that override. The power tab polls
`lock-hover.sh` every 150ms, which watches the pointer with
`hyprctl cursorpos` and renders the hovered glyph in the palette's `warning`
tone with a 2px lift, because hyprlock 0.9.7 has no `onhover` colour. Its
monitor lookup accounts for output scale and rotation. The pointer stays visible
(`hide_cursor = false`) so that hover can be aimed. Text is Noto Sans with
JetBrainsMono Nerd Font glyphs;
glyphs are padded inside Pango markup because Hyprgraphics sizes textures to
Pango's logical advance, which is narrower than Nerd Font ink.

---

### Surface corners

Zenith's shared shell cards and controls use small, softly rounded corners;
**Settings → Appearance → Corner character** still offers subtle, balanced and
round variations, and the wallpaper picker follows that choice. Hyprland windows,
Rofi, the Zenith greeter and hyprlock use matching fixed default radii; changing
the shell setting does not live-update those external configs. Circular gauges,
status dots, toggle knobs and the notification's growing bead intentionally
remain circular. Third-party applications control their own internal styling.
Hyprland and hyprlock configurations and the SDDM theme are copied at install
time, so existing installations need those copies redeployed to see the new
defaults; back up local customizations before replacing them.

## 🛠️ Directory layout

```
zenith/
├── hypr/                 # Modular Hyprland Lua config (+ generated colors.lua)
├── native/               # Rust engine and C dispatchers
│   ├── zenith-ctl.c      # PID toggle dispatcher (launcher, clipboard, picker, window)
│   ├── zenith-notifyctl.c # C client for the notification presentation engine
│   └── src/              # main.rs, notify.rs, wallpaper.rs, palette.rs, theme.rs, …
├── picker/               # Standalone Quickshell wallpaper picker (hyprquickpaper layout port)
│   ├── shell.qml         # Loads layouts/<active_layout> from config.json
│   ├── layouts/          # Picker layouts, themed through theme/Zn.qml
│   └── theme/Zn.qml      # Palette bridge + native backend calls
├── island/               # Quickshell Dynamic Island
├── sddm/silent/          # Qt6 SDDM greeter themed from the same lock assets
├── services/             # Quickshell service singletons (audio, network, wallpaper, …)
├── rofi/                 # Wallpaper-aligned launcher, clipboard and selector themes
├── foot/                 # Terminal configuration
├── wallpapers/           # Curated wallpaper collections
├── scripts/              # Capture, clipboard, idle, session, shortcut and theme helpers
├── install.sh            # Arch installer
├── scripts/check.sh      # Post-install verification
└── scripts/bench.sh      # Measured latency + idle cost (builds native/zenith-bench.c)
```

---

## 🚀 Installation

```bash
git clone https://github.com/AnesuBlessed/zenith.git
cd zenith
chmod +x install.sh
./install.sh
```

The installer:

1. verifies Arch/derivative and installs the runtime packages (`awww`, `wf-recorder`,
   `grim`/`slurp`, `cliphist`/`wl-clipboard`, `rofi-wayland`, `quickshell`, `hyprlock`,
   `hypridle`, `imagemagick`, `jq`, fonts, …), and Bibata Modern Ice cursors
   from the AUR, plus optional `mpvpaper`;
2. builds `build/zenith-ctl` (C) and `build/zenith-native` (Rust);
3. deploys the Hyprland Lua modules, scripts, foot config and a default palette/settings;
4. bootstraps the wallpaper + palette transaction when run inside Wayland;
5. runs `scripts/check.sh` and prints the first steps.

The desktop uses one-pixel window borders, tight visible gaps, and the
24-pixel Bibata Modern Ice XCursor theme. Hyprland uses XCursor for its own
pointer and exports it to clients; its GSettings sync updates GTK when the
GNOME interface schema is available. Some sandboxed applications may need
theme access configured separately. Start a new Hyprland session to apply these
defaults after installing.

### Application launcher

Super+A toggles the original dual-pane Rofi launcher, with app search and
window/run modes. Desktop entries are scanned on each open rather than read
from Rofi's potentially stale desktop cache, so installed and removed apps
are reflected on the next launch. This trades some launch work for freshness.
The launcher uses its own theme with `-no-config`, avoiding extra user/system
configuration parsing; Rofi settings in those configs do not apply to this
launcher or the Super+Tab window view. Restart or reload Hyprland after an
upgrade to apply the restored shortcut. Wallpaper crop alignment across
independent processes, outputs and scales is not globally atomic.

### Keyboard and accessibility

Settings navigation and its shared toggles, sliders and steppers are reachable
by keyboard and expose labels and actions to assistive technology. Shared
connectivity rows expose their details button separately; weather refresh and
media seeking also support keyboard interaction. These improvements do
not yet cover every desktop control, and screen-reader behavior needs live testing.

### Small displays

Expanded Island pages fit within the screen's logical dimensions, reducing the
chosen Island scale only when needed. At very small sizes this can make text
smaller; it does not yet adapt every resting or notification surface.
Screen scaling and interaction still need testing on a real Hyprland desktop.

### Display overview

Open **Settings → Displays** for a visual map of the active Hyprland outputs.
Select a monitor in the map or keyboard-accessible list to inspect its mode,
scale, orientation and position, and use it as Zenith's primary Island display.
**Automatic** restores automatic selection; Island placement controls whether
that preference is used. The map refreshes on display/configuration events or
with **Refresh**. If a refresh fails, the last result is marked as stale and
cannot be selected as primary.

This Zenith-native view is inspired by the multi-monitor concept in
[Station](https://github.com/Yakumy/Station); it does not install the Omarchy
plugin. **Display settings** can preview scale, orientation, resolution and
refresh rate on the selected active output, using only modes reported by
Hyprland. Rotation preserves an existing flipped orientation. With two or more
active outputs, choose a reference display and edge alignment, then preview
placing the selected one left, right, above or below it. You can also drag a
monitor on the map: it snaps to the nearest supported edge and alignment and
shows a suggestion. Select **Preview** to apply it temporarily, or **Cancel** to
leave it unchanged. Start aligns the top or left edges, center aligns their
centers, and end aligns the bottom or right edges. The directional buttons remain
available for keyboard use. Exact logical X/Y coordinates can also be previewed
for free edge alignment, subject to the same layout validation. Confirm
**Keep** within 20 seconds or an independent watchdog attempts to
restore the original settings even if the settings shell closes. A Keep uses
the displayed transaction token and records a recoverable confirmation before
updating saved data. The confirmation stays visible while navigating other Settings sections. By default the choice is temporary: a Hyprland config reload or a new session
can restore your configured settings. Zenith does not write or overwrite monitor
configuration.

**Saved display preset** stores one manually restorable preset per connector in
`$XDG_STATE_HOME/zenith/display-profiles.json` (normally
`~/.local/state/zenith/display-profiles.json`), with private file permissions.
After keeping a preview, use **Save current**; use **Preview saved** to restore
it later through the same timed confirmation. Replacing or removing a preset
requires confirmation. Presets do not apply automatically at login or reload,
and Zenith does not modify your `monitors.lua`. A preset is rejected if the
connected display identity or advertised mode no longer matches, or if applying
it would create an unsafe layout. Identity matching uses what Hyprland reports;
if make/model/serial are missing, connector and geometry are the available
checks, not proof it is the same physical panel.

**Automatic display restore** is opt-in. It saves the current layout and
subsequent confirmed changes, including mirrored and disabled outputs. Layouts
are matched to the complete set of connectors and reported make, model and
serial; outputs without those identity fields cannot be saved automatically.
At startup or after hotplug, Zenith looks for an exact match and restores it in
individually verified, watchdog-protected steps. Transient startup errors can be
retried, and hotplug events are queued while another restore is running. It stops if the topology,
identity, advertised mode, color format or geometry is unsafe. Some layouts
cannot be reached safely one display at a time; a failed restore may leave the
successfully applied steps in place. Your monitor configuration files are not
edited. Data is private in `~/.local/state/zenith/display-auto.json` (or under
`$XDG_STATE_HOME`). Turning automatic restore off stops future application, not
the current layout. A config reload can restore your personal rules. A new dock
topology is saved when you confirm a display change while automatic restore is
on; up to 32 matching layouts are retained.

**Mirroring & displays** can preview mirroring an active extended output onto
another, or disabling it, for up to 16 connected outputs. A mirror source with
dependent mirrors cannot be disabled; the remaining extended outputs must stay
connected, and the last active display cannot be disabled. The 20-second
Keep/Revert watchdog applies. Disabling or mirroring may move workspaces and
windows, which are not moved back automatically. **Enable** or **Stop mirroring**
can also preview restoring an output disabled or mirrored outside Zenith. Where
there is no Zenith recovery record, it proposes an advertised mode at the right
edge of the layout instead of guessing the previous settings. Keep confirms
that fallback; Revert restores the prior disabled or mirrored state.

Other previews reject mirrored layouts, fractional logical sizes and layouts
that overlap or disconnect outputs. Resolution and refresh previews require a
reported 8-bit format. Placement supports edge snapping, exact coordinates and
drag-to-suggest for up to 16 active outputs. External changes during a preview can prevent rollback;
if recovery fails, use Revert again or reload your Hyprland configuration.
All display changes and startup recovery still require live hardware testing.

### System gauges, Wi-Fi and terminal

Open the Island's System page (for example, select **Details** on the dashboard
system card) for circular CPU, RAM, storage-used and CPU-temperature gauges,
plus GPU gauges where sensors are available. Dashboard cards can also be
focused with Tab and opened with Enter or Space. Temperature arcs use a 0–100°C
visual scale, not a percentage of a hardware-specific maximum; unavailable
sensors show a dash. Storage measures the configured system storage path.

Selecting a saved Wi-Fi network first asks NetworkManager to use its stored
profile. A password prompt appears if NetworkManager reports missing credentials;
other connection failures are shown on the network row. A saved profile does
not necessarily contain a usable password, and enterprise authentication still
needs an appropriate external configuration. Zenith does not silently clear
stored secrets or change autoconnect after a failed password attempt.

Foot's default background is 78% opaque, so the surface behind it (wallpaper
when unobstructed) shows through; Hyprland applies its configured blur when
`hardware.blur` is enabled. Palette changes continue to update terminal colors
without overwriting the alpha setting. Restart the terminal/server after applying
the config. Opacity and blur may reduce text contrast or GPU performance.

### Notifications

Zenith uses Quickshell's freedesktop notification server and the existing Island,
not a second Drip daemon. Inspired by [Drip](https://github.com/jrnxf/drip), up
to three liquid-style popup cards grow from the Island and each other, then
pinch off; additional cards wait for a slot, subject to the history limit. The
small ring shows the native engine's remaining display time, displays a pause
mark while held, and drains before the card retracts into the stack. Click the
Island head or waiting badge to open notification history. Pointer input is
limited to the head, available cards and badge instead of the transparent
spaces around them. Applications
that replace a notification can update its card in place. Hovering,
Zenith's lock wrapper, or another Island surface can pause the stack. Tap the
waiting badge or press Super+Shift+N for the notification center. Settings
control DND, critical alerts, duration and history size. Standard alerts
suppressed by DND stay in history rather than replaying when DND is turned off.

History is stored under `$XDG_STATE_HOME/zenith/notifications.json` (normally
`~/.local/state/zenith/notifications.json`), limited to the configured count;
entries older than two days are discarded on reload. Restored entries are
passive: live application actions cannot survive a shell restart. Popup expiry
uses Zenith's configured durations, not an individual sender's requested timeout.
The countdown starts after the entrance and the return animation follows expiry.
Successful wallpaper changes are silent; failures remain reported by the picker
or wallpaper service.
Inline replies, markup and notification images are not advertised. Zenith's
lock integration covers its `scripts/lock.sh`, not arbitrary external lockers;
notification text in history is local data and should be treated as private.

After installing and restarting the session, test with:

```sh
notify-send -a "Zenith test" "Hello" "This should appear in the Island"
notify-send -u critical "Critical test" "Check the critical-alert setting"
```

Live presentation, actions, DND, lock/unlock, multi-monitor behavior and
coexistence with another notification server still need testing on a real
Hyprland desktop.

### Installer display

On an interactive UTF-8 terminal, the installer shows a Zenith pixel wordmark,
completed stages, the current stage and an activity spinner. Press **L** to show
or hide recent command output; captured installer output is saved to a private log under
`${XDG_STATE_HOME:-~/.local/state}/zenith/install-logs/` and its path is shown
when the installer exits (commands deliberately redirected to `/dev/null` remain
suppressed). Progress counts completed stages, not elapsed time.
A failure or interruption reports the log and any backup directory; it does not
roll back package or system changes automatically. Review warnings in the log.

Confirmation and the initial `sudo` password prompt happen before the full-screen
view. During that view the installer's sudo calls, and nested sudo calls resolved
through PATH, are noninteractive and cached authorization is refreshed. If that
authorization expires, those calls fail rather than hiding a password prompt.
For tools configured to bypass PATH or require interactive input, run `./install.sh --plain` for ordinary terminal output and
interactive prompts. `--yes` and non-terminal runs use plain output; limited
terminals also fall back to a simpler presentation. Do not share logs without
reviewing them for private information.

### Before installing

Run the installer as your desktop user, not root. It asks for confirmation
before making changes (`./install.sh --yes` opts in non-interactively). It uses
`sudo` to install packages, enable and start NetworkManager and Bluetooth, enable
SDDM, set `graphical.target`, and install the Zenith SDDM theme. It also tries
to enable power-profiles-daemon and unblock Bluetooth. The installer deploys
Hyprland and foot configuration, replaces Zenith's script/asset links, may add
a prompt to `.bashrc`, and updates `~/.face.icon`. It may bootstrap an AUR helper.
Review `install.sh` and back up your system before running it.

Before deployment, existing Hyprland, foot, Zenith, and fastfetch config, plus
`.bashrc`, `.face.icon`, the existing Zenith SDDM theme/config and shared assets,
are copied to a timestamped directory under
`${XDG_STATE_HOME:-~/.local/state}/zenith-backups/`. Existing symlinks are saved
as links, not copies of their targets. The backup also records the previous
default systemd target and service states. If key config directories are
symlinks, installation stops rather than modifying their targets. The installer
does not provide an automatic uninstall; its user configuration backups can be
restored selectively with the backup tool described below.

**Recovery:** Inspect the backup and current files first. Move current config
paths aside, then copy the appropriate saved paths from `backup/config/` and
`backup/home/` back to their original locations. With `sudo`, restore any saved
SDDM files from `backup/system/` to their original paths; if a file was absent
before installation, remove the newly installed file only after checking it.
Use the recorded service and default-target files to decide which `systemctl`
changes to reverse. Package and AUR installations are not rolled back by the
backup. Keep the checkout at its installed location: scripts and binaries are
referenced there, so moving or deleting it breaks the installation until you
rerun the installer from the new location.

### Backup and restore user settings

Use the selective backup tool as your desktop user:

```bash
./scripts/backup.sh create
./scripts/backup.sh list
./scripts/backup.sh preview SNAPSHOT-NAME
./scripts/backup.sh restore SNAPSHOT-NAME config/hypr
```

Snapshots contain existing Hyprland, foot, Zenith and fastfetch configuration,
plus selected Zenith state files (monitor rules, display presets, palette and
notification history). They are stored in a private directory under
`$XDG_STATE_HOME/zenith-backups/`; they can contain sensitive data. Stop programs
that may write these files before creating or restoring a snapshot: a running
shell or compositor can otherwise change files during the copy or overwrite a
restored setting. Snapshot creation is not an atomic snapshot of running apps.

Preview lists the available items and current destinations. Restore operates on
**one item at a time**, asks for confirmation, and refuses to replace an
existing destination by default. To replace one, add `--replace`: the current
item is moved intact to a uniquely named `.zenith-before-restore-*` directory
beside the destination before the saved copy is installed. Inspect and retain
that recovery directory until satisfied. `--yes` opts out of the prompt. Copies
are staged on the destination filesystem, but a crash between the two renames
can leave the destination absent; recover the previous item from the printed
sibling directory (look for `.zenith-before-restore-*` if output was lost). Symlinks are preserved as links, not followed; check their
targets before using them on another machine.

The tool also previews and restores the **config items** in installer backups;
it does not restore installer system files or home files. It does not restore
packages, services, SDDM, the Git checkout, files absent from a snapshot, or
remove newly created files. See the manual recovery instructions above for
those cases. Restart affected programs after restoring.

### Updating Zenith without reinstalling

From the installed Git checkout, run:

```bash
./scripts/update.sh --check           # fetch and show upstream changes
./scripts/update.sh --apply           # confirm, build, then fast-forward
```

The updater uses the current branch's configured upstream, refuses a dirty or
untracked working tree and refuses non-fast-forward history. `--check` only
fetches and previews. `--apply --yes` skips the interactive confirmation. A C
compiler and Cargo are needed for application; builds run from the exact fetched
commit in a temporary directory before the checkout is changed. Existing native
binaries and the old/new commit IDs are saved under
`$XDG_STATE_HOME/zenith-backups/` (normally `~/.local/state/zenith-backups/`).

The update replaces checkout files and the three Zenith binaries, **not** copied
Hyprland/foot configuration, the SDDM theme, system services, packages, personal
settings or monitor rules. Review release notes and manually deploy any copied
configuration changes you want; back up customizations first. Restart Zenith or
log back in to load new code. If publication stops after the checkout advances,
inspect the backup and run `./scripts/update.sh --rebuild` to rebuild the current
checkout without fetching its Git remote (Cargo may still download dependencies);
neither rebuilding nor the backup automatically rolls back a commit.
Individual binary replacements are atomic, but the checkout and all binaries
are not one atomic transaction. Do not run another Git operation in the same
checkout while an update is in progress.

### Development and verification

Rust 1.88 or newer is required. The committed `native/Cargo.lock` pins the
application's dependencies. From the repository root, run:

```bash
cargo build --locked --manifest-path native/Cargo.toml
cargo test --locked --manifest-path native/Cargo.toml
```

Run `bash tests/shell-tests.sh` for isolated helper tests and
`bash scripts/check.sh` for installed-system verification. The latter requires
the desktop commands and native binaries and returns nonzero if they are
missing. Full visual, compositor, hardware, SDDM and live suspend testing still
requires an actual supported Linux session.

Start Hyprland (or pick the session in SDDM). Wallpapers live in any of:
`<repo>/wallpapers`, `$XDG_DATA_HOME/zenith/wallpapers`, `~/Pictures/Wallpapers`,
`~/Pictures/wallpapers` and `~/Pictures`.

---

## 🖼️ Wallpaper picker

`SUPER + W` launches `picker/` through `zenith-ctl toggle picker` (`quickshell -p <repo>/picker`).
The picker is a pure QML port of the hyprquickpaper layouts: it reads the same
`palette.json` as the Island, renders thumbnails generated by the Rust `image` crate
(`zenith-native wallpaper thumbs`), and applies selections through
`zenith-native wallpaper set`, which updates the wallpaper daemon, Material palette,
Hyprland colours, foot/rofi consumers, launcher crops and the state file. Zenith
serializes mutations, stages and preflights all required outputs, and keeps a
durable undo journal before switching the renderer and publishing files. An
error triggers rollback; after an interruption the next mutation (or
`build/zenith-native wallpaper recover`) attempts recovery. If another program
has edited an affected file, recovery stops rather than overwriting that edit.
Keep the pending journal at `$XDG_STATE_HOME/zenith/pending-transaction` (or
`~/.local/state/zenith/pending-transaction`) until the conflict is resolved.

Each file replacement is atomic, but the compositor and independent files are
not a single atomic OS transaction: other applications can briefly observe a
mixture while publication or rollback runs. Recovery needs the previous
wallpaper file and a working compositor. On a first selection with no previously
recorded wallpaper, Zenith attempts to use the daemon's reported static image
when the affected outputs agree and no video renderer is running. Unknown, solid
colour, video, or inconsistent output states cannot be restored this way. Zenith
still records only one previous wallpaper, so it cannot reconstruct different
pre-existing wallpapers on multiple monitors. These limits are not a guarantee
of simultaneous changes or perfect rollback in every failure scenario.

Video wallpapers are routed to `mpvpaper` when installed.

The layout used to contain a mirrored reflection under each card. It was
built by a `Loader` that was handed an already-constructed `OpacityMask` as
`sourceComponent`, so it failed on every card and spammed
`Unable to assign OpacityMask… to QQmlComponent` while drawing nothing. The
dead chain is gone (the fade that did render is kept), which removed ~15
objects per card and cut the picker's startup CPU by about a fifth.

## 📊 Measured performance

The following are **historical measurements of the Rofi Super+A path**,
not measurements of the current changes. They came from `./scripts/bench.sh`
on a 2-core Celeron N4000
(1.1 GHz), 3.6 GB RAM, Intel UHD 600, 1366×768. Your machine will differ;
the point is that you can re-run it instead of trusting a table.

| Path | Median | Method |
| :--- | :--- | :--- |
| `zenith-ctl` dispatch | 0.9 ms | fork + exec + exit, 200 iterations |
| Rofi launcher (`SUPER + A`) | ~145 ms | exec → `openlayer` on the compositor event socket |
| Clipboard (`SUPER + V`) | ~125 ms | same, text history |
| Clipboard, first image entry | ~600 ms | one-off JPEG decode to build the thumbnail |
| Wallpaper picker (`SUPER + W`) | ~450 ms | standalone Quickshell cold start |

The old measurement ends at the compositor layer-map event, not physical
keypress or first displayed frame. Rofi accounts for almost all of that former
launcher figure: parsing `launcher.rasi` alone was ~29 ms on the test machine.
The benchmark dispatches `zenith-ctl toggle launcher`; it does not measure a
physical keypress or first displayed frame. Current launcher latency and picker
performance have not been measured. The picker's floor is Quickshell
itself — an empty Quickshell configuration that maps one blank layer surface
already costs ~300 ms here.

Idle, with no animated terminal open, the rice stack costs roughly **2.3 % of
one CPU** (`quickshell` ~1.2 %, `Hyprland` ~1.1 %) and about **70 MB PSS** for
the shell and **31 MB** for the compositor. There is no "zero overhead": the
compositor still composites, and Quickshell wakes for its timers. What matters
is that nothing polls at 60 Hz or spawns a process on a short loop.

Two things that *look* like rice bloat but are not: an animated TUI (an editor,
a chat client, an agent) in a terminal keeps the compositor at 60 fps and will
dominate any idle reading — freeze it before measuring. And the shell's PSS
grows over a long session as image textures accumulate (≈70 MB after a reload
vs ≈110 MB after a full day of wallpaper and clipboard browsing), which is a
cache, not a leak: a shell restart returns it to the floor.

Thumbnail caches are persistent rather than per-login
(`~/.cache/zenith/clipboard-thumbs` for the rofi dropdown,
`~/.cache/zenith/clipboard-previews` for the Island page), so a large clipboard
history is decoded once instead of on every open. The rofi path caps that work
at the newest 24 images; the Island page prunes its cache to 200 files.