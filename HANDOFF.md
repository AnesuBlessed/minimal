# Agent handoff — 2026-12-03

This file is for the next agent working on this checkout. Longer development
notes and the live-desktop checklist are in `docs/DEVELOPMENT.md`; the
contributor workflow is in `CONTRIBUTING.md`. It records what was
changed, what must not come back, and what is still unfinished. Read it before
touching the Island or the clipboard.

## Hard constraints (user directives)

- **No Island clipboard.** Clipboard history is the standalone Rofi dropdown
  bound to `Super + V` (`zenith-ctl toggle clipboard` → `rofi -show clipboard`
  with `rofi/clipboard.rasi`). Do not add a clipboard page, service, IPC target
  or config block back to the Island.
- **No Island wallpaper / personal-image page.** Wallpapers are chosen only in
  the standalone Quickshell picker bound to `Super + W`
  (`zenith-ctl toggle picker`, config in `picker/`). Do not add a wallpaper
  grid, "Personal image" chooser, `identity-image` page or `IdentityService`
  back to the Island.
- **Zero Python in runtime.** Python is allowed only under `tools/` for
  developer tests. `scripts/check.sh` enforces this.
- **Do not replace the Rofi launcher** with a resident launcher. The user
  explicitly rejected that plan.
- Visual language: subtle rounded rectangles (not everything a pill),
  palette-driven colours, Noto Sans + JetBrainsMono Nerd Font.

If you find yourself reintroducing any of the removed features, stop: they were
deliberately erased, not lost.

## Commits that did the work

| Commit | What it does |
| --- | --- |
| `1bd1a8d` | Registers the new display controls in `panels/qmldir`; fixes invalid `Flow.implicitHeight` and `Keys.onHomePressed`/`onEndPressed` handlers that stopped the shell from loading. |
| `9afece6` | Deletes the Island clipboard view (`ClipboardPage`, `ClipboardService`, `clipboardctl.sh`, IPC target, config, page sizing) and binds each loaded page's own `visible` to its open state. |
| `9b1f78b` | Erases the in-Island personal-image wallpaper page (`WallpaperPage`, `WallpaperCard`, `IdentityService`, `PersonalLogo`, unused `ZenithMark`), the `identity-image` page/loader/IPC/warm slot, the System-page personal-image card, the Gallery density setting, and `galleryColumns`/`brandMarkSource` plumbing. |

All three are pushed to `origin/main`. Verified absent from `origin/main`:
`panels/WallpaperPage.qml`, `panels/WallpaperCard.qml`,
`panels/ClipboardPage.qml`, `services/ClipboardService.qml`,
`services/IdentityService.qml`, `components/PersonalLogo.qml`,
`components/ZenithMark.qml`, `scripts/clipboardctl.sh`.

## Non-obvious fixes worth keeping

- **`panels/qmldir` registration is load-critical.** A QML file that is not
  registered is "not a type" and takes the whole shell down. Both
  `DisplayAutoControl` and `DisplaySpecialControl` were missing.
- **`Flow.implicitHeight` is read-only** (it is a `Positioner`). Use
  `Layout.preferredHeight: childrenRect.height` instead.
- **`Keys` has no `onHomePressed`/`onEndPressed`.** Handle `Qt.Key_Home` /
  `Qt.Key_End` inside `Keys.onPressed`.
- **`Loader.visible` does not change the loaded item's `visible`.** Pages that
  refresh in `onVisibleChanged` (session reset/focus, notification mark-read,
  control-centre cleanup) only ran it on first build. `island/IslandExpanded.qml`
  now does `onLoaded: item.visible = Qt.binding(() => root.<openProp>)` for
  every page loader. Keep that pattern when adding a page.
- **Quickshell 0.3.2 does not hot-reload QML.** Restart it:
  `kill $(pgrep -x quickshell)` then, from the checkout,
  `setsid quickshell -p "$PWD" >"${XDG_RUNTIME_DIR:-/tmp}/zenith-shell.log" 2>&1 < /dev/null &`.
  Editing a live shell can leave a half-applied tree and a distorted Island;
  restart after edits.
