# Agent handoff — 2026-12-03

This file is for the next agent working on this checkout. It records what was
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
  `kill $(pgrep -x quickshell)` then
  `setsid quickshell -p /home/anesu/zenith >/tmp/opencode/shell.log 2>&1 < /dev/null &`.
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
2. **`tools/qml-island-tests.py` needs PySide6**, which is not installed here.
   It is a dev-only test; the runtime does not need it. Either install PySide6
   for the test or run the QML checks through `qmllint` instead.
3. **Performance numbers are historical.** README quotes ~145 ms launcher,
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

- `fastfetch/config.jsonc` invokes `scripts/zenith-fastfetch.sh` through the existing `~/.config/zenith/scripts` link. It uses a separate `fastfetch/data.jsonc` to ask Fastfetch for real JSON data; `jq` renders the atmospheric Z and boxed information. Narrow terminals stack the logo above the boxes. Nerd Font glyphs and UTF-8 are recommended; external system information is restricted to printable ASCII to keep box alignment and block terminal controls. The braille dots above the logo spell RISE.
- The renderer reads `~/.local/state/zenith/palette.json` (or `$XDG_STATE_HOME`) on each run. Normal bars use the wallpaper accent, memory/root-disk usage at 80%+ uses the palette warning and 95%+ uses the palette error; values and percentages are displayed as well. Missing data is marked unavailable; root disk only. Resizing or changing wallpapers requires running `fastfetch` again. `NO_COLOR=1` suppresses Zenith's escape colours.
- `scripts/prompt.sh` is a two-line interactive **Bash** prompt. It follows the wallpaper accent, uses red after a failed command, preserves existing `PROMPT_COMMAND` hooks, and escapes unusual directory names. It does not install a Zsh/Fish prompt or run Fastfetch automatically.
- Existing installations: the updater deliberately does not overwrite copied user configuration. Back up and review `~/.config/zenith/fastfetch/config.jsonc`, then copy `fastfetch/config.jsonc` there if you want this design and your `~/.config/fastfetch` points to the Zenith-managed directory. Do not replace a custom Fastfetch configuration/symlink without consent. Ensure `~/.config/zenith/scripts` points to this checkout's `scripts` and the existing `.bashrc` sources its `prompt.sh`; start a new Bash session. The installer backs up configuration, installs a Zenith config only if absent, and leaves existing Fastfetch configurations and symlinks alone.
- `bash tests/terminal-tests.sh` covers mock data, bar thresholds, colours, narrow output, preserved prompt hooks and unusual paths. Also tested the actual nested configuration with Fastfetch 2.40 in a sandbox; final appearance, live palette changes, terminal/font widths and detection should still be checked on the user's desktop.

## Dark application preference

- Compatible applications are requested to stay dark **even when Zenith's own Appearance mode is Light**. At shell startup `scripts/app-theme.sh apply` sets `org.gnome.desktop.interface` `color-scheme` to `prefer-dark` and `gtk-theme` to `Adwaita-dark`. This is a preference, not an enforceable contract: browser pages, apps with their own theme, sandboxed apps, GTK2/Qt apps and portal backends may ignore it. Zenith's own Island, picker, compositor and lock/greeter continue to follow Zenith Appearance. Foot and the Rofi launcher/clipboard use the dark palette while this preference is enabled. Wallpaper accents are still used.
- `qt5ct`, `qt6ct`, `gnome-themes-extra`, and `dconf` are included in new installs. `hypr/hardware.lua` supplies `QT_QPA_PLATFORMTHEME=qt5ct` only if the user has not explicitly set a platform theme and app dark mode is enabled. The qt6ct plugin supports that alias. The startup helper creates Qt5/Qt6 Fusion dark configs **only if absent** and if their packaged darker schemes exist; it never replaces an existing Qt configuration. The plugin, portal and actual application support must be verified live; existing Qt settings or custom app themes may take precedence.
- The helper saves previous effective GSettings values privately under `$XDG_STATE_HOME/zenith/app-theme/`. `scripts/app-theme.sh disable` stops reapplication and restores a value only if it still matches the one Zenith set; external changes are left intact. Unchanged Qt files created by Zenith are removed; modified files are preserved. Restart the session to change Qt environment variables, and regenerate the wallpaper palette (or log back in) for Foot/Rofi. `scripts/app-theme.sh enable` enables and reapplies; `status` reports the marker. Changing settings or restarting the shell concurrently with another settings tool is not an atomic cross-application transaction.
- Existing installs: the updater builds binaries but does not replace copied Hyprland config or install new packages. Review changes and back up personal configs before deploying `hypr/hardware.lua`; install the new packages explicitly if wanted. Start a new session. The updated Quickshell code invokes the GTK/portal preference on startup even without replacing the Hyprland file. Check Thunar, Firefox's system theme, app dialogs, Qt5/Qt6 apps, VSCodium and portal dark preference on real hardware; confirm the user's own themes, accessibility, startup, exit and restoration. Some apps require restart or manual theme settings.
- `bash tests/app-theme-tests.sh` uses isolated mocked GSettings and Qt data; Rust tests exercise app palette selection. There was no live desktop testing in the development sandbox.
