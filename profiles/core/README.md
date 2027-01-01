# Minimal — core profile

A second, deliberately boring way to run this repo's ideas: the same
Hyprland session with stock, independent components instead of the
Quickshell Island. No shell daemon of Minimal's own is involved; every
program below is a maintained upstream tool, and each can be swapped or
removed without touching the others.

This profile is **not wired into `install.sh`**. Nothing in the installer
deploys, updates or removes these files. They are a starting point to copy
by hand, validate on your machine, and then own.

## What runs, and what it costs you

| Job | Program | Resident? |
| --- | --- | --- |
| Compositor | Hyprland | yes (the session itself) |
| Bar | Waybar | yes |
| Notifications | mako | yes |
| Wallpaper | swaybg | yes — Wayland needs a client holding the surface; swaybg does only that |
| Idle/lock | hypridle + hyprlock | hypridle yes, hyprlock on demand |
| Launcher | rofi | on demand |
| Clipboard history | `wl-paste --watch cliphist store` | yes (small) |
| Terminal | foot | on demand |
| Prompt | fish (builtin prompt only) | on demand |

Deliberately absent compared with the Island profile: no resident shell
process tree, no wallpaper *service* or thumbnail pipeline, no generated
lock-screen artwork, no per-second background polling (the lock screen's
two `date` labels fork only while locked), and no animation/shadow/blur
compositor effects.

## Budgets (targets, to measure — not results)

From the optimisation review these files were written against:

- ≤ 600 hand-maintained lines in this directory (excluding this README).
  Currently 535.
- ≤ 150 MiB idle PSS for the resident set above (Hyprland + Waybar + mako
  + swaybg + hypridle + clipboard watcher), measured at rest with
  `minimal-core/measure-idle.sh`.
- Boot to a usable desktop ≤ 5 s after reaching the session; launcher and
  a new foot window answer in ≤ 100 ms. These two are stopwatch/QML-free
  era numbers only a real machine can confirm — the Island's own notes
  (`OPTIMIZATION.md`) record first-input latencies in the hundreds of
  milliseconds for its shell, which is the gap this profile exists to
  test.

Run this on your machine before believing any of them:

```sh
~/.config/minimal-core/measure-idle.sh
```

## Packages (Arch)

```sh
sudo pacman -S hyprland hyprlock hypridle waybar mako swaybg rofi foot \
    fish wl-clipboard cliphist grim slurp thunar pipewire-pulse \
    wireplumber playerctl brightnessctl libnotify dbus \
    xdg-desktop-portal xdg-desktop-portal-hyprland xdg-desktop-portal-gtk
```

The portals are D-Bus activated (screen sharing, `xdg-open` flows), so
nothing autostarts them; `hyprland.conf` imports the Wayland environment
into the user manager via `dbus-update-activation-environment` for them.

Plus whichever of these you use: a polkit agent such as
`hyprpolkitagent` (see "Polkit" below), `pavucontrol`,
`network-manager-applet` (not started by this profile; Waybar's network
module only *displays* NetworkManager/wifi state).

## Install by hand

Back up any existing `~/.config/hypr` (and friends) first — replacing a
whole config directory is the one-way step in this profile, exactly as
with the Island installer. Then:

```sh
cp -r profiles/core/hypr        ~/.config/
cp -r profiles/core/waybar      ~/.config/
cp -r profiles/core/mako        ~/.config/
cp -r profiles/core/rofi        ~/.config/
cp -r profiles/core/foot        ~/.config/
cp -r profiles/core/fish        ~/.config/fish
cp -r profiles/core/minimal-core ~/.config/
chmod +x ~/.config/minimal-core/*.sh
mkdir -p ~/Pictures/Wallpapers   # drop a picture in; wallpaper-once.sh picks the first
```

Keybinds of note: `Super+Q` foot, `Super+D` launcher, `Super+P` clipboard
history, `Super+L` lock, `Super+B` show/hide the bar (`pkill -SIGUSR1
waybar` — Waybar has no `--toggle` flag), `Super+Tab`/`Super+Shift+Tab`
next/previous workspace (`workspace, +1` / `-1` — there is no
`workspace_next` dispatcher), `Print` area screenshot to clipboard,
`Super+Shift+M` exit Hyprland.

## Polkit

`hyprland.conf` autostarts no authentication agent on purpose: which one
you have depends on your distro packages, and two agents racing is worse
than none. Install one (for example `hyprpolkitagent`), verify it starts,
then add its `exec-once` line. Without an agent, privilege prompts from
udisks2/mounts will fail instead of asking — noticeable immediately,
which is the point of keeping it explicit.

## Known differences from the Island profile

- Idle lock does **not** pause media, save in-progress recordings, or
  restore brightness after suspend (the Island's `awayctl.sh` does). Add
  `playerctl pause` calls to `hypridle.conf` if you want that back.
- The lock screen is a solid colour with a clock. There is no wallpaper,
  weather, sunset or avatar layer, and no generated palette.
- The wallpaper never rotates and there is no picker UI. Change it by
  replacing the file and re-running
  `~/.config/minimal-core/wallpaper-once.sh` (it exits at once if swaybg
  is already up; kill swaybg first to pick a new image).
- Notifications are mako's plain stack: no grouping into cards, no
  actions UI beyond `makoctl dismiss --all`.

## Validate on your machine

Config syntax drifts between releases (Hyprland's `decoration` blocks,
hyprlock keys, Waybar module names, rofi theme properties). These files
use only long-stable keys evidenced by this repo's own configs, but they
were written without a Hyprland/Waybar/rofi binary to check against.
Before first use on a real login:

```sh
hyprctl reload            # after pointing Hyprland at this config
rofi -show drun -config ~/.config/rofi/launcher.rasi
waybar -c ~/.config/waybar/config.jsonc   # in a nested/other session first
hyprlock --config ~/.config/hypr/hyprlock.conf   # careful: this locks
```

If a key is rejected, that is a version difference to fix in your copy —
please treat this directory as a template, not a promise.