- **Settings is pre-warmed and resident.** `IslandExpanded` marks `settings`
  warm at startup and the 60 s eviction timer keeps it. The Settings page
  builds all ten sections at once, so a cold open used to show the async
  Loader's "Loading…" placeholder. Pre-warming removes that delay; the cost is
  about 45 MB PSS on this machine (fresh shell ~133 MB → ~178 MB). If memory
  becomes a problem, lazy-load sections instead of dropping the pre-warm, and
  guard the `displayControl` reference in the display-preview banner.

## Verification done on this machine

- `bash tests/shell-tests.sh` — shell/update/backup/lock/bench/display tests pass.
- `./scripts/check.sh` — verification PASSED, zero Python in runtime.
- `gcc -Wall -Wextra -Werror -fsyntax-only` on the C helpers; `cargo test
  --locked` on the Rust engine.
- Shell restarted clean: 0 "Failed to load" / "Unexpected token" entries in
  `log.qslog`, `zenith:island:glass` layer present.
- Island pages opened and screenshotted with live data: weather, calendar,
  media, system, battery, settings/displays, control centre, notifications,
  session, capture.
- Rofi clipboard (`Super + V`) still opens with history; standalone picker
  (`Super + W`) untouched.
- Notification countdown ring shrinks and expires; hold (`zenith-notifyctl
  hold`) keeps a card past its timeout; release lets it expire.
- Session Restart confirmation is fully opaque (no "Session" bleed-through).

## Known issues / next steps

1. **Quickshell was built against Qt 6.12.0, system is 6.12.1.** The package
   warns it may crash until rebuilt. A rebuild is in progress/required; do not
   trust long-running stability until `pacman -Q quickshell` is reinstalled from
   a fresh build against 6.12.1.
2. **The PySide6 QML tests run in CI** (`tests/qml-tests.sh`, with the GL/EGL
   libraries installed). Locally they need `pip install PySide6-Essentials`;
   the runtime does not need it. Either install PySide6
   for the test or run the QML checks through `qmllint` instead.
3. **Performance numbers are historical.** `docs/DEVELOPMENT.md` quotes ~145 ms launcher,
   ~125 ms clipboard, ~450 ms picker and ~70 MB shell PSS from earlier runs.
   Re-measure with `RUNS=5 IDLE=20 ./scripts/bench.sh` before claiming any
   number. On this Celeron N4000 the shell settled around 130–160 MB PSS at
   idle, rising toward ~190 MB after cycling every page; the 60 s warm-page
   eviction timer does not return it fully to baseline.
4. GitHub's language breakdown will show Python (from `tools/`) and
   JavaScript (QML expressions plus `island/IslandGeometry.js` and
   `panels/DisplayModel.js`). That is expected; it is not a runtime Python
   dependency.
5. Temporary test aids (`wtype`, temporary sudoers drop-ins) were removed.
   `wtype` may still be installed; it is only needed for keyboard-driven live
   tests.

## Where things live now

- Clipboard UI: `rofi/clipboard.rasi`, `native/zenith-ctl.c` (`clipboard`
  target), `native/src` (`clipboard-mode`), `scripts/clipboard-mode.sh`.
- Wallpaper UI: `picker/`, `native/src` (`picker` / wallpaper commands),
  `services/WallpaperService.qml` (palette + picker preferences).
- Island pages: `island/IslandExpanded.qml` (loaders), `panels/` (page
  components), `core/ShellActions.qml` (IPC).

## Terminal fetch and prompt

