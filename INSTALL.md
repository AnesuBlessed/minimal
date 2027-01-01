# Minimal

Minimal is a Hyprland desktop for Arch Linux. It is built around a
Quickshell **Dynamic Island**: a small bar at the top of the screen that grows
into notifications, media, quick settings and a dashboard. It also includes:

- a Rofi app launcher, clipboard history and window switcher
- a wallpaper picker that themes the whole desktop from the wallpaper's colours
  (the Island, Hyprland borders, foot, Rofi, Hyprlock and the SDDM login screen)
- a lock screen, an SDDM greeter theme, display settings with safe preview and
  revert, notifications that are held while locked, and screenshots and
  screen recording

The engine behind wallpapers, palettes, thumbnails and notifications is a small
Rust program, with C helpers for fast key dispatch. There is no Python at
runtime.

> **Status:** Minimal is a personal desktop under active development. The
> installer replaces your Hyprland, foot and fastfetch configuration (after
> backing it up), sets up SDDM and upgrades the system. Read
> [What the installer changes](#what-the-installer-changes) before running it.

## Requirements

- Arch Linux or an Arch-based distribution (CachyOS, EndeavourOS, ...) that
  uses `pacman` and systemd
- A GPU and drivers that work with Hyprland (Wayland)
- A regular user account with `sudo` rights. Do not run the installer as root.
- Internet access. Packages come from the official repositories and the AUR;
  `paru` or `yay` is used if present, otherwise one is installed.

## Install

```bash
git clone https://github.com/AnesuBlessed/minimal.git ~/minimal
cd ~/minimal
./install.sh
```

The repository stays where you cloned it: the installed configuration points
back to it, so keep the checkout. `./install.sh --help` lists the options:

| Option | Effect |
| --- | --- |
| `--lean` | Skip optional applications and discard intermediate Rust build files |
| `--complete` | Use the original package set (default on first install) |
| `--yes` | Do not ask for confirmation (for scripted installs) |
| `--plain` | Plain log output instead of the full-screen progress view |
| `--replace-display-manager` | Replace another display manager (GDM, LightDM, ...) with SDDM without asking |
| `--skip-upgrade` | Install only what is missing instead of running the full `pacman -Syu` (`minimal-update` passes this) |
| `--dry-run` | Preview only: print the selected profile, package lists and planned actions, then exit before any change (requires an Arch-family host, like a real run) |
| `--reboot-delay N` | Seconds to count down before the post-install reboot (default 10; 0–3600). Also accepts `--reboot-delay=N` |
| `-h`, `--help` | Print the options and exit |

`--no-reboot` is still accepted and ignored, because an older `minimal-update`
passes it while deploying the new one; a fresh install always reboots.

**A fresh install reboots automatically** into the SDDM login screen with
**Hyprland** and your user selected, so even a console-only install ends in
the desktop after one login. An update does **not** reboot unexpectedly: it
asks before restarting, and a non-interactive update prints `systemctl reboot`
for later. Choose yes at the prompt, or pass `minimal-update --reboot` to opt
into the cancelable 10-second countdown. `minimal-update --no-reboot` skips the
prompt. Kernel, driver, service, keybind and shell changes may not take full
effect until you reboot; save open work first. A failed install does not reboot,
so its error stays on the screen; inside a chroot the reboot happens when the
live installer finishes.

Before the reboot the installer checks the way in: SDDM enabled, the
graphical boot target, Hyprland's session entry, the X server the greeter
runs on (`DisplayServer=x11`; a Wayland greeter would need KWin or Weston) and
the Minimal login theme. It repairs what it can and names anything left. As a
safety net, a login on the first console (tty1) starts Hyprland by itself
(`scripts/tty-session.sh`, hooked into your login shell: fish, bash or zsh), so
you never have to type `start-hyprland`. Create
`~/.config/minimal/no-tty-autostart` to turn that off.

### Package profiles

Choose `./install.sh --lean` to keep Brave, Thunar, the Island, screenshot
and recording tools, the wallpaper picker, clipboard and SDDM while skipping
these direct package requests:

- VSCodium, the extra Tela icon theme and the mpvpaper video wallpaper backend
- Ristretto, mpv and its MPRIS plugin, Mousepad, Xarchiver, unzip and 7-Zip
- Phone and camera integrations, Thunar volume and archive plugins, and Tumbler
- Swappy for annotation and Tesseract with English data for copying text

The lean build uses a temporary Cargo target directory under `build/`.
It frees that directory when the build ends, so subsequent builds take longer.
Existing build caches and installed packages stay in place. Dependencies may
still bring in some of these packages.

A successful install saves the choice in
`${XDG_STATE_HOME:-~/.local/state}/minimal/install-profile`.
Updates reuse it. Run `./install.sh --complete` to request the extras again.
Both profiles use the same upgrade, backup, desktop setup and reboot steps.

### What the installer changes

1. **Packages.** It runs `pacman -Syu` together with Minimal's packages (Arch
   does not support partial upgrades), then installs AUR packages. It lists
   packages that conflict with Minimal's (for example `pulseaudio` with
   `pipewire-pulse`) and removes them only after you agree.
