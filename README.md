<div align="center">

# Z E N I T H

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
git clone https://github.com/AnesuBlessed/zenith.git ~/zenith
cd ~/zenith
./install.sh
```

Keep the checkout: Zenith's configuration refers to it. When installation is
complete, log out and select **Hyprland** in SDDM. The project is under active
development; hardware and compositor compatibility can vary.

## First steps

| Shortcut | Opens |
| --- | --- |
| `Super + A` | App launcher |
| `Super + V` | Clipboard history |
| `Super + W` | Wallpaper picker |
| `Super + ,` | Settings |
| `Super + Space` | Control Center |
| `Super + Escape` | Island power options |
| `Super + S` | Save and copy a full-screen screenshot instantly |
| `Super + Shift + S` | Copy a selected-area screenshot |

Add your own wallpapers to `~/Pictures/Wallpapers` and reopen the picker. For
updates, backups, troubleshooting and more shortcuts, see the
[installation guide](INSTALL.md).

---

<div align="center">

Made for your everyday. &nbsp; · &nbsp; [MIT License](LICENSE)

</div>