- `fastfetch/config.jsonc` invokes `scripts/zenith-fastfetch.sh` through the existing `~/.config/zenith/scripts` link. In local Foot sessions, the renderer uses SIXEL to display the original HyDE Ryuzaki PNG (`assets/hyde/README.md`) as a real image next to the boxes, or above them in narrow windows. This requires `magick`, `img2sixel` (Arch package `libsixel`) and terminal pixel geometry; the installer includes these dependencies. Run `sudo pacman -S --needed libsixel imagemagick` after updating an existing install. Restart Foot, then run `fastfetch`. SIXEL supports a limited palette and binary transparency, so it may differ subtly from the original PNG. If terminal detection, geometry, conversion or available screen height is insufficient (the image shrinks in shorter windows), or for SSH, multiplexers, redirected output, `NO_COLOR` or dumb terminals, it falls back to the existing terminal-cell artwork. Nerd Font glyphs and UTF-8 are recommended; system information is sanitized for alignment and control-sequence safety.
- The renderer reads `~/.local/state/zenith/palette.json` (or `$XDG_STATE_HOME`) on each run. Normal bars use the wallpaper accent, memory/root-disk usage at 80%+ uses the palette warning and 95%+ uses the palette error; values and percentages are displayed as well. Root disk usage accepts Fastfetch's direct `used` value or derives it from valid `total` and `free` fields in newer versions. Missing data is marked unavailable; root disk only. Resizing or changing wallpapers requires running `fastfetch` again. `NO_COLOR=1` suppresses Zenith's escape colours.
- `scripts/prompt.sh` and `scripts/prompt.fish` provide the connected two-line **Bash** and **Fish** prompts. Both follow the wallpaper accent, turn the arrow red after a failed command, escape unusual directory names and honor `NO_COLOR`; Bash preserves existing `PROMPT_COMMAND` hooks. Neither runs Fastfetch automatically; no Zsh prompt is installed.
- The installer links the Fish prompt only when there is no `config.fish`, `conf.d`, or existing prompt function and no symlinked Fish/functions directory. Otherwise it preserves the setup and warns. The updater does not change Fish configuration. To opt in with an existing setup, back up and inspect your Fish configuration and prompt plugins first; then add `source ~/.config/zenith/scripts/prompt.fish` **at the end** of `~/.config/fish/config.fish` (substitute your `$XDG_CONFIG_HOME` paths if set) and start a new Fish session. This intentionally replaces any previously defined Fish prompt, but does not remove its files; a plugin that redefines the prompt later may still win. Remove that line to undo. For a fresh automatic install, remove the managed `functions/fish_prompt.fish` symlink to undo.
- On reinstall, the installer backs up configuration and automatically replaces only exact, unmodified historical Zenith Fastfetch configs (listed in `fastfetch/legacy/`) in either the Zenith or standard Fastfetch directory. It preserves customized or unknown configs, `config.json`, and symlinks; the installer warns if manual action is needed. The updater still does not overwrite copied configuration. To opt in manually, first back up and inspect the active Fastfetch config (normally `$XDG_CONFIG_HOME/fastfetch/config.jsonc`, or `~/.config/fastfetch/config.jsonc`); check any symlink target and other config files before replacing it with this checkout's `fastfetch/config.jsonc`. Ensure `~/.config/zenith/scripts` points to this checkout's `scripts` and the existing `.bashrc` sources its `prompt.sh`; start a new Bash session and run `fastfetch`. Custom Fastfetch invocation flags or alternate config paths can also override the installed config.
- `bash scripts/test.sh terminal` covers mock data, bar thresholds, colours, narrow output, installation safety, preserved prompt hooks and unusual paths; it runs interactive Fish tests when Fish is installed. Also tested the actual nested configuration with Fastfetch 2.40 in a sandbox; final appearance, live palette changes, terminal/font widths and detection should still be checked on the user's desktop.

## Dark application preference

- Compatible applications are requested to stay dark **even when Zenith's own Appearance mode is Light**. At shell startup `scripts/app-theme.sh apply` sets `org.gnome.desktop.interface` `color-scheme` to `prefer-dark` and `gtk-theme` to `Adwaita-dark`. This is a preference, not an enforceable contract: browser pages, apps with their own theme, sandboxed apps, GTK2/Qt apps and portal backends may ignore it. Zenith's own Island, picker, compositor and lock/greeter continue to follow Zenith Appearance. Foot and the Rofi launcher/clipboard use the dark palette while this preference is enabled. Wallpaper accents are still used.
- `qt5ct`, `qt6ct`, `gnome-themes-extra`, and `dconf` are included in new installs. `hypr/hardware.lua` supplies `QT_QPA_PLATFORMTHEME=qt5ct` only if the user has not explicitly set a platform theme and app dark mode is enabled. The qt6ct plugin supports that alias. The startup helper creates Qt5/Qt6 Fusion dark configs **only if absent** and if their packaged darker schemes exist; it never replaces an existing Qt configuration. The plugin, portal and actual application support must be verified live; existing Qt settings or custom app themes may take precedence.
- The helper saves previous effective GSettings values privately under `$XDG_STATE_HOME/zenith/app-theme/`. `scripts/app-theme.sh disable` stops reapplication and restores a value only if it still matches the one Zenith set; external changes are left intact. Unchanged Qt files created by Zenith are removed; modified files are preserved. Restart the session to change Qt environment variables, and regenerate the wallpaper palette (or log back in) for Foot/Rofi. `scripts/app-theme.sh enable` enables and reapplies; `status` reports the marker. Changing settings or restarting the shell concurrently with another settings tool is not an atomic cross-application transaction.
- Existing installs: the updater builds binaries but does not replace copied Hyprland config or install new packages. Review changes and back up personal configs before deploying `hypr/hardware.lua`; install the new packages explicitly if wanted. Start a new session. The updated Quickshell code invokes the GTK/portal preference on startup even without replacing the Hyprland file. Check Thunar, Firefox's system theme, app dialogs, Qt5/Qt6 apps, VSCodium and portal dark preference on real hardware; confirm the user's own themes, accessibility, startup, exit and restoration. Some apps require restart or manual theme settings.
- `bash tests/app-theme-tests.sh` uses isolated mocked GSettings and Qt data; Rust tests exercise app palette selection. There was no live desktop testing in the development sandbox.