2. **Services.** It enables NetworkManager, unless systemd-networkd or iwd
   already manages the network; in that case it leaves networking alone and
   tells you how to switch. It also enables Bluetooth, the power mode service
   and SDDM, and records Hyprland as the session SDDM preselects on the next
   login. Power management is TLP with tlp-pd: tlp-pd serves the power
   modes (Power saver, Balanced, Performance) on any processor, and TLP keeps
   the battery charge limit you choose in Settings, Power & Idle. Because
   tlp-pd replaces power-profiles-daemon and tuned-ppd (and TLP replaces
   tuned), pacman lists those for removal and the installer asks first. On
   processors without an energy setting of their own (for example Intel chips
   without HWP, whose CPU driver shows as `intel_cpufreq`), it adds
   `/etc/tlp.d/50-minimal-cpu.conf` so Performance runs the CPU at full
   speed. It also installs a small helper,
   `/usr/local/libexec/minimal-battery-care`, with a polkit rule that lets
   the logged-in user change the charge limit without a password. Where the
   repositories have no tlp-pd, the old choice stays: power-profiles-daemon,
   or tuned + tuned-ppd. If another
   display manager is active, it asks before replacing it. If you decline,
   SDDM is not enabled.
3. **Configuration.** It backs up `~/.config/hypr`, `~/.config/foot`,
   `~/.config/minimal`, `~/.config/fastfetch` and the system files it touches to
   `~/.local/state/minimal-backups/install-<date>-<id>/`, then installs Minimal's
   versions.
4. **System files.** It installs the SDDM theme in
   `/usr/share/sddm/themes/minimal`, `/etc/sddm.conf.d/minimal-theme.conf` and
   shared greeter assets in `/var/lib/minimal/`.
5. **Shell prompt.** It adds a line to `~/.bashrc` for the Bash prompt. It
   installs the matching Fish prompt only for a clean Fish setup, preserving
   existing Fish configuration. To opt in manually, add
   `source ~/.config/minimal/scripts/prompt.fish` at the end of
   `~/.config/fish/config.fish` and start a new Fish session.

   For the Foot portrait, Bash-style folder listing and automatic interpreter
   selection, source `~/.config/minimal/scripts/foot.fish` instead. Fish stays
   interactive. Enter runs recognizable Bash snippets such as `[[ ... ]]`
   and array assignments in a child Bash. Use `bash` for persistent Bash state.
   Paste a whole multiline script with a plain shebang for sh, bash, fish,
   python, python3, node, ruby or perl. Header options are unsupported.
   Set `set -g MINIMAL_NATIVE_FISH 1` before sourcing to keep native Enter.

## Using Minimal

`Super` is the Windows/Command key.

| Keys | Action |
| --- | --- |
| `Super + A` | App launcher |
| `Super + Tab` | Window switcher |
| `Super + V` | Clipboard history (`Super + Shift + C` clears it, after asking) |
| `Super + W` | Wallpaper picker (`Super + Shift + W`: random wallpaper) |
| `Super + ,` | Settings |
| `Super + Space` or `Super + N` | Control center |
| `Super + Shift + N` | Notifications |
| `Super + T` | Terminal (foot) |
| `Super + E` / `Super + B` | Files (Thunar) / Brave |
| `Super + O` | Code editor (VSCodium) |
| `Super + Q` | Close window |
| `Super + M` or `Super + F11` | Fullscreen |
| `Super + Shift + F` | Toggle floating |
| `Super + arrows` (or `H` `J` `K`; `L` locks) | Move focus; `Super + Ctrl + arrows` moves the window, `Super + Shift + arrows` resizes it |
| `Super + .` | Go to the next display (`Super + Shift + .` takes the window there). The display under the pointer is the one in use: screenshots, the Island's popups and the power menu go there. To have the Island itself follow you, choose Settings → Displays → Island placement → Display in use |
| `Super + 1`…`9` | Go to workspace (`Super + Shift + number`: move the window there) |
| `Super + BackSpace` | Show or hide the "pocket" scratch workspace |
| `Super + L` | Lock the screen |
| `Super + Escape` | Session menu (log out, restart, shut down) |
| `Print` or `Super + Shift + S` | Screenshot an area to the clipboard: drag an area, click a window (or empty space for the whole screen), `Enter` takes what is under the pointer, `Esc` or right-click cancels |
| `Shift + Print` | Mark up an area in Swappy |
| `Super + Shift + O` | Copy the text in an area (OCR) |
| `Super + Shift + R` | Record an area (press again to stop) |
| `Super + S` | Save and copy the screen you are using |
| `Super + Print` / `Ctrl + Print` | Copy the screen you are using / all screens |
| `Super + R` | Reload the Hyprland configuration |

