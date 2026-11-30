# 🌌 Project Zenith

> **The Zero-Bloat, Event-Driven, Hardware-Aware Hyprland Desktop Environment**
> Quickshell Dynamic Island · native Rust wallpaper/theme/notification engine · C fast-path dispatchers · standalone QML wallpaper picker · Zero Python.

---

## ⚡ Core Philosophy

1. **One implementation per action.** Wallpaper changes, palette generation, launcher crops and theme consumers are owned by `zenith-native` (Rust). QML never shells out to ad-hoc helpers for theming.
2. **Sub-millisecond hot paths.** `zenith-ctl` (C) toggles rofi and the picker by PID, without bash/pgrep cascades.
3. **True zero idle overhead.** Quickshell only redraws on events; `foot --server` keeps terminals cheap.
4. **Universal portability.** Arch Linux, EndeavourOS, CachyOS, Manjaro, Garuda, ArcoLinux.
5. **Strict Zero-Python standard.** Compiled C + Rust + POSIX shell + QML only.
6. **One lock-screen contract.** hyprlock and the SDDM greeter consume the same generated background, palette, avatar and status snapshot; SDDM runs as a Qt6 theme with the real greeter proxy API and a Silent-inspired card rendered in Noto Sans.

---

## ⌨️ Keybindings (defaults)

| Keys | Action |
| :--- | :--- |
| `SUPER + T` | Terminal (`foot`) |
| `SUPER + A` | Application launcher (rofi) |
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
two-tone clock, date, circular avatar, greeting, password pill, a weather
cluster, Bluetooth/Wi-Fi chips and a four-button power tab.

The background is the current wallpaper, not a solid colour or stock image. The
native transaction cover-crops it to the monitor (no stretching), blurs it
softly, multiplies it by `0.66, 0.66, 0.70` (a touch cool) and applies a radial
vignette from 1.0 at the centre to 0.60 at the corners, then writes
`~/.cache/zenith/wall.lock.png`. hyprlock draws that file with
`blur_passes = 0`: a second blur pass on top of an already blurred image turned
the wallpaper into black fog. The greeter reads the same bytes from
`/var/lib/zenith/lock-bg.png`, so both screens show the same softened rice.

Weather widgets read
one Open-Meteo snapshot (wttr.in is the fallback), so the icon, temperature,
condition and hi/lo always agree. The avatar is a square centre-crop of the
wallpaper unless `~/.config/zenith/avatar.png` exists; both the native
transaction and `lock-avatar.sh` honour that override. The power tab polls
`lock-hover.sh` every 150ms, which watches the pointer with
`hyprctl cursorpos` and renders the hovered glyph in the palette's `warning`
tone with a 2px lift, because hyprlock 0.9.7 has no `onhover` colour. The
pointer stays visible (`hide_cursor = false`) so that hover can be aimed. The
Bluetooth/Wi-Fi chips are entirely monospace: an SSID may be any 12 characters,
and only a fixed advance makes that width exact, so 160px pills with 10px
gutters cannot clip. Text is Noto Sans with JetBrainsMono Nerd Font glyphs;
glyphs are padded inside Pango markup because Hyprgraphics sizes textures to
Pango's logical advance, which is narrower than Nerd Font ink.

---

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
│   ├── layouts/          # 14 picker layouts, themed through theme/Zn.qml
│   └── theme/Zn.qml      # Palette bridge + native backend calls
├── island/               # Quickshell Dynamic Island
├── sddm/silent/          # Qt6 SDDM greeter themed from the same lock assets
├── services/             # Quickshell service singletons (audio, network, wallpaper, …)
├── rofi/                 # Wallpaper-aligned launcher, clipboard and selector themes
├── foot/                 # Terminal configuration
├── wallpapers/           # Curated wallpaper collections
├── scripts/              # Capture, clipboard, idle, session, shortcut and theme helpers
├── install.sh            # Arch installer
└── scripts/check.sh      # Post-install verification
```

---

## 🚀 Installation

```bash
git clone <this repository>
cd zenith
chmod +x install.sh
./install.sh
```

The installer:

1. verifies Arch/derivative and installs the runtime packages (`swww`, `wf-recorder`,
   `grim`/`slurp`, `cliphist`/`wl-clipboard`, `rofi-wayland`, `quickshell`, `hyprlock`,
   `hypridle`, `imagemagick`, `jq`, fonts, …), plus optional `mpvpaper`;
2. builds `build/zenith-ctl` (C) and `build/zenith-native` (Rust);
3. deploys the Hyprland Lua modules, scripts, foot config and a default palette/settings;
4. bootstraps the wallpaper + palette transaction when run inside Wayland;
5. runs `scripts/check.sh` and prints the first steps.

Start Hyprland (or pick the session in SDDM). Wallpapers live in any of:
`<repo>/wallpapers`, `$XDG_DATA_HOME/zenith/wallpapers`, `~/Pictures/Wallpapers`,
`~/Pictures/wallpapers` and `~/Pictures`.

---

## 🖼️ Wallpaper picker

`SUPER + W` launches `picker/` through `zenith-ctl toggle picker` (`quickshell -p <repo>/picker`).
The picker is a pure QML port of the hyprquickpaper layouts: it reads the same
`palette.json` as the Island, renders thumbnails generated by the Rust `image` crate
(`zenith-native wallpaper thumbs`), and applies selections through
`zenith-native wallpaper set`, which updates swww, the Material palette, Hyprland colours,
foot/rofi consumers, launcher crops and the state file in one transaction.

Video wallpapers are routed to `mpvpaper` when installed.