## Review pass (December 2026)

A repository review's findings were fixed in one pass. Tested with
`./scripts/test.sh` and CI, not on a live desktop yet:

- **Settings safety:** `core/SettingsStore.qml` no longer overwrites an
  unreadable `settings.json`. It copies it to `settings.json.unreadable-<time>`
  first and blocks saves until the copy succeeds. Writes are debounced (250 ms)
  and the watcher's echo of Zenith's own writes is ignored.
  `WallpaperService.beginOperation` flushes pending writes before the native
  helper reads the file.
- **Installer:** preflight package resolution (`rofi-wayland|rofi`
  alternatives, missing packages fall back to the AUR), a single `pacman -Syu`
  transaction with a per-package fallback, conflicting packages removed only
  with consent, and a display manager replaced only with consent
  (`--replace-display-manager`). NetworkManager is not enabled next to
  systemd-networkd or iwd. A repository `paru`/`yay` is preferred to building
  yay, AUR installs no longer stop at review prompts, the repair pass installs
  AUR packages with the AUR helper, and the closing message shows how to
  restore from the install backup. Helpers are tested in
  `tests/installer-tests.sh`.
- **Native:** `zenith-native` finds the checkout from its own path (no stale
  compile-time path after `update.sh`). Writes are durable and atomic with
  unique temporary names. `exists()` searches PATH. `home()` falls back to
  passwd. ffmpeg runs with `-nostdin` and a 20 s timeout. The notification
  daemon serves every queued client per tick, acknowledges `quit`, survives
  snapshot write errors, takes a lock against concurrent starts, and exits when
  reparented to a subreaper. Lock and launcher crops honour monitor rotation
  and scale. Clipboard wipes prune thumbnails, and hex decoding no longer
  panics on non-ASCII input.
- **C helpers:** `zenith-notifyctl` allows only known commands and reads
  fragmented replies up to 1 MB. `zenith-ctl` uses a private runtime directory,
  `O_NOFOLLOW` pid files and a process start-time check, and finds the checkout
  from `/proc/self/exe`.
- **Tests and CI:** `scripts/test.sh` is the single entry point; suites report
  file, line and section on failure and print `SKIP:` instead of silently
  passing. CI runs it strictly with shellcheck, Lua, Node and PySide6, plus
  `cargo fmt` and clippy, with `contents: read` permissions.
  `scripts/check.sh --source` checks only the repository.
- **Wallpapers:** only `wallpapers/Monochrome-Minimal/minimal_squares.png`
  remains bundled.

## Idle dimming and Island presentation