The full list is in [`hypr/keybinds.lua`](hypr/keybinds.lua).

**Account picture.** Open Settings → Account → Change picture and choose an
image. Minimal crops it to a square for the lock screen and login screen, and
updates `~/.face.icon` for applications that use it. The page reports if a
copy could not be updated. The chooser needs `zenity` and ImageMagick; the
installer provides them, but an existing installation updated without the
installer may need `sudo pacman -S zenity imagemagick`. The override survives
wallpaper changes. The SDDM picture is a shared Minimal greeter asset, not a
separate picture for each account.

**Wallpapers.** Minimal creates `~/Pictures/Wallpapers` on install and at shell
startup if it is missing, and copies the bundled wallpaper into it once. That
folder is the only one the pickers read: add pictures or videos there whenever
you like (subfolders work), and nothing anywhere else is listed. Open the
picker with `Super + W`; pictures and videos are shown separately, and `Tab`
or the Pictures | Videos switch at the top right changes between them.
Choosing one regenerates the colour theme everywhere. Video wallpapers need
`mpvpaper`.

**Login-screen video.** Put videos in `~/Videos/Minimal Login`, then open
Settings → Wallpaper → Login screen video and choose one. Minimal converts the
video to a silent H.264 MP4 (up to 1080p and 30 fps) and keeps a separate,
world-readable copy in `/var/lib/minimal` for SDDM. The file can therefore be
seen by other local users. Videos up to 1 GiB supported by FFmpeg can be used;
conversion may take a while. Use Restore default to return to the bundled video.
The change appears at the next login screen. Re-running the installer deploys the
updated greeter and preserves your selection. The lock screen is unaffected.

**Sound.** PipeWire plays everything: PulseAudio apps through
`pipewire-pulse`, ALSA apps through `pipewire-alsa`, and WirePlumber picks the
device. The installer adds the pieces laptops need to actually reach the
speakers: `sof-firmware` (Intel/AMD sound chips that otherwise show only a
"Dummy Output"), `alsa-ucm-conf`, and `rtkit`, which lets PipeWire run at
realtime priority so sound does not crackle while the CPU is busy. Minimal's
PipeWire tuning (`~/.config/pipewire/*/10-minimal.conf`) plays 44.1 kHz music
without resampling and keeps buffers at 11 ms or more, which slow CPUs
handle without dropouts. Volume stops at 100 % so laptop speakers do not
distort. Controls → Output or Microphone → **Mixer** opens `pavucontrol` for
per-app volume. If something is silent, `bash ~/minimal/scripts/self-check.sh`
names the broken link (sound card, server, output, realtime) and its fix.

**Event sounds.** Soft, quiet tones (`assets/sounds`, made by
`tools/render-sounds.py`) for notifications (silent in Do not disturb),
critical alerts, screenshots and recordings, the charger, battery warnings,
volume changes (one tick at the new level), locking and unlocking, login,
USB and Bluetooth devices, and failed captures. Settings → **Sounds** has a
master switch, their level and a switch per event; muting the output
silences them all.

**Locking, idle and sleep.** Locking with `Super + L`, closing the lid or
going to sleep pauses whatever is playing (Brave, Spotify, mpv) and stops
a screen recording so it is saved; media stays paused when you unlock. The
idle lock (5 minutes) leaves music playing, and sleep (30 minutes) waits
until nothing is playing any more. While you record the screen it does not
idle-lock. Closing the lid with another display connected switches only the
laptop panel off; opening it brings the panel back. Unplugging headphones or
losing Bluetooth earbuds pauses playback instead of moving it to the
speakers, an orange dot before the clock means an app is using the
microphone, and the installer keeps the laptop awake until it finishes.

