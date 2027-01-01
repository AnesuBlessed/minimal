<div align="center">

# M I N I M A L

### A desktop that feels like yours.

A considered Hyprland desktop for Arch Linux, built around a responsive Island
and colours drawn from your wallpaper.

**[Install](#install)** &nbsp; · &nbsp; **[First steps](#first-steps)** &nbsp; · &nbsp; **[Installation guide](INSTALL.md)**

</div>

[![The Island at rest showing only the clock and weather](docs/screenshots/resting.webp)](docs/screenshots/resting.webp)

Select any screenshot to open the full **1366 × 768** image.

### Island dashboard

[![Minimal Island dashboard over a white and silver winged wallpaper](docs/screenshots/home.webp)](docs/screenshots/home.webp)

### Control Center

[![Connectivity, volume, brightness and power profiles](docs/screenshots/controls.webp)](docs/screenshots/controls.webp)

### App launcher

Super + A opens the launcher on the focused display. Type a name or keyword,
move with the arrow keys and press Enter to launch. Escape closes it. The shell
keeps the app index ready and remembers up to 32 recent desktop IDs locally.
Rofi remains available if the shell is unavailable or the index is empty.
Use `MINIMAL_LAUNCHER_ROFI=1 build/minimal-native ctl toggle launcher` to
open the original launcher directly.

[![App search with a wallpaper preview](docs/screenshots/launcher.webp)](docs/screenshots/launcher.webp)

### Wallpaper picker

[![Wallpaper carousel with the active image selected](docs/screenshots/picker.webp)](docs/screenshots/picker.webp)

### SDDM login screen

[![SDDM login preview with the date and password field](docs/screenshots/login.webp)](docs/screenshots/login.webp)

### Screenshot controls

[![Screenshot targets, save options and delay](docs/screenshots/capture.webp)](docs/screenshots/capture.webp)

### Screen recording

[![Active recording with elapsed time and Stop button](docs/screenshots/recording.webp)](docs/screenshots/recording.webp)

<details>
<summary>More screenshots · Weather, clipboard, calendar, notifications and settings</summary>

**Hourly weather**

[![Hourly forecast in the Island](docs/screenshots/weather.webp)](docs/screenshots/weather.webp)

**Clipboard history**

[![Clipboard dropdown with sample entries](docs/screenshots/clipboard.webp)](docs/screenshots/clipboard.webp)

**Calendar**

[![Monthly calendar with the date and daylight hours](docs/screenshots/calendar.webp)](docs/screenshots/calendar.webp)

**Notification history**

[![Notification center with sample alerts](docs/screenshots/alerts.webp)](docs/screenshots/alerts.webp)

**Appearance**

[![Theme colours and surface opacity](docs/screenshots/appearance.webp)](docs/screenshots/appearance.webp)

**Island and motion**

[![Island size, placement and animation settings](docs/screenshots/island.webp)](docs/screenshots/island.webp)

**Keyboard shortcuts**

[![Settings for managing Hyprland shortcuts](docs/screenshots/shortcuts.webp)](docs/screenshots/shortcuts.webp)

</details>

### Before you begin

- Arch Linux or an Arch-based system with `pacman` and systemd.
- A GPU and drivers that support Hyprland and Wayland, internet access, and a
  regular user account with `sudo` privileges.
- The installer upgrades packages, installs software from the repositories and
  AUR, configures services and SDDM, and replaces some desktop configuration.
  It creates a backup first. **Review the [installation guide](INSTALL.md)
  before running it**, especially on a system with an existing setup.

## Install

```sh
git clone https://github.com/AnesuBlessed/minimal.git ~/minimal
cd ~/minimal
./install.sh
```

For a smaller installation, run `./install.sh --lean` in place of
`./install.sh`. It keeps the shell, Brave, Thunar and screen recording.
See [package profiles](INSTALL.md#package-profiles) for the omitted extras
and the trade-off in rebuild time.

Run `./install.sh --dry-run` first to preview the selected profile, its
package lists and the actions a real run would take, without changing
anything.

Prefer stock components (Hyprland + Waybar + mako + rofi) over the Island
shell? See the hand-installed [core profile](profiles/core/README.md).

Keep the checkout: Minimal's configuration refers to it. When the installation
is complete the installer reboots into SDDM with **Hyprland** and your user
already selected, so the machine comes back as a desktop instead of a console.
A fresh install always ends with this reboot. An update does not reboot on its
own: it asks first, as described under [Update](#update). The project is under
active development; hardware and compositor compatibility can vary.

## Update

Run this in a terminal inside your Hyprland session whenever there is a new
version, from any shell (bash, zsh or fish):

```sh
minimal-update
```

Here is what it does, step by step:

1. Finds your Minimal checkout (normally `~/minimal`).
2. Sets any local edits aside with `git stash`; get them back with
   `git stash pop`. Your wallpaper picker layout is kept.
3. Moves the checkout to the latest `main`.
4. Runs the installer, which backs up first, adds any new packages and fonts
   and relinks the configuration. Pass `--yes` to skip its confirmation.
   When every package is already installed it skips the system upgrade, so
   the update takes seconds; upgrade the system with `sudo pacman -Syu`, or
   run `minimal-update --full` to do both.
5. An interactive update asks before rebooting, so it never interrupts open
   work without consent. Choose **yes** to start the cancelable countdown; a
   non-interactive update prints `systemctl reboot` for later. Pass `--reboot`
   to opt into the countdown up front.

**If an update goes wrong.** Each update remembers the version it replaced.

- If the new shell will not start after you reboot, Minimal goes back to the
  previous version by itself and tells you.
- To go back yourself, run `minimal-update --rollback` (it redeploys the
  older version, then reboots). A version you went back from is skipped
  until a newer one is out; `minimal-update --force` installs it anyway.
- If the shell keeps stopping for another reason, a small **safe mode** pill
  takes its place: the clock, workspaces and battery, plus Try again, Undo
  last update, Save a report and the power buttons.
- If one part of the shell is broken (a page, the power menu), only that part
  is missing; everything else keeps working and a notice names it.

**Coming from Zenith?** The project was renamed. Your install predates the
`minimal-update` command, so run it once straight from GitHub. This works from
any shell, fish included:

```sh
bash -c 'bash <(curl -fsSL https://raw.githubusercontent.com/AnesuBlessed/minimal/main/scripts/minimal-update.sh)'
```

It moves the checkout from `~/zenith` to `~/minimal`, and the installer moves
your settings, wallpapers and login theme to the new names. It asks before
rebooting so you can save work first.

## First steps

| Shortcut | Opens |
| --- | --- |
| `Super + A` | App launcher |
| `Super + V` | Clipboard history |
| `Super + W` | Wallpaper picker |
| `Super + ,` | Settings |
| `Super + Space` | Control Center |
| `Super + Escape` | Power menu (Lock, Suspend, Log out, Restart, Shut down) |
| `Print` or `Super + Shift + S` | Screenshot an area: drag, or click a window |
| `Super + S` | Save and copy the screen you are using |

For the optional [Foot and Fish setup](INSTALL.md), including Bash snippet recognition and the matching folder prompt, see the installation guide.

Three terminal commands come with it:

| Command | Does |
| --- | --- |
| `minimal-login-preview` | Shows the login screen in a window for 60 seconds (`minimal-login-preview 20` for 20) |
| `minimal-fetch` | The terminal greeting with live readings; any key stops it |
| `minimal-doctor` | Writes one report (versions, self-check, helper and shell errors) to `~/minimal-report-*.txt` to share when something breaks |

Add images or videos to `~/Pictures/Wallpapers`. The desktop watches this
folder and prepares thumbnails automatically. Use **Super + W** to choose
a wallpaper and see its colours applied across the desktop.

In **Settings → Background apps**, choose a 1–120 minute idle period.
The scanner checks once a minute. Active PipeWire audio, recent Steam
updates and at least 1 MiB of disk activity between scans defer automatic
cleanup. **Clean idle** rechecks eligible apps before closing them.
**Close** requests immediate closure of one windowless app.

Press **Super + V** and type to search clipboard previews. **Tab** cycles
through All, Text, Links and Images. Use the arrow keys and **Enter** or
click a clip to copy it. **Shift + Delete** removes one clip. **Ctrl + Shift +
Delete** asks before clearing all history. **Esc** cancels or closes the panel.
Image previews load after the searchable list. The standalone Rofi fallback
(`MINIMAL_CLIPBOARD_ROFI=1`) keeps its original immediate clear shortcut.

## Workspace spacing and cache care

The resting Island leaves an 8 px gap above tiled windows with the default
Hyprland gaps. Adjust **Workspace clearance** under Island placement.
Auto-hide gives that space back when the Island hides.

Minimal checks its own cache 90 seconds after the shell starts and every six
hours thereafter. Above 128 MiB it aims for 96 MiB. With less than 2 GiB
free on the cache filesystem those thresholds drop to 32 and 24 MiB.
It considers old Quickshell compiler files, abandoned temporary files and
wallpaper previews absent from the picker index for cleanup. A preview must
also be at least a week old with no recorded access in that week.

These are soft limits. Indexed previews, launcher history, clipboard data,
lock-screen images, themes and unknown files stay in place. The cleaner
never touches the rest of your desktop cache or the checkout's Cargo target.
Run `bash scripts/cache-care.sh --report` to preview a pass without deleting
anything. The same summary appears in `minimal-doctor`.

For updates, backups, troubleshooting and more shortcuts, see the
[installation guide](INSTALL.md).

---

<div align="center">

Made for your everyday. &nbsp; · &nbsp; [MIT License](LICENSE) &nbsp; · &nbsp; [Third-party notices](THIRD_PARTY_NOTICES.md)

</div>