- Zenith-managed idle policies use `idlectl.sh dim`/`restore` to mark the expected automatic brightness change. The brightness OSD ignores one matching, recent idle change; manual changes to a different level still appear. On shell startup, migration updates the exact older generated dim/restore pair in managed policies. Custom idle scripts need their own integration; if the runtime marker is unavailable, the OSD may still appear.
- Zenith's Hypridle defaults and generated policies set `inhibit_sleep = 3`: Hypridle 0.1.6+ can wait for the compositor's lock notification before releasing its sleep inhibitor, even though the locker is invoked through `lock.sh`. The lock wrapper starts avatar and SDDM status refreshes asynchronously rather than delaying Hyprlock. On shell startup, migration adds the setting only to recognized Zenith configs with the original lock/sleep commands and no explicit inhibitor choice; personal, modified-command and symlinked policies are left alone. Migration restarts Hypridle when it changes a file. Hyprland must support lock notifications, Hyprlock must start successfully, and logind's delay inhibitor has a finite timeout, so this is not a guarantee against every failure. Verify actual idle, suspend and wake behavior on the target hardware.
- The V2 lock layout uses compact weather, a readable clock card, a refined login panel and reduced-motion-aware power hover feedback. `lock.sh` recognizes an unmodified installed V1 layout (excluding its palette block) and builds a private V2 config at lock time, preserving that palette and leaving the installed file untouched. Modified, symlinked or unrecognized configs remain user-controlled. The wallpaper transaction generates a clearer, lighter lock background once per wallpaper change; the SDDM greeter uses the same image. Reapply the wallpaper or restart the session after updating to regenerate the background. Geometry, migration and reduced-motion paths have automated tests; verify appearance and power hitboxes on a real Hyprland session.
- Notification drips retain the resting Island contents in their head instead of an empty bar. The head opens notification history; card actions and the liquid animation are unchanged.
- The standalone Rofi clipboard uses a top-right anchor and `x-offset: -32px`. Rofi's Wayland implementation treats horizontal offsets as screen coordinates (or negates them for the right layer-shell margin), so a positive value clips the panel off the right edge. Shell tests guard the theme and model common screen widths; real output selection, scaling and placement still require compositor testing.
- The Island uses its original resting workspace reservation again. The hover view can overlay application controls, rather than reserving its full height at rest; the rest/hover height adjustments affect their respective reservations as before. Expanded and transient views remain overlays, and auto-hide still releases the reservation while hidden. Check multi-monitor, fractional scaling, auto-hide and fullscreen on a real compositor.
- The current standalone picker and native wallpaper success path do not explicitly send a success notification. If a success notification still appears on an installed system, capture its exact text, sender and screenshot before filtering it; third-party notifications and wallpaper errors should not be suppressed indiscriminately.

## Account picture

- Settings → Account → Change picture opens the `zenity` image chooser. `scripts/avatarctl.sh` validates and centre-crops the selected image using ImageMagick, then saves `avatar.png` in `$XDG_CONFIG_HOME/zenith` (default `~/.config/zenith`). Cancel and decode failures preserve the old picture. The override survives wallpaper changes.
- Copies are published to `$XDG_CACHE_HOME/zenith/avatar.png` for Hyprlock, `/var/lib/zenith/avatar.png` for the Zenith SDDM theme, and `~/.face.icon` for applications that use it. SDDM uses one shared Zenith image, not a per-user image. Unsafe or unwritable destinations are not followed and are reported in Settings; no root prompt or AccountsService mutation is used. Restarting the chooser after installing dependencies may be needed on older installations. `scripts/update.sh` deliberately does not install packages: install `zenity` and `imagemagick` separately if absent, then restart Zenith/Quickshell.
- The helper serializes publication with the wallpaper mutation lock and refuses to publish while wallpaper recovery is pending. `bash scripts/test.sh avatar` tests cancellation, invalid input, partial failures, symlinks and recovery. Desktop file-chooser focus, preview, Hyprlock and SDDM presentation require a real session check.

## Island layout and wallpaper library

- The Island settings audit removed three permanently hidden, duplicate content/spacing cards and dead derived flags. The working content editor, saved preferences, pages, notification behavior, and standalone wallpaper/clipboard workflows remain. Labels distinguish size, content and placement without treating the Island as a generic pill.
- Resting icons use measured glyph dimensions and the full resting cluster fits both available width and height. Hover items use measured status, clock and workspace sizes; the cluster scales down when it cannot fit and its surface is bounded by the screen width, including attached shoulders. Expanded navigation icons and insight tabs also fit their boxes. Font rendering, full live resize, hover interaction and all monitor geometries still need desktop testing.
- Install and shell startup run `scripts/wallpaper-library.sh` to create `~/Pictures/Wallpapers` if absent, without replacing an existing file or symlink. Existing installs get it after updating and restarting Zenith. The standalone Super+W picker refreshes its discovered list on opening. The native backend already scans this exact location; this does not add a wallpaper page to the Island. `bash scripts/test.sh wallpaper-library` covers creation, repeat runs, linked Pictures folders and conflicts.