**Everyday care.** Battery warnings arrive as notifications, also over a
fullscreen video: at 10%, at 5%, and at 3% the laptop suspends after a
one-minute warning (plugging in cancels it) so your work stays in memory
instead of the battery cutting out. A nearly full disk and Wi-Fi that needs
a sign-in page (with a **Sign in** button) are announced too. If the shell
ever stops on its own it comes back within a second (`scripts/shell-run.sh`;
restarts are logged in `~/.local/state/minimal/shell-restarts.log`). USB
sticks and SD cards mount when plugged in, with a notification to open them.
Double clicks open the right app: pictures in Ristretto, videos and music in
mpv (which shows up in the Island's media controls), text and code in
Mousepad, PDFs and links in Brave, archives in Xarchiver (so Thunar's
**Extract here** works). These fill in only file types you have not chosen
an app for.

**Scripts in Thunar.** Double-click a trusted shell script or right-click
it and choose **Run in Terminal**. The script runs from its own folder
and the terminal shows its exit status until you press Enter. The action
also works without execute permission. To edit a script, use **Open With**
and choose your editor. AppImages start directly through `scripts/run-file.sh`.

**Drives in Thunar.** Right-click inside a folder and choose **Manage & Format
Drives…**. GNOME Disks opens on demand. Select the correct drive by its model
and size, select the volume, then use the gear menu → **Format Partition…**.
Formatting erases the selected volume. Back up its files first. Both install
profiles include GNOME Disks and the FAT and exFAT tools.

`gnome-keyring` and `libsecret`
provide app login storage; SDDM is configured to unlock the keyring at login.
The XDG Desktop Portal, Hyprland backend and GTK fallback are installed for
app file pickers, screen capture and other desktop integration; they start on
demand through D-Bus. Old packages are cleaned from pacman's cache every week;
network time sync is turned on; and `earlyoom` closes the biggest browser tab
before a full memory freezes the desktop (an existing chronyd, systemd-oomd or
nohang setup is left alone). `scripts/self-check.sh` checks the keyring and
portal availability, along with the rest of **Everyday care**.

**Night light.** The **Night light** chip at the top of Controls cycles Off →
On → Auto; Auto warms the screen from sunset to sunrise at your weather
location (19:00 to 07:00 without one). Settings → Displays sets how warm.

**Settings** (`Super + ,`) covers appearance (light/dark, glass, accent
colour, corner style, motion), the Island's layout, displays, notifications,
media, the wallpaper transition and keyboard shortcuts. Settings are stored in
`~/.config/minimal/settings.json`. If that file is ever unreadable, Minimal first
saves a copy next to it (`settings.json.unreadable-<time>`) and only then starts
writing new settings.

**Graphics performance.** Blur stays enabled by default for unknown hardware;
Minimal turns it off for software rendering and selected low-end Intel graphics.
To force either choice, set `MINIMAL_BLUR=off` or `MINIMAL_BLUR=on` in the
login environment before starting Hyprland, then log out and back in.

## Updating

`minimal-update` sets local edits aside with `git stash`, moves the checkout
to the latest `main`, and runs `./install.sh` (which backs up first;
`minimal-update --yes` skips its confirmation prompt). It asks before rebooting;
answer yes to start the cancelable countdown, or reboot later with
`systemctl reboot`. Use `minimal-update --reboot` to opt into that countdown
without the prompt, or `--no-reboot` to skip the prompt and leave rebooting for
later. Kernel, driver, service, keybind and shell changes may need a reboot to
take full effect. It skips the system upgrade when every package is already
installed (`install.sh --skip-upgrade`); a missing package still gets the full
`pacman -Syu`, because Arch does not support partial upgrades.
`minimal-update --full` always upgrades the system too. The installer links it
into `~/.local/bin`; it is also `scripts/minimal-update.sh` in the checkout.

For a cautious update that only rebuilds the native binaries:

```bash
cd ~/minimal
./scripts/update.sh --check    # show what would change
./scripts/update.sh --apply    # fast-forward and rebuild the native binaries
```

That updater needs a clean checkout, except for changes to the wallpaper picker
configuration when the update does not change that file. It builds the new version before switching
to it and keeps the previous binaries. It does **not** overwrite configuration
that the installer copied (Hyprland, foot, SDDM). Re-run `./install.sh` to
redeploy that; it backs everything up again first.

**Coming from Zenith.** The project was renamed from Zenith to Minimal. Run
`scripts/minimal-update.sh` once (or `./install.sh`), not just `update.sh`.
`minimal-update` moves a checkout in `~/zenith` to `~/minimal`; after its
backup, the installer repoints everything at the new folder and moves `~/.config/zenith`, `~/.local/state/zenith`, `~/.cache/zenith`,
`~/.local/share/zenith` (your wallpaper library), `~/Videos/Zenith Login` and
`/var/lib/zenith` to the `minimal` names, rewrites the paths stored inside
them, replaces the `zenith` login theme and the `zenith-fetch` and
`zenith-login-preview` commands, and points the checkout at
`github.com/AnesuBlessed/minimal`.

## Backups, restoring and uninstalling

The installer prints the name of its backup when it finishes. To put back a
single item, for example your previous Hyprland configuration:

```bash
./scripts/backup.sh list
./scripts/backup.sh preview install-20261203-101500-AbC123
./scripts/backup.sh restore install-20261203-101500-AbC123 config/hypr --replace
```

`--replace` keeps the current version in a recovery directory beside it rather
than deleting it. `./scripts/backup.sh create` takes a fresh snapshot at any time.

The installer writes a backup on every run and `create` adds one each time it is
called, so the store grows. Keep the newest five and delete the rest:

```bash
./scripts/backup.sh prune              # keep the 5 newest
./scripts/backup.sh prune --keep 2     # keep fewer
```

`prune` only removes entries that `list` and `restore` accept; a file you put in
`~/.local/state/minimal-backups/` yourself is never touched.

To stop using Minimal:

1. Restore the configuration items you want from the install backup, as above.
2. To go back to your previous display manager:
   `sudo systemctl disable sddm && sudo systemctl enable <gdm|lightdm|...>`.
3. Remove the Minimal line from `~/.bashrc` and, if you like, delete
   `~/.config/minimal`, `~/.local/state/minimal`, `~/.cache/minimal`,
   `/etc/sddm.conf.d/minimal-theme.conf`, `/usr/share/sddm/themes/minimal`,
   `/var/lib/minimal` and the checkout. The install backup's `system/` folder
   holds the SDDM files that were there before.

The backup does not cover packages: packages that Minimal installed stay
installed.

## Troubleshooting

- **Check the installation:** `./scripts/check.sh` lists missing commands,
  native binaries, theme files and differences in deployed configuration.
  `./scripts/check-deployment.sh` runs the read-only deployment comparison alone.
  `./scripts/self-check.sh --passive` inspects the running session without
  opening panels or capturing the desktop. `minimal-doctor` uses this mode.
  Running `./scripts/self-check.sh` without the flag sends a notification,
  tests a temporary wallpaper, takes screenshots, records short clips including
  system audio and times the launcher, clipboard and picker. The capture files
  are deleted after the test. `QUICK=1` skips only the timings.
  A warning can indicate an intentionally customized file; none of these checks
  replaces it, and only a missing *required* command fails `check.sh` — a
  program you removed on purpose (Brave, Thunar) is reported as optional.
- **The Island does not appear or looks broken:** restart the shell with
  `pkill -x quickshell; setsid -f bash ~/minimal/scripts/shell-run.sh`.
  Quickshell does not reload edited QML by itself.
- **No Wi-Fi panel:** NetworkManager is not running, often because
  systemd-networkd or iwd manages the network. The installer prints the
  commands to switch.
- **Login screen is not SDDM:** another display manager is still enabled. Run
  `./install.sh --replace-display-manager` or switch it manually as described
  above.
- **The installer stopped:** the last lines of its log are shown, and the full
  log path is printed. Fix the reported problem and run `./install.sh` again;
  it is safe to re-run.
- **Settings did not save:** if Settings shows an error about an unreadable
  file, fix or delete `~/.config/minimal/settings.json`. Your previous contents
  are in the `settings.json.unreadable-*` copy.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for the layout of the repository, how to
run the tests (`./scripts/test.sh`) and the project's design rules.
[docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) records implementation notes,
known limits and the checklist for testing on real hardware.

## License

Minimal is released under the [MIT License](LICENSE). The bundled SDDM theme in
`sddm/silent/` and its fonts have their own licenses; see the files in that
directory.
