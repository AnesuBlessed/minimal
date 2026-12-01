# Project Zenith — Architecture & Build Plan

Zenith is a Hyprland desktop built from five layers:

1. **Hyprland Lua modules** (`hypr/`) — compositor rules, keybinds, autostart.
2. **Quickshell island** (`shell.qml`, `island/`, `panels/`, `components/`) — QML UI.
3. **Native engine** (`native/`) — Rust owns wallpapers, palettes, thumbnails,
   clipboard scripting and the notification presentation stack; C dispatches
   rofi/picker by PID and forwards notification commands over a Unix socket.
4. **Standalone picker** (`picker/`) — hyprquickpaper layouts ported to QML and
   the Zenith palette; no Python, no web runtime.
5. **Shell helpers** (`scripts/`) — narrow, testable glue for capture, idle,
   session, clipboard, shortcuts and theme exports.

## Wallpaper transaction

`zenith-native wallpaper set <path>` canonicalises the path and performs one
transaction:

- images → `swww img`; videos → `mpvpaper` (requires the optional package);
- a still frame is extracted for hyprlock and launcher crops;
- the seed is extracted from the image and `palette.json` is written with both
  `dark` and `light` token sets;
- Hyprland `colors.lua`, foot colours and the rofi override are regenerated;
- the state files (`current_wallpaper`, `current_wallpaper_image`) are written;
- Hyprland is reloaded and a notification is sent.

The command prints `STATE=`, `COMMITTED=` and `PALETTE=` lines. QML only
treats the selection as committed when those lines report success.

## Notification presentation

Quickshell still owns the freedesktop D-Bus `NotificationServer`, history,
actions and DND. Presentation is native: `NotificationBridge.qml` forwards the
active popup entries through `zenith-notifyctl` (C) to `zenith-native notify
daemon` (Rust). The Rust engine keeps a bounded, spring-animated stack with
hover freezing and timeout expiry, and publishes an atomic JSON snapshot.
`island/NotifyStack.qml` renders that snapshot on the existing island surface;
the old single-card `IslandNotification.qml` is gone.

## Lock and greeter presentation

`hyprlock.conf` renders the lock screen; `sddm/silent/Main.qml` (installed as
`/usr/share/sddm/themes/zenith`, Theme-Id `zenith`) renders the boot greeter.
The greeter is the vendored SilentSDDM engine on Qt 6, themed by
`configs/zenith.conf`: Noto Sans throughout, the shipped `rei.mp4` clip as its
background, and the engine's own avatar, password, session and power controls.
`components/MenuArea.qml` imports `QtQuick.VirtualKeyboard.Settings`
unconditionally, so `qt6-virtualkeyboard` (plus its `hunspell` runtime
dependency) is a hard requirement — without the QML module SDDM cannot build
the theme and silently falls back to the embedded greeter. The generated
`/etc/sddm.conf.d/zenith-theme.conf` also sets `InputMethod=qtvirtualkeyboard`
and `GreeterEnvironment=QML2_IMPORT_PATH=/usr/share/sddm/themes/zenith/components/,QT_IM_MODULE=qtvirtualkeyboard`:
the engine resolves its keyboard style from `components/`, which is not on the
greeter's default QML import path.

The *lock* screen is the wallpaper renderer. The native wallpaper transaction
writes the processed background and avatar to `$HOME/.cache/zenith` and mirrors
them into `/var/lib/zenith`, where the SDDM user can read them. The background
is the current wallpaper: cover-cropped to the monitor, blurred (3x downscale +
gaussian radius 14/3, then upscaled), multiplied by `0.66, 0.66, 0.70`, and
vignetted from 1.0 at the centre to 0.60 at the corners. Everything is baked
into the PNG, so hyprlock uses `blur_passes = 0`; a second blur pass stacked on
an already blurred image and collapsed the wallpaper to near-black.
Palette tokens are written to the same shared directory as a small QML object,
and `scripts/lock-status.sh snapshot` publishes the status strings the lock
screen displays.

The greeter layout is the SilentSDDM engine itself — centered glass login
card, avatar, user/password pill, bottom session and power popups — vendored
under `sddm/silent` and retargeted to Zenith's palette and Noto Sans. Its
background is the bundled `rei.mp4` loop (with `rei.png` as the poster), not
the current wallpaper; `libx264`/`qt6-multimedia-ffmpeg` decode it.

The hyprlock renderer is launched by `scripts/lock.sh`, which takes an atomic
`flock` guard, refreshes the same status snapshot, and starts `hyprlock`
without inheriting the guard descriptor. The layout is palette-driven: a
two-tone clock, date, circular avatar, greeting, password pill, a weather
cluster, Bluetooth/Wi-Fi chips and a four-button power tab. Weather widgets
share one Open-Meteo snapshot (wttr.in is the fallback) so icon, temperature,
condition and hi/lo cannot disagree. The avatar is a square centre-crop of the
wallpaper, with an optional override at `~/.config/zenith/avatar.png` honoured
by both the native transaction and `lock-avatar.sh`. Text is Noto Sans with
JetBrainsMono Nerd Font glyphs; every glyph is padded inside Pango markup
because Hyprgraphics sizes its texture to Pango's logical advance, which is
narrower than Nerd Font ink and would otherwise crop the glyph's right edge.

hyprlock 0.9.7 has no `onhover` colour, so the power tab uses
`scripts/lock-hover.sh`: it maps `hyprctl cursorpos` onto the four icon
hitboxes, writes the active index under `$XDG_RUNTIME_DIR`, and the labels poll
it every 150ms through `lock-status.sh power <n>`. The hovered glyph gets the
palette's `warning` tone and a 2px lift (`primary` is too close to `onSurface`
in the monochrome scheme to read as a highlight). `hide_cursor = false` keeps
the pointer visible, otherwise the highlight exists but cannot be aimed. The
watcher exits when hyprlock does, and `lock.sh` also kills it by PID on unlock.
The Bluetooth/Wi-Fi chips use JetBrainsMono for the label as well as the glyph,
so a 12-character SSID has a fixed 139px width inside a 160px pill.

## Picker

`SUPER + W` → `zenith-ctl toggle picker` → `quickshell -p <root>/picker`.
`picker/shell.qml` reads `picker/config.json` and loads the selected layout on
every monitor. Layouts call `Zn.generateThumbs()` and then
`Zn.apply(path)`; the latter uses `Quickshell.execDetached` so the wallpaper
transaction survives the picker closing.

Native thumbnails and the flat symlink index live under
`$XDG_CACHE_HOME/zenith/{thumbs,picker}`. The index exists because bundled
wallpapers are grouped in subdirectories and QML's `FolderListModel` does not
recurse. `wallpaper ensure` warms the cache at login.

## Settings and palette contracts

- `$XDG_CONFIG_HOME/zenith/settings.json` is a flat map of sections
  (`appearance`, `island`, `wallpaper`, `shortcuts`, `idle`, …).
- `$XDG_STATE_HOME/zenith/palette.json` has `mode`, `seed`, `scheme`,
  `dark` and `light`; each mode contains the 16 Zenith tokens.
- Missing files fall back to built-in default palettes in `core/Theme.qml`
  and default values in `core/Config.qml`.

## Build and verify

```bash
./install.sh          # packages, C + Rust builds, deploy, verify
./scripts/check.sh    # zero-Python, Lua, sources, tools, artefacts
```

`install.sh` requires an Arch-family host and a normal desktop user (not root).
The native build needs `gcc`, `rust`/`cargo` and the `image` crate's system-free
codecs; `jq`/ImageMagick are only needed by shell export helpers.
