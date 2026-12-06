<div align="center">

# M I N I M A L

### A desktop that feels like yours.

A considered Hyprland desktop for Arch Linux, built around a responsive Island
and colours drawn from your wallpaper.

**[Install](#install)** &nbsp; · &nbsp; **[First steps](#first-steps)** &nbsp; · &nbsp; **[Installation guide](INSTALL.md)**

</div>

---

### Your desktop, in one place.

Notifications, media and controls live in the Island. A wallpaper picker,
launcher, clipboard history and lock screen complete the experience.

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

Keep the checkout: Minimal's configuration refers to it. When installation is
complete, log out and select **Hyprland** in SDDM. The project is under active
development; hardware and compositor compatibility can vary.

## Update

Copy this into a terminal inside your Hyprland session whenever there is a new
version. It works from any shell (bash, zsh or fish):

```sh
bash -c 'set -e; R="$(cat ~/.config/minimal/root 2>/dev/null || echo ~/minimal)"; cd "$R"; git stash push -u -m "before-update-$(date +%F-%H%M)" >/dev/null || true; git fetch origin; git checkout -q main; git reset --hard origin/main; ./install.sh; pkill -x quickshell || true; sleep 1; setsid -f quickshell -p "$R" >/dev/null 2>&1; echo; echo "Minimal is up to date: $(git log --oneline -1)"'
```

Here is what it does, step by step:

1. Finds your Minimal checkout, falling back to `~/minimal`.
2. Saves any local edits with `git stash`. Get them back with `git stash pop`.
3. Moves the checkout to the latest `main`.
4. Runs the installer, which adds any new packages and fonts and relinks the
   configuration.
5. Restarts the shell, so the changes show up straight away without logging
   out.

## First steps

| Shortcut | Opens |
| --- | --- |
| `Super + A` | App launcher |
| `Super + V` | Clipboard history |
| `Super + W` | Wallpaper picker |
| `Super + ,` | Settings |
| `Super + Space` | Control Center |
| `Super + Escape` | Power menu (Lock, Suspend, Log out, Restart, Shut down) |
| `Super + S` | Save and copy a full-screen screenshot instantly |
| `Super + Shift + S` | Copy a selected-area screenshot |

Two terminal commands come with it:

| Command | Does |
| --- | --- |
| `minimal-login-preview` | Shows the login screen in a window for 60 seconds (`minimal-login-preview 20` for 20) |
| `minimal-fetch` | The terminal greeting with live readings; any key stops it |

Add your own wallpapers to `~/Pictures/Wallpapers` and reopen the picker. For
updates, backups, troubleshooting and more shortcuts, see the
[installation guide](INSTALL.md).

---

<div align="center">

Made for your everyday. &nbsp; · &nbsp; [MIT License](LICENSE)

</div>